using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Media;
using System.Windows.Media.Effects;
using static Kazumi.Design;

namespace Kazumi;

public partial class MainWindow
{
    private PreferencesView? preferences;
    private IInputElement? settingsOrigin;
    private PreferencePage lastSettingsPage = PreferencePage.General;
    private bool settingsCollapsed;

    private enum PreferencePage { General, Home, Playback, Subtitles, Danmaku, Rules, Network, Route, Storage, Reminders, Data, WebDav, Updates, About }

    private void OpenPreferences() => ShowPreferences(lastSettingsPage);

    private void ShowPreferences(PreferencePage initial)
    {
        if (preferences != null) { preferences.SelectPage(initial); return; }
        if (Shade.IsVisible) Dismiss();
        settingsOrigin = Keyboard.FocusedElement;
        preferences = new PreferencesView(this, initial);
        SettingsHost.Children.Add(preferences);
        // Keep the underlying page measured so its scroll position and in-progress work survive.
        Shell.Visibility = Visibility.Hidden;
        SettingsHost.Visibility = Visibility.Visible;
        Caption();
        preferences.Enter();
    }

    private void ClosePreferences()
    {
        if (preferences == null) return;
        lastSettingsPage = preferences.Current;
        preferences.Leave();
        preferences = null;
        Desktop.Title = Bar;
        Desktop.RailTitle = RailHeader;
        SettingsHost.Visibility = Visibility.Collapsed;
        SettingsHost.Children.Clear();
        Shell.Visibility = Visibility.Visible;
        Caption();
        if (settingsOrigin is UIElement { IsVisible: true, IsEnabled: true } origin && Shell.IsAncestorOf(origin))
            origin.Focus();
        settingsOrigin = null;
    }

    private void RefreshPreferences(PreferencePage target) => preferences?.Refresh(target);

    private sealed partial class PreferencesView : Grid
    {
        private readonly MainWindow main;
        private Library Settings => main.library;
        private PreferencePage page;
        internal PreferencePage Current => page;
        private readonly Stack<PreferencePage> previous = new();
        private readonly Dictionary<PreferencePage, double> offsets = [];
        private readonly Dictionary<PreferencePage, Button> choices = [];
        private readonly Border railSurface = new() { BorderThickness = new(0, 0, 1, 0), SnapsToDevicePixels = true };
        private readonly StackPanel nav = new StackPanel().Gap(12, 0, 13);
        private readonly Grid railTitle = new() { Height = 52, Background = Brushes.Transparent };
        private readonly Grid title = new() { Height = 52, Background = Brushes.Transparent };
        private readonly Button back, toggle;
        private readonly TextBlock heading, label;
        private readonly Border sectionDivider = new();
        private readonly StackPanel parentPath = Row();
        private readonly ScrollViewer list = Scroller("设置分类"), scroll = Scroller("设置内容");
        private readonly StackPanel groups = new StackPanel { MaxWidth = 850 }.Gap(20, 12, 24, 32);
        private TextBlock? mainScale, backgroundStatus;

        private static readonly (PreferencePage Page, string Title, string Icon)[] Sections =
        [
            (PreferencePage.General, "通用", "setup"),
            (PreferencePage.Home, "首页布局", "home"),
            (PreferencePage.Playback, "播放", "screen"),
            (PreferencePage.Subtitles, "字幕与音轨", "subtitle"),
            (PreferencePage.Danmaku, "弹幕", "danmaku"),
            (PreferencePage.Rules, "视频源规则", "library"),
            (PreferencePage.Network, "网络与资料", "info"),
            (PreferencePage.Route, "代理与图片", "link"),
            (PreferencePage.Storage, "缓存管理", "trash"),
            (PreferencePage.Reminders, "放送提醒", "bell"),
            (PreferencePage.Data, "账号与数据", "drive"),
            (PreferencePage.WebDav, "WebDAV 同步", "cloud"),
            (PreferencePage.Updates, "软件更新", "repeat"),
            (PreferencePage.About, "关于 Kazumi", "info")
        ];

        internal PreferencesView(MainWindow owner, PreferencePage initial)
        {
            main = owner;
            page = initial;
            ColumnDefinitions.Add(new());
            ColumnDefinitions.Add(new());
            Children.Add(railSurface);
            var sidebar = new DockPanel { Margin = new(0, 0, 1, 10) };
            Children.Add(sidebar);
            DockPanel.SetDock(railTitle, Dock.Top);
            railTitle.MouseLeftButtonDown += main.DragTitle;
            sidebar.Children.Add(railTitle);
            heading = Text("设置", 16, Pale, true).Gap(22);
            heading.HorizontalAlignment = HorizontalAlignment.Left;
            railTitle.Children.Add(heading);
            toggle = Tool("sidebar", "收起侧栏", ToggleSidebar, 34, 19, Muted);
            railTitle.Children.Add(toggle);
            list.Content = nav;
            sidebar.Children.Add(list);
            foreach (var (target, name, _) in Sections)
            {
                var choice = ButtonOf("", name, () => SelectPage(target, fromSidebar: true));
                choice.Height = 34;
                if (target == PreferencePage.Network) nav.Children.Add(sectionDivider);
                choices.Add(target, choice);
                nav.Children.Add(choice.Gap(b: 2));
            }

            var detail = new DockPanel();
            detail.SetResourceReference(BackgroundProperty, "WindowSurface");
            SetColumn(detail, 1);
            Children.Add(detail);
            DockPanel.SetDock(title, Dock.Top);
            title.MouseLeftButtonDown += main.DragTitle;
            detail.Children.Add(title);
            back = Tool("back", "返回", Back).Gap(16);
            label = Text("", 17, Pale, true).Gap(10);
            var path = Row(back, parentPath, label);
            path.HorizontalAlignment = HorizontalAlignment.Left;
            title.Children.Add(path);
            scroll.Content = groups;
            detail.Children.Add(scroll);
            ApplyAppearance();
        }

        private static ScrollViewer Scroller(string name)
        {
            var viewer = new ScrollViewer
            {
                HorizontalScrollBarVisibility = ScrollBarVisibility.Disabled,
                VerticalScrollBarVisibility = ScrollBarVisibility.Auto,
                PanningMode = PanningMode.VerticalOnly
            };
            viewer.SetResourceReference(StyleProperty, "PageScroll");
            AutomationProperties.SetName(viewer, name);
            return viewer;
        }

        internal void Enter()
        {
            main.Desktop.Title = title;
            main.Desktop.RailTitle = railTitle;
            main.DpiChanged += MainScaleChanged;
            // Deep links may open a section below the fold on a small display.
            Loaded += (_, _) => { if (IsVisible) choices[page].BringIntoView(); };
            back.Focus();
        }

        internal void Leave() => main.DpiChanged -= MainScaleChanged;

        private void MainScaleChanged(object sender, DpiChangedEventArgs args)
        {
            if (mainScale != null) mainScale.Text = $"{args.NewDpi.DpiScaleX:P0}";
        }

        internal void RefreshMaterial()
        {
            railSurface.Background = main.Desktop.SidebarBrush;
            if (backgroundStatus != null) backgroundStatus.Text = main.Desktop.MaterialStatus;
        }

        internal void ApplyAppearance()
        {
            RefreshMaterial();
            railSurface.BorderBrush = Ink(Hairline);
            heading.Foreground = label.Foreground = Ink(Pale);
            back.Content = IconOf("back", 19, Pale);
            toggle.Content = IconOf("sidebar", 19, Muted);
            LayoutSidebar();
            Render();
        }

        internal void Refresh(PreferencePage target)
        {
            if (page == target) Render();
        }

        internal void Back()
        {
            if (previous.TryPop(out var parent)) Navigate(parent);
            else main.ClosePreferences();
        }

        internal void SelectPage(PreferencePage target, bool fromSidebar = false)
        {
            if (target == page) return;
            if (fromSidebar) previous.Clear();
            else previous.Push(page);
            Navigate(target, fromSidebar);
        }

        private void Navigate(PreferencePage target, bool fromSidebar = false)
        {
            offsets[page] = scroll.VerticalOffset;
            page = target;
            UpdateSelection();
            if (!fromSidebar)
            {
                back.Focus();
                choices[page].BringIntoView();
            }
            Render(offsets.GetValueOrDefault(page));
        }

        internal void ToggleSidebar()
        {
            main.settingsCollapsed = !main.settingsCollapsed;
            LayoutSidebar();
        }

        private void LayoutSidebar()
        {
            bool compact = main.settingsCollapsed;
            ColumnDefinitions[0].Width = new(compact ? 78 : 222);
            heading.Visibility = compact ? Visibility.Collapsed : Visibility.Visible;
            toggle.HorizontalAlignment = compact ? HorizontalAlignment.Center : HorizontalAlignment.Right;
            toggle.Margin = new(0, 0, compact ? 0 : 12, 0);
            var hint = compact ? "展开侧栏" : "收起侧栏";
            AutomationProperties.SetName(toggle, hint);
            toggle.ToolTip = hint;
            sectionDivider.Child = compact ? Line().Gap(6, 12, 6, 12) : Text("数据与支持", 12, Quiet, true).Gap(6, 18, 0, 5);
            UpdateSelection();
        }

        private void UpdateSelection()
        {
            bool compact = main.settingsCollapsed;
            foreach (var (target, name, icon) in Sections)
            {
                bool active = target == page;
                if (active) label.Text = name;
                var choice = choices[target];
                var color = active ? OnAccent : Pale;
                var content = Row(IconOf(icon, 17, color));
                if (!compact) content.Children.Add(Text(name, 14, color, active).Gap(9));
                choice.Content = content;
                choice.Background = Ink(active ? Amber : "#00000000");
                choice.HorizontalContentAlignment = compact ? HorizontalAlignment.Center : HorizontalAlignment.Left;
                choice.Padding = compact ? new(0) : new(12, 0, 5, 0);
                choice.ToolTip = compact ? name : null;
                AutomationProperties.SetItemStatus(choice, active ? "已选择" : "");
            }
            parentPath.Children.Clear();
            back.ToolTip = "返回应用";
            if (previous.TryPeek(out var parent))
            {
                var parentTitle = Sections.Single(s => s.Page == parent).Title;
                back.ToolTip = "返回" + parentTitle;
                var link = ButtonOf(Text(parentTitle, 15, Muted), "返回" + parentTitle, Back);
                link.Padding = new(7, 5, 7, 5);
                parentPath.Children.Add(link.Gap(l: 3));
                parentPath.Children.Add(IconOf("right", 14, Quiet));
            }
            AutomationProperties.SetHelpText(back, (string)back.ToolTip);
        }

        private void Render(double? restore = null)
        {
            double offset = restore ?? scroll.VerticalOffset;
            mainScale = backgroundStatus = null;
            meter = null;
            received = null;
            groups.Children.Clear();
            switch (page)
            {
                case PreferencePage.General: General(); break;
                case PreferencePage.Home: HomeSettings(); break;
                case PreferencePage.Reminders: ReminderSettings(); break;
                case PreferencePage.Playback: Playback(); break;
                case PreferencePage.Subtitles: SubtitleSettings(); break;
                case PreferencePage.Danmaku: DanmakuSettings(); break;
                case PreferencePage.Rules: Rules(); break;
                case PreferencePage.Network: Network(); break;
                case PreferencePage.Route: NetworkRoute(); break;
                case PreferencePage.Storage: StorageSettings(); break;
                case PreferencePage.Data: DataSettings(); break;
                case PreferencePage.WebDav: WebDavSettings(); break;
                case PreferencePage.Updates: Updates(); break;
                case PreferencePage.About: About(); break;
            }
            scroll.ScrollToVerticalOffset(offset);
        }

        private void Group(string title, params UIElement[] rows)
        {
            groups.Children.Add(Text(title, 15, Pale, true).Gap(12, groups.Children.Count == 0 ? 0 : 32, 0, 10));
            var body = new StackPanel();
            foreach (var row in rows)
            {
                if (body.Children.Count != 0) body.Children.Add(Line().Gap(13, 0, 13));
                body.Children.Add(row);
            }
            groups.Children.Add(new Border { Child = body, Background = Ink(Surface), CornerRadius = new(13) });
        }

        private void Note(string note) => groups.Children.Add(Para(note, 13).Gap(12, 8, 12));

        private static DockPanel Setting(string name, UIElement value, bool alignTop = false)
        {
            var row = new DockPanel { MinHeight = 42, Margin = new(13, 1, 13, 1) };
            DockPanel.SetDock(value, Dock.Right);
            row.Children.Add(value);
            var caption = Text(name, 15);
            if (alignTop) { caption.VerticalAlignment = VerticalAlignment.Top; caption.Margin = new(0, 12, 0, 0); }
            row.Children.Add(caption);
            return row;
        }

        private static Button Link(string name, string detail, Action action) =>
            Link(name, Text(detail, 14, Muted), action);

        private static Button Link(string name, TextBlock detail, Action action)
        {
            var button = ButtonOf(Setting(name, Row(detail, IconOf("right", 15, Quiet).Gap(7))), name, action);
            button.HorizontalContentAlignment = HorizontalAlignment.Stretch;
            return button;
        }

        private Button Switch(string name, bool enabled, Action<bool> apply)
        {
            var knob = new Border
            {
                Background = Ink("#FFFFFF"), CornerRadius = new(10), Margin = new(2), Width = 17, Height = 17,
                Effect = new DropShadowEffect { Opacity = .2, BlurRadius = 3, ShadowDepth = 1 }
            };
            var track = new Border { Width = 41, Height = 21, CornerRadius = new(11), Child = knob };
            var button = ButtonOf(Setting(name, track), name, null);
            button.Click += (_, _) =>
            {
                enabled = !enabled;
                apply(enabled);
                main.Save();
                UpdateSwitch();
            };
            button.HorizontalContentAlignment = HorizontalAlignment.Stretch;
            UpdateSwitch();
            return button;

            void UpdateSwitch()
            {
                track.Background = Ink(enabled ? Amber : Selected);
                knob.HorizontalAlignment = enabled ? HorizontalAlignment.Right : HorizontalAlignment.Left;
                AutomationProperties.SetItemStatus(button, enabled ? "已开启" : "已关闭");
            }
        }
    }
}
