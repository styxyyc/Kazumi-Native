using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Controls.Primitives;
using System.Windows.Input;
using static Kazumi.Design;

namespace Kazumi;

public partial class MainWindow
{
    private sealed record DesktopCommand(string Label, string Icon, string Keys, Action Invoke, string Keywords);

    private IEnumerable<DesktopCommand> Commands()
    {
        if (activePlayer != null) yield return new("返回正在播放", "play", "", RevealPlayer, "player 窗口");
        yield return new("打开视频", "file", "Ctrl + O", () => PickFiles(null), "文件 导入 open");
        yield return new("导入文件夹", "folder", "Ctrl + Shift + O", () => PickFolder(null), "目录 整季 folder");
        yield return new("打开视频链接", "link", "Ctrl + L", () => Link(null), "地址 链接 url https");
        yield return new("播放测试片", "play", "", () => Play(demo), "样片 暮色湖畔 demo");
        yield return new("观看历史", "history", "Ctrl + H", () => Go(Place.History), "看过 记录 history");
        yield return new("下载管理", "download", "Ctrl + J", ShowDownloads, "离线 缓存 download");
        for (int i = 0; i < 4; ++i)
        {
            var target = (Place)i;
            yield return new(Menu[i].Label, Menu[i].Icon, $"Ctrl + {i+1}", () => Go(target),
                target == Place.Search ? "Ctrl+K Ctrl+F search" : target.ToString());
        }
        yield return new("媒体库副本", "folder", "", () => ManageCopies(), "本地 复制 存储 空间 copies");
        yield return new("本地媒体", "drive", "", () => Go(Place.Local), "文件 local");
        yield return new("喜爱", "heart", "", () => Go(Place.Favorites), "收藏 喜欢 favorites");
        yield return new("管理片单", "list", "", ManageGroups, "列表 playlist");
        yield return new("新建片单", "plus", "", () => GroupNameSheet(), "创建 playlist");
        if (!narrow) yield return new(folded ? "展开侧栏" : "收起侧栏", "sidebar", "Ctrl + B", ToggleSidebar, "折叠 导航 sidebar");
        yield return new("刷新资料", "repeat", "F5", RefreshCatalog, "更新 refresh");
        yield return new("设置", "setup", "Ctrl + ,", OpenPreferences, "偏好 settings");
        yield return new("视频源规则", "library", "", () => ShowPreferences(PreferencePage.Rules), "管理 导入 rules");
        yield return new("播放设置", "screen", "", () => ShowPreferences(PreferencePage.Playback), "手势 视频 倍速 playback");
        yield return new("软件更新", "repeat", "", () => ShowPreferences(PreferencePage.Updates), "github 检查版本 update");
    }

    private void OpenCommands()
    {
        if (Shade.IsVisible) return;
        var previous = Keyboard.FocusedElement;
        var token = ShowSheet("快速命令");
        var input = new TextBox { ToolTip = "输入名称或快捷键，例如「历史」或「Ctrl + H」" };
        AutomationProperties.SetName(input, "搜索命令");
        input.Loaded += (_, _) => { input.Focus(); input.SelectAll(); };
        var placeholder = Text("输入命令或快捷键，例如「历史」", 14, Quiet).Gap(18);
        placeholder.IsHitTestVisible = false;
        var search = new Grid { Children = { input, placeholder } };
        Dialog.Children.Add(search.Gap(b:10));
        var items = new StackPanel();
        var list = new ScrollViewer
        {
            Content = items, MaxHeight = Math.Clamp(Math.Floor((ActualHeight - 292) / 40), 4, 8) * 40,
            VerticalScrollBarVisibility = ScrollBarVisibility.Auto,
            HorizontalScrollBarVisibility = ScrollBarVisibility.Disabled,
            PanningMode = PanningMode.VerticalOnly, Focusable = false
        };
        list.SetResourceReference(StyleProperty, "PageScroll");
        Dialog.Children.Add(list);
        var summary = Text("", 12, Muted).Gap(4,12);
        AutomationProperties.SetLiveSetting(summary, AutomationLiveSetting.Polite);
        Dialog.Children.Add(summary);
        var commands = Commands().ToArray();
        var rows = new List<(DesktopCommand Command, Button Button)>();
        int index = -1;
        bool invoked = false;

        void Select(int next)
        {
            if (rows.Count == 0) return;
            if (index >= 0) rows[index].Button.Background = Ink("#00000000");
            index = (next + rows.Count) % rows.Count;
            var selected = rows[index];
            selected.Button.Background = Ink(Selected);
            selected.Button.BringIntoView();
            summary.Text = $"↑ ↓ 选择    Enter 执行    Esc 关闭      {index+1} / {rows.Count}";
            AutomationProperties.SetName(summary, $"选中 {selected.Command.Label}，第 {index+1} 项，共 {rows.Count} 项");
        }
        void Run(DesktopCommand item)
        {
            if (token.IsCancellationRequested) return;
            invoked = true;
            Dismiss();
            item.Invoke();
        }
        void Filter()
        {
            placeholder.Visibility = input.Text.Length == 0 ? Visibility.Visible : Visibility.Collapsed;
            items.Children.Clear();
            rows.Clear();
            index = -1;
            string query = input.Text.Trim().Replace(" ", "");
            foreach (var item in commands)
            {
                string full = $"{item.Label} {item.Keys} {item.Keywords}".Replace(" ", "");
                if (query.Length > 0 && !full.Contains(query, StringComparison.OrdinalIgnoreCase)) continue;
                var line = new DockPanel();
                line.Children.Add(IconOf(item.Icon,16,Muted).Gap(r:11));
                var key = Text(item.Keys,12,Muted);
                DockPanel.SetDock(key, Dock.Right);
                line.Children.Add(key);
                line.Children.Add(Text(item.Label,14));
                var button = ButtonOf(line, item.Label, () => Run(item));
                button.HorizontalContentAlignment = HorizontalAlignment.Stretch;
                button.Padding = new Thickness(11,0,17,0);
                button.Height = 38;
                AutomationProperties.SetAcceleratorKey(button, item.Keys);
                int slot = rows.Count;
                button.GotKeyboardFocus += (_, _) => Select(slot);
                rows.Add((item, button));
                items.Children.Add(button.Gap(b:2));
            }
            if (rows.Count > 0) Select(0);
            else
            {
                summary.Text = "没有匹配的命令，可输入「历史」「播放」或「设置」。";
                AutomationProperties.SetName(summary, summary.Text);
            }
            list.ScrollToTop();
        }
        input.TextChanged += (_, _) => Filter();
        input.PreviewKeyDown += (_, e) =>
        {
            if (e.Key is Key.Down or Key.Up) Select(index + (e.Key == Key.Down ? 1 : -1));
            else if (e.Key == Key.Return && index >= 0) Run(rows[index].Command);
            else return;
            e.Handled = true;
        };
        token.Register(() => Dispatcher.InvokeAsync(() =>
        {
            if (!invoked && !Shade.IsVisible && IsActive && previous is UIElement { IsVisible: true, IsEnabled: true } element &&
                Keyboard.FocusedElement is not TextBoxBase) element.Focus();
        }));
        Filter();
    }
}
