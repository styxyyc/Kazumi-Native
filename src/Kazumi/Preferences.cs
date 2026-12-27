using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Media;
using System.Windows.Media.Effects;
using System.Windows.Shell;
using static Kazumi.Design;

namespace Kazumi;

public partial class MainWindow
{
    private PreferencesWindow? preferences;

    private enum PreferencePage { General, Home, Playback, Subtitles, Danmaku, Rules, Network, Route, Storage, Reminders, Data, WebDav, Updates, About }

    private void OpenPreferences() => ShowPreferences(PreferencePage.General);

    private void ShowPreferences(PreferencePage initial)
    {
        if (preferences == null)
        {
            preferences = new PreferencesWindow(this, initial);
            preferences.Closed += (_, _) => preferences = null;
            preferences.Show();
        }
        else if (initial != PreferencePage.General)
        {
            preferences.SelectPage(initial);
        }
        if (preferences.WindowState == WindowState.Minimized) preferences.WindowState = WindowState.Normal;
        preferences.Activate();
    }

    private void RefreshPreferences() => preferences?.Render();

    private sealed partial class PreferencesWindow : Window
    {
        private readonly MainWindow main;
        private readonly DesktopFrame desktop;
        private Border? railSurface;
        private Library Settings => main.library;
        private PreferencePage page;
        private bool collapsed;
        private ScrollViewer? scroll;
        private StackPanel groups = new();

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

        internal PreferencesWindow(MainWindow owner, PreferencePage initial)
        {
            main = owner;
            page = initial;
            Owner = owner;
            Icon = owner.Icon;
            FontFamily = owner.FontFamily;
            Name = nameof(PreferencesWindow);
            Title = "Kazumi 设置";
            ShowInTaskbar = false;
            WindowStartupLocation = WindowStartupLocation.CenterOwner;
            WindowStyle = WindowStyle.None;
            UseLayoutRounding = true;
            TextOptions.SetTextFormattingMode(this, TextFormattingMode.Display);
            MinWidth = 700;
            MinHeight = 430;
            Width = Math.Min(980, SystemParameters.WorkArea.Width * .94);
            Height = Math.Min(640, SystemParameters.WorkArea.Height * .92);
            WindowChrome.SetWindowChrome(this, new WindowChrome
            {
                CaptionHeight = 42, ResizeBorderThickness = new(6), CornerRadius = new(0),
                GlassFrameThickness = new(0), UseAeroCaptionButtons = false
            });
            desktop = new(this);
            Loaded += (_, _) => RefreshMaterial();
            main.DpiChanged += MainScaleChanged;
            Closed += (_,_) => main.DpiChanged -= MainScaleChanged;
            PreviewKeyDown += (_, e) =>
            {
                if (e.Key == Key.Escape) { e.Handled = true; Close(); }
            };
            StateChanged += (_, _) => { if (WindowState != WindowState.Minimized) Render(); };
            Render();
        }

        private TextBlock? mainScale, backgroundStatus;
        private void MainScaleChanged(object sender,DpiChangedEventArgs args)
        {
            if (mainScale != null) mainScale.Text = $"{args.NewDpi.DpiScaleX:P0}";
        }

        internal void RefreshMaterial()
        {
            desktop.UpdateMaterial(Settings.SystemMaterial);
            if (railSurface != null) railSurface.Background = desktop.SidebarBrush;
            if (backgroundStatus != null) backgroundStatus.Text = main.Desktop.MaterialStatus;
        }

        internal void SelectPage(PreferencePage target)
        {
            page = target;
            Render(true);
        }

        internal void Render(bool resetScroll = false)
        {
            mainScale = backgroundStatus = null;
            double offset = resetScroll ? 0 : scroll?.VerticalOffset ?? 0;
            var focused = IsKeyboardFocusWithin && Keyboard.FocusedElement is Button button
                ? AutomationProperties.GetName(button) : null;
            Background = Ink(Base);
            RefreshMaterial();
            Foreground = Ink(Pale);
            var frame = new Grid
            {
                Margin = WindowState == WindowState.Maximized ? new(SystemParameters.WindowResizeBorderThickness.Left + 4) : new(0)
            };
            frame.ColumnDefinitions.Add(new() { Width = new(collapsed ? 78 : 222) });
            frame.ColumnDefinitions.Add(new());
            frame.Children.Add(Sidebar());

            var detail = new DockPanel { Background = Ink(Base) };
            Grid.SetColumn(detail, 1);
            frame.Children.Add(detail);
            var title = Caption();
            DockPanel.SetDock(title, Dock.Top);
            detail.Children.Add(title);
            groups = new StackPanel { MaxWidth = 850 }.Gap(18, 18, 22, 28);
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
            scroll = new ScrollViewer
            {
                HorizontalScrollBarVisibility = ScrollBarVisibility.Disabled,
                VerticalScrollBarVisibility = ScrollBarVisibility.Auto,
                PanningMode = PanningMode.VerticalOnly,
                Content = groups
            };
            scroll.SetResourceReference(StyleProperty, "PageScroll");
            detail.Children.Add(scroll);
            Content = frame;
            if (offset > 0) scroll.ScrollToVerticalOffset(offset);
            if (!string.IsNullOrEmpty(focused))
                frame.Loaded += (_, _) => { if (IsActive) FindButton(frame, focused)?.Focus(); };
        }

        private static Button? FindButton(DependencyObject tree, string label)
        {
            if (tree is Button button && AutomationProperties.GetName(button) == label) return button;
            for (int i = 0; i < VisualTreeHelper.GetChildrenCount(tree); ++i)
            {
                var found = FindButton(VisualTreeHelper.GetChild(tree, i), label);
                if (found != null) return found;
            }
            return null;
        }

        private Grid Caption()
        {
            var bar = new Grid { Height = 42, Background = Brushes.Transparent };
            desktop.Title = bar;
            var title = Text(Sections.Single(s => s.Page == page).Title, 15, Muted, true);
            title.HorizontalAlignment = HorizontalAlignment.Center;
            bar.Children.Add(title);
            var actions = Row();
            actions.HorizontalAlignment = HorizontalAlignment.Right;
            bool max = WindowState == WindowState.Maximized;
            foreach (var button in new[]
            {
                Tool("min", "最小化", () => WindowState = WindowState.Minimized, 32, 15),
                Tool(max ? "restore" : "max", max ? "还原" : "最大化",
                    () => WindowState = max ? WindowState.Normal : WindowState.Maximized, 32, 15),
                Tool("close", "关闭设置", Close, 32, 16)
            })
            {
                WindowChrome.SetIsHitTestVisibleInChrome(button, true);
                button.Width = 42;
                if (actions.Children.Count == 1) desktop.Maximize = button;
                actions.Children.Add(button);
            }
            bar.Children.Add(actions.Gap(r: 5));
            return bar;
        }

        private Grid Sidebar()
        {
            var shell = new Grid();
            shell.Children.Add(railSurface = new Border
            {
                Background = desktop.SidebarBrush, BorderBrush = Ink(Hairline),
                BorderThickness = new(0, 0, 1, 0), SnapsToDevicePixels = true
            });
            var nav = new StackPanel().Gap(12, 0, 13);
            var list = new ScrollViewer
            {
                VerticalScrollBarVisibility = ScrollBarVisibility.Auto,
                HorizontalScrollBarVisibility = ScrollBarVisibility.Disabled, Content = nav,
                Margin = new Thickness(0, 56, 1, 10)
            };
            list.SetResourceReference(StyleProperty, "PageScroll");
            shell.Children.Add(list);
            var toggle = Tool("sidebar", collapsed ? "展开侧栏" : "收起侧栏", () =>
            {
                collapsed = !collapsed;
                Render();
            }, 34, 19, Muted);
            toggle.HorizontalAlignment = collapsed ? HorizontalAlignment.Center : HorizontalAlignment.Right;
            toggle.VerticalAlignment = VerticalAlignment.Top;
            WindowChrome.SetIsHitTestVisibleInChrome(toggle, true);
            shell.Children.Add(toggle.Gap(0, 9, collapsed ? 0 : 12));
            if (!collapsed)
            {
                var title = Text("设置", 15, Pale, true).Gap(22, 15);
                title.VerticalAlignment = VerticalAlignment.Top;
                shell.Children.Add(title);
            }
            foreach (var (target, label, icon) in Sections)
            {
                if (target == PreferencePage.Network)
                {
                    if (!collapsed) nav.Children.Add(Text("数据与支持", 12, Quiet, true).Gap(6, 18, 0, 5));
                    else nav.Children.Add(Line().Gap(6, 12, 6, 12));
                }
                bool active = page == target;
                string color = active ? OnAccent : Pale;
                var content = Row(IconOf(icon, 17, color));
                if (!collapsed) content.Children.Add(Text(label, 14, color, active).Gap(9));
                var choice = ButtonOf(content, label, () =>
                {
                    page = target;
                    Render(resetScroll: true);
                }, active ? Amber : "#00000000");
                choice.Height = 32;
                if (collapsed) choice.ToolTip = label;
                else
                {
                    choice.HorizontalContentAlignment = HorizontalAlignment.Left;
                    choice.Padding = new(12, 0, 5, 0);
                }
                if (active)
                {
                    AutomationProperties.SetItemStatus(choice, "已选择");
                    choice.Loaded += (_, _) => choice.BringIntoView();
                }
                nav.Children.Add(choice.Gap(b: 2));
            }
            return shell;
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

        private static Button Link(string name, string detail, Action action)
        {
            var button = ButtonOf(Setting(name, Row(Text(detail, 14, Muted), IconOf("right", 15, Quiet).Gap(7))), name, action);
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
