using Microsoft.Win32;
using System.Windows.Controls.Primitives;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Media;
using System.Windows.Threading;
using static Kazumi.Design;

namespace Kazumi;

public partial class MainWindow : Window
{
    private enum Place { Home, Library, Calendar, Search, Following, History, Local, Settings, Popular, Favorites, Group, Highlights }
    private static readonly (string Icon, string Label)[] Menu =
    [
        ("home","首页"), ("library","媒体库"), ("date","时间表"), ("search","搜索"),
        ("heart","我的追番"), ("history","观看历史"), ("drive","本地媒体"), ("setup","设置"), ("star","人气番剧"), ("heart","喜爱"), ("list","片单"), ("star","精选")
    ];

    internal readonly DesktopFrame Desktop;
    private readonly string dataRoot;
    private readonly LibraryStore storage;
    private readonly Library library;
    private readonly Catalog catalog;
    private readonly ArtworkCache art;
    private readonly Entry demo;
    private readonly DispatcherTimer toastTimer = new() { Interval = TimeSpan.FromSeconds(3.5) };
    private readonly DispatcherTimer reflow = new() { Interval = TimeSpan.FromMilliseconds(130) };
    private Place place;
    private Entry? details;
    private bool narrow, shortWindow, folded, busy, ready;
    private double Inset => Main.ActualWidth < 690 ? 18 : 28;
    private double Interior => Math.Max(360, Main.ActualWidth - 2*Inset);
    private CancellationTokenSource network = new();
    private CancellationTokenSource sheetWork = new();
    private List<Show> popular = [];
    private Dictionary<int, List<Show>> calendar = [];
    private int day = Today;
    private static int Today => ((int)DateTime.Today.DayOfWeek + 6) % 7 + 1;
    private static string Asset(string name) => Path.Combine(AppContext.BaseDirectory, "Assets", name);

    public MainWindow(string root, string[] args)
    {
        dataRoot = root;
        storage = new LibraryStore(root);
        library = storage.Load();
        library.ApplyNetwork();
        catalog = new Catalog(root);
        art = new ArtworkCache(root);
        demo = new Entry(new Show(0, "暮色湖畔", Image: Asset("Dusk.png"), Banner: Asset("Dusk.png"),
            Summary: "落日沉入远山，星光渐次亮起。用这段静音短片试试播放、快进和全屏。"))
        { Items = [new Episode(1, "暮色湖畔", Asset("Dusk.mp4"))] };
        folded = library.SidebarCollapsed;
        SetAppearance(library.Theme, library.Accent);
        InitializeComponent();
        Desktop = new(this, WindowEdge) { Title = Bar, RailTitle = RailHeader };
        AttachHorizontalWheel();
        Scroll.PreviewMouseWheel += (_, _) => ForgetPendingScroll();
        Scroll.PreviewMouseDown += (_, _) => ForgetPendingScroll();
        Scroll.PreviewTouchDown += (_, _) => ForgetPendingScroll();
        Scroll.PreviewKeyDown += (_, _) => ForgetPendingScroll();
        SystemEvents.UserPreferenceChanged += ThemeChanged;
        Mark.Source = Icon;
        Width = Math.Min(Width, SystemParameters.WorkArea.Width * .94);
        Height = Math.Min(Height, SystemParameters.WorkArea.Height * .94);
        toastTimer.Tick += (_, _) => { Toast.Visibility = Visibility.Collapsed; toastTimer.Stop(); };
        Shade.MouseLeftButtonDown += (_, e) => { if (e.OriginalSource == Shade) Dismiss(); };
        // Replacing the page for each pause during an edge drag repeatedly drops
        // the image surfaces. Leave WPF in charge of layout until the drag ends.
        bool needsLayout = false;
        reflow.Tick += (_, _) =>
        {
            reflow.Stop();
            if (Desktop.Interactive || !needsLayout) return;
            needsLayout = false;
            if (preferences == null) Refresh();
        };
        Desktop.InteractiveChanged += resizing =>
        {
            reflow.Stop();
            if (!resizing && needsLayout) reflow.Start();
        };
        SizeChanged += (_, _) =>
        {
            Sheet.MaxHeight = Math.Max(320, ActualHeight - 68);
            if (narrow != (ActualWidth < 916) || shortWindow != (ActualHeight < 620))
            {
                narrow = ActualWidth < 916;
                shortWindow = ActualHeight < 620;
                BuildRail();
            }
            if (ready && WindowState != WindowState.Minimized)
            {
                needsLayout = true;
                reflow.Stop();
                if (!Desktop.Interactive) reflow.Start();
            }
        };
        StateChanged += (_, _) =>
        {
            Frame.Margin = WindowState == WindowState.Maximized ? new Thickness(SystemParameters.WindowResizeBorderThickness.Left + 4) : new(0);
            Caption();
        };
        Loaded += (_, _) =>
        {
            ready = true;
            ApplyWindowMaterial();
            BuildRail();
            Caption();
            Render();
            BeginDiscovery();
            StartReminders();
            RestoreOfflineQueue();
            if (library.Online) FetchHome();
            if (library.CheckUpdatesOnStartup && DateTimeOffset.UtcNow - (library.LastUpdateCheck ?? DateTimeOffset.MinValue) > TimeSpan.FromHours(24)) CheckUpdates(true);
            if (args.Length > 0) Import(args, null);
        };
        Closing += (_, e) =>
        {
            if (installing) { e.Cancel = true; return; }
            shuttingDown = true;
            activePlayer?.Close();
            if (activePlayer != null || (writeFailed && !CanLeavePlayer(this)))
            { e.Cancel = true; shuttingDown = false; }
        };
        static void ResetRoutes(object? sender, EventArgs args) => CatalogNetwork.ResetRoutePreferences();
        System.Net.NetworkInformation.NetworkChange.NetworkAddressChanged += ResetRoutes;
        Closed += (_, _) => System.Net.NetworkInformation.NetworkChange.NetworkAddressChanged -= ResetRoutes;
        Closed += (_, _) => { StopOfflineQueue(); StopReminders(); SystemEvents.UserPreferenceChanged -= ThemeChanged; rotation.Stop(); updateWork?.Cancel(); network.Cancel(); sheetWork.Cancel(); searchWork.Cancel(); reflow.Stop(); toastTimer.Stop(); };
        MouseDown += (_, e) => { if (e.ChangedButton == MouseButton.XButton1) Back(); };
    }

    private void ApplyWindowMaterial()
    {
        Desktop.UpdateMaterial(library.SystemMaterial);
        Sidebar.Background = Desktop.SidebarBrush;
    }

    private void Caption()
    {
        Windows.Children.Clear();
        foreach (var button in new[] {
            Tool("min", "最小化", () => WindowState = WindowState.Minimized, 36, 15),
            Tool(WindowState == WindowState.Maximized ? "restore" : "max", "最大化或还原", ToggleWindow, 36, 15),
            Tool("close", "关闭", Close, 36, 16) })
        {
            button.Width = 42;
            if (details != null && preferences == null) button.Background = Ink(Dark ? "#C7313234" : "#D7FFFFFF");
            if (Windows.Children.Count == 1) Desktop.Maximize = button;
            Windows.Children.Add(button);
        }
    }

    private void Go(Place to, bool nested = false)
    {
        if (to == Place.Settings) { OpenPreferences(); return; }
        ClosePreferences();
        if (nested) OpenShelf(to);
        else SelectSection(new(to));
    }

    private void Back()
    {
        if (Shade.IsVisible) { Dismiss(); return; }
        if (preferences != null) { preferences.Back(); return; }
        if (parents.Count > 0)
        {
            if (details == null && section.Root == Place.Home) offsets[place] = CaptureVisit();
            RestoreParent();
        }
        else if (section.Root != Place.Home) Go(Place.Home);
    }

    private void Render(double offset = 0)
    {
        searchWork.Cancel();
        rotation.Stop();
        rotateSlide = null;
        rotation.Tick -= Rotate;
        if (details == null) ResetDetail();
        Toolbar();
        Page.Children.Clear();
        if (details != null) DetailPage(details);
        else switch (place)
        {
            case Place.Home: Home(); break;
            case Place.Calendar: CalendarPage(); break;
            case Place.Search: SearchPage(); break;
            case Place.Settings: OpenPreferences(); break;
            default: CollectionPage(); break;
        }
        PositionPage(offset);
    }

    private void OnKey(object sender, KeyEventArgs e)
    {
        if (e.Key == Key.Escape || e.Key == Key.System && e.SystemKey == Key.Left)
        {
            if (!e.IsRepeat) Back();
            e.Handled = true;
            return;
        }
        if (Shade.IsVisible) return;
        if (preferences != null)
        {
            if (Keyboard.Modifiers == ModifierKeys.Control && e.Key is Key.B or Key.J or Key.OemComma)
            {
                if (!e.IsRepeat && e.Key == Key.B) preferences.ToggleSidebar();
                if (!e.IsRepeat && e.Key == Key.J) ShowDownloads();
                e.Handled = true;
            }
            return;
        }
        if (Keyboard.Modifiers == (ModifierKeys.Shift | ModifierKeys.Control) && e.Key == Key.P)
        {
            if (!e.IsRepeat) OpenCommands();
            e.Handled = true;
            return;
        }
        if (e.OriginalSource is TextBoxBase or PasswordBox && e.Key != Key.F5) return;
        if (Keyboard.Modifiers == (ModifierKeys.Shift | ModifierKeys.Control) && e.Key == Key.O) { PickFolder(null); e.Handled = true; }
        else if (Keyboard.Modifiers == ModifierKeys.Control)
        {
            if (e.Key is Key.K or Key.F) Go(Place.Search);
            else if (e.Key == Key.O) PickFiles(null);
            else if (e.Key == Key.OemComma) OpenPreferences();
            else if (e.Key == Key.B) ToggleSidebar();
            else if (e.Key == Key.H) Go(Place.History);
            else if (e.Key == Key.L) Link(null);
            else if (e.Key == Key.J) ShowDownloads();
            else if (e.Key >= Key.D1 && e.Key <= Key.D4) Go((Place)(e.Key - Key.D1));
            else return;
            e.Handled = true;
        }
        else if (e.Key == Key.F5) { RefreshCatalog(); e.Handled = true; }
    }

    private void OnDrag(object sender, DragEventArgs e)
    {
        var allowed = e.AllowedEffects & (DragDropEffects.Link | DragDropEffects.Copy);
        e.Effects = preferences == null && !Shade.IsVisible && e.Data.GetDataPresent(DataFormats.FileDrop) ?
            (allowed.HasFlag(DragDropEffects.Link) ? DragDropEffects.Link : allowed) : DragDropEffects.None;
        e.Handled = true;
    }
    private void OnDrop(object sender, DragEventArgs e)
    {
        if (preferences == null && !Shade.IsVisible && e.Data.GetData(DataFormats.FileDrop) is string[] files) Import(files, details?.Show.Id == 0 ? null : details);
    }
    private void DragTitle(object sender, MouseButtonEventArgs e)
    {
        if (e.ClickCount == 2) ToggleWindow();
        else if (e.LeftButton == MouseButtonState.Pressed) DragMove();
    }
    private void ToggleWindow() => WindowState = WindowState == WindowState.Maximized ? WindowState.Normal : WindowState.Maximized;
    private void Scrolled(object sender, ScrollChangedEventArgs e)
    {
        if (e.OriginalSource != Scroll) return;
        UpdateBar(Scroll.VerticalOffset);
        if (restoringOffset is not { } offset || e.ExtentHeightChange <= 0) return;
        Scroll.ScrollToVerticalOffset(offset);
        if (Scroll.ScrollableHeight + .5 >= offset) restoringOffset = null;
    }
    private void UpdateBar(double offset)
    {
        Bar.Background = details != null && offset < 15 ? Brushes.Transparent : Ink(Base);
    }

    private void Notify(string message)
    {
        ToastText.Text = message;
        Toast.Visibility = Visibility.Visible;
        toastTimer.Stop();
        toastTimer.Start();
    }

    private void Save()
    {
        try { storage.Save(library); writeFailed = false; }
        catch (Exception ex) when (ex is IOException or UnauthorizedAccessException)
        { writeFailed = true; Notify("未能保存媒体库，请检查数据目录权限和磁盘空间。"); }
    }

    private bool CanLeavePlayer(Window owner)
    {
        if (!writeFailed) return true;
        Save();
        if (!writeFailed) return true;
        bool leave = MessageBox.Show(owner, "媒体库保存失败，最近的观看进度可能丢失。仍然关闭？",
            "Kazumi", MessageBoxButton.YesNo,MessageBoxImage.Warning,MessageBoxResult.No) == MessageBoxResult.Yes;
        if (leave) writeFailed = false;
        return leave;
    }
}
