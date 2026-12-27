using Microsoft.Win32;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Controls.Primitives;
using System.Windows.Media;
using static Kazumi.Design;

namespace Kazumi;

public partial class MainWindow
{
    private bool CompactRail => folded || narrow;
    private bool appearancePending;
    private static bool IsSystemTheme(Library library) => library.Theme is not "Light" and not "Dark";

    private void ThemeChanged(object sender, UserPreferenceChangedEventArgs e)
    {
        if (IsSystemTheme(library) && !Dispatcher.HasShutdownStarted)
            Dispatcher.InvokeAsync(() => { if (IsLoaded && IsSystemTheme(library)) ApplyAppearance(); });
    }

    private void ApplyAppearance()
    {
        if (Shade.IsVisible) { appearancePending = true; return; }
        appearancePending = false;
        SetAppearance(library.Theme,library.Accent);
        if (!ready) return;
        BuildRail();
        Caption();
        Refresh();
        RefreshPreferences();
    }

    private void ToggleSidebar()
    {
        if (narrow) return;
        library.SidebarCollapsed = folded = !folded;
        BuildRail();
        Main.UpdateLayout();
        Save();
        Refresh();
    }

    private void ResizeRail(object sender, DragDeltaEventArgs e)
    {
        if (CompactRail) return;
        library.SidebarWidth = Math.Clamp(Rail.ActualWidth - 8 + e.HorizontalChange, 178, 286);
        Rail.Width = new(library.SidebarWidth + 8);
        reflow.Stop();
        reflow.Start();
    }

    private void RailResized(object sender, DragCompletedEventArgs e)
    {
        if (CompactRail) return;
        reflow.Stop();
        Save();
        Refresh();
    }

    private void BuildRail()
    {
        var small = CompactRail;
        Rail.Width = new(small ? 68 : Math.Clamp(library.SidebarWidth, 178, 286) + 8);
        Divider.Visibility = small ? Visibility.Collapsed : Visibility.Visible;
        RailActions.Children.Clear();
        Mark.Visibility = small && !narrow ? Visibility.Collapsed : Visibility.Visible;
        if (!narrow)
            RailActions.Children.Add(Tool("sidebar", small ? "展开侧栏" : "收起侧栏",ToggleSidebar, small ? 40 : 29,18,Muted));
        Navigation.Children.Clear();
        Utilities.Children.Clear();
        foreach (var item in new[] { Place.Home, Place.Library, Place.Calendar, Place.Search })
            Navigate(item);
        if (!small)
            Navigation.Children.Add(Text("快速访问",12,Quiet,true).Gap(7,shortWindow ? 14 : 24,0,5));
        else Navigation.Children.Add(Line().Gap(6,12,6,12));
        foreach (var item in new[] { Place.Favorites, Place.History, Place.Local }) Navigate(item);
        if (activePlayer != null) Utilities.Children.Add(Item("play","正在播放",RevealPlayer,true,Amber));
        Utilities.Children.Add(Line().Gap(5,0,5,6));
        var bottom = new DockPanel();
        if (!small)
        {
            var add = Tool("newList", "添加媒体", () => Sources(null), 30, 18, Amber);
            DockPanel.SetDock(add,Dock.Right);
            bottom.Children.Add(add);
        }
        bottom.Children.Add(Item("setup", "设置", OpenPreferences, false, Amber));
        Utilities.Children.Add(bottom);

        void Navigate(Place placeToOpen)
        {
            var active = place switch { Place.Popular => Place.Home, Place.Following => Place.Library, _ => place };
            var item = Menu[(int)placeToOpen];
            Navigation.Children.Add(Item(item.Icon, item.Label, () => Go(placeToOpen), active == placeToOpen, Pale));
        }

        Button Item(string icon,string label,Action action,bool active,string color)
        {
            var line = Row(IconOf(icon, small ? 18 : 15, color));
            if (!small) line.Children.Add(Text(label,13,color,active).Gap(9));
            var b = ButtonOf(line,label,action,active ? Selected : "#00000000");
            b.Height = small ? 36 : 28;
            b.HorizontalContentAlignment = small ? HorizontalAlignment.Center : HorizontalAlignment.Left;
            if (!small) b.Padding = new(10,0,0,0);
            else b.ToolTip = label;
            return b.Gap(b:1);
        }
    }

    private void Toolbar()
    {
        ToolsLeft.Children.Clear();
        ToolsRight.Children.Clear();
        if (details != null || previous != null)
            ToolsLeft.Children.Add(Circle("back","返回",Back));
        if (details == null)
        {
            string name = place == Place.Home ? "Kazumi" : Menu[(int)place].Label;
            ToolsLeft.Children.Add(Text(name,16,Pale,true).Gap(previous == null ? 1 : 10));
            var files = Row();
            var button = ButtonOf(Row(IconOf("plus",16),Text("打开视频",13).Gap(7)), "打开视频", () => PickFiles(null));
            button.Padding = new(9,6,10,6);
            files.Children.Add(button);
            files.Children.Add(new Border { Background = Ink(Hairline), Width = 1, Height = 19 });
            files.Children.Add(Tool("down", "添加媒体", () => Sources(null), 30,14));
            ToolsRight.Children.Add(ToolbarGroup(files));
            if (place is Place.Library or Place.History or Place.Following or Place.Favorites or Place.Local)
            {
                var tiles = Tool("tiles", "海报视图", () => SetLibraryView(false), 31,15);
                var list = Tool("list", "表格视图", () => SetLibraryView(true), 31,15);
                (library.TableView ? list : tiles).Background = Ink(Selected);
                ToolsRight.Children.Add(ToolbarGroup(Row(tiles,list)).Gap(9));
            }
            if (place == Place.Home)
            {
                ToolsRight.Children.Add(ToolbarGroup(Row(Tool("shuffle", "换一批精选", Shuffle,32,17),
                    Tool("repeat", "刷新资料", FetchHome,32,17))).Gap(9));
            }
        }
        else if (details.Show.Id != 0)
        {
            var e = details;
            ToolsRight.Children.Add(Circle("heart", e.Favorite ? "取消喜爱" : "加入喜爱", () => Favorite(e), e.Favorite));
            ToolsRight.Children.Add(Circle("more","作品操作", () => ShowEntryActions(e)).Gap(8));
        }
        Caption();
    }

    private Button Circle(string icon, string name, Action action, bool on = false)
    {
        var b = Tool(icon,name,action,35,17, on ? Amber : Pale);
        b.Background = Ink(on ? AccentFill : Dark ? "#E636383A" : "#E9FFFFFF");
        b.SetResourceReference(StyleProperty,"Rounded");
        return b;
    }

    private static Border ToolbarGroup(UIElement content) => new()
    {
        Background = Ink(Dark ? "#303233" : "#FCFCFD"), CornerRadius = new(18),
        BorderThickness = new(1), BorderBrush = Ink(Hairline), Child = content,
        Padding = new(3,0,3,0), Height = 36, VerticalAlignment = VerticalAlignment.Center
    };

    private void Favorite(Entry e)
    {
        e.Favorite = !e.Favorite;
        library.Store(e);
        Save();
        Refresh();
        Notify(e.Favorite ? "已加入喜爱" : "已从喜爱移除");
    }

    private void ShowEntryActions(Entry e)
    {
        ShowSheet(e.Show.Title);
        Dialog.Children.Add(Choice("heart",e.Favorite ? "取消喜爱" : "加入喜爱","与追番分别保存",() => { Dismiss(); Favorite(e); }));
        Dialog.Children.Add(Choice("bookmark",e.Following ? "取消追番" : "加入追番","",() => { Dismiss(); Follow(e); }));
        Dialog.Children.Add(Choice("library","管理追番状态", StatusName(e.Status), () => ChangeStatus(e)));
        Dialog.Children.Add(Choice("repeat","选择视频源","本地文件、链接或规则线路",() => Sources(e)));
        if (e.Watched != null)
            Dialog.Children.Add(Choice("history","删除观看记录","保留本地文件和视频来源",() =>
                Confirm("删除观看记录","清除此作品所有集数的断点和看完标记？",() =>
                { e.ClearHistory(); library.Store(e); Save(); Refresh(); })));
    }
}
