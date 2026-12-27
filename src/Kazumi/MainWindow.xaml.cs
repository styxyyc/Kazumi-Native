using System.Windows;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Media;
using System.Windows.Threading;
using static Kazumi.Design;

namespace Kazumi;

public partial class MainWindow : Window
{
    private enum Place { Home, Library, Calendar, Search, Following, History, Local, Settings, Popular }
    private static readonly (string Icon, string Label)[] Menu =
    [
        ("home","首页"), ("library","媒体库"), ("date","时间表"), ("search","搜索"),
        ("heart","我的追番"), ("history","观看历史"), ("folder","本地视频"), ("setup","设置"), ("star","人气番剧")
    ];

    private readonly string dataRoot;
    private readonly LibraryStore storage;
    private readonly Library library;
    private readonly Catalog catalog;
    private readonly ArtworkCache art;
    private readonly Entry demo;
    private readonly DispatcherTimer toastTimer = new() { Interval = TimeSpan.FromSeconds(3.5) };
    private readonly DispatcherTimer reflow = new() { Interval = TimeSpan.FromMilliseconds(130) };
    private readonly Dictionary<Place, double> offsets = [];
    private Place place;
    private Place? previous;
    private Entry? details;
    private bool narrow, shortWindow, folded, busy, ready;
    private double Inset => Main.ActualWidth < 820 ? 26 : 38;
    private double Interior => Math.Max(560, Main.ActualWidth - 2*Inset);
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
        catalog = new Catalog(root);
        art = new ArtworkCache(root);
        demo = new Entry(new Show(0, "暮色湖畔", Image: Asset("Dusk.png"), Banner: Asset("Dusk.png"),
            Summary: "落日沉入远山，星光渐次亮起。用这段静音短片试试播放、快进和全屏。"))
        { Items = [new Episode(1, "暮色湖畔", Asset("Dusk.mp4"))] };
        InitializeComponent();
        Icon = new System.Windows.Media.Imaging.BitmapImage(new Uri(Asset("AppIcon.png")));
        Mark.Source = Icon;
        Width = Math.Min(Width, SystemParameters.WorkArea.Width * .94);
        Height = Math.Min(Height, SystemParameters.WorkArea.Height * .94);
        toastTimer.Tick += (_, _) => { Toast.Visibility = Visibility.Collapsed; toastTimer.Stop(); };
        Shade.MouseLeftButtonDown += (_, e) => { if (e.OriginalSource == Shade) Dismiss(); };
        reflow.Tick += (_, _) => { reflow.Stop(); Refresh(); };
        SizeChanged += (_, _) =>
        {
            Sheet.MaxHeight = Math.Max(320, ActualHeight - 68);
            if (narrow != (ActualWidth < 1000) || shortWindow != (ActualHeight < 620))
            {
                narrow = ActualWidth < 1000;
                shortWindow = ActualHeight < 620;
                BuildRail();
            }
            if (ready) { reflow.Stop(); reflow.Start(); }
        };
        StateChanged += (_, _) =>
        {
            Frame.Margin = WindowState == WindowState.Maximized ? new Thickness(SystemParameters.WindowResizeBorderThickness.Left + 4) : new(0);
            Caption();
        };
        Loaded += (_, _) =>
        {
            ready = true;
            BuildRail();
            Caption();
            Render();
            if (library.Online) FetchHome();
            if (args.Length > 0) Import(args, null);
        };
        Closed += (_, _) => { network.Cancel(); sheetWork.Cancel(); searchWork.Cancel(); reflow.Stop(); toastTimer.Stop(); };
        MouseDown += (_, e) => { if (e.ChangedButton == MouseButton.XButton1) Back(); };
    }

    private void Caption()
    {
        Windows.Children.Clear();
        foreach (var button in new[] {
            Tool("min", "最小化", () => WindowState = WindowState.Minimized, 36, 15),
            Tool(WindowState == WindowState.Maximized ? "restore" : "max", "最大化或还原", ToggleWindow, 36, 15),
            Tool("close", "关闭", Close, 36, 16) })
        {
            button.Width = 45;
            Windows.Children.Add(button);
        }
    }

    private void BuildRail()
    {
        var small = narrow || folded;
        Rail.Width = new(small ? 76 : 198);
        Wordmark.Visibility = small ? Visibility.Collapsed : Visibility.Visible;
        Brand.Margin = new(small ? 1 : 7, 0, 0, 0);
        Navigation.Children.Clear();
        Utilities.Children.Clear();
        for (int i = 0; i <= (int)Place.Local; i++)
        {
            var p = (Place)i;
            if (p == Place.Following)
            {
                Navigation.Children.Add(Line().Gap(9,shortWindow ? 8 : 17,9,shortWindow ? 8 : 18));
                if (!small && !shortWindow) Navigation.Children.Add(Text("个人", 12, Quiet, true).Gap(16,0,0,9));
            }
            Navigation.Children.Add(Item(Menu[i].Icon, Menu[i].Label, () => Go(p), (place == Place.Popular ? Place.Home : place) == p));
        }
        Utilities.Children.Add(Item("plus","添加媒体", () => Sources(null)));
        Utilities.Children.Add(Item("setup","设置", () => Go(Place.Settings), place == Place.Settings));

        Button Item(string icon, string label, Action action, bool active = false)
        {
            var color = active ? Amber : "#C5C6CE";
            var row = Row(IconOf(icon, 20, color));
            if (!small) row.Children.Add(Text(label, 15, active ? Amber : "#DBDCE1", active).Gap(15));
            var button = ButtonOf(row, label, action, active ? "#20FF994E" : "#00000000");
            button.Height = shortWindow ? 37 : 44;
            if (small) button.ToolTip = label;
            else
            {
                button.HorizontalContentAlignment = HorizontalAlignment.Left;
                button.Padding = new(16,0,0,0);
            }
            return button.Gap(b:5);
        }
    }

    private void Toolbar()
    {
        ToolsLeft.Children.Clear();
        ToolsRight.Children.Clear();
        if (details != null || previous != null)
            ToolsLeft.Children.Add(Tool("back", "返回", Back, 36, 21));
        else if (!narrow)
            ToolsLeft.Children.Add(Tool("sidebar", folded ? "展开侧栏" : "收起侧栏", () =>
            {
                folded = !folded;
                BuildRail();
                Main.UpdateLayout();
                Refresh();
            }, 36, 19, "#E3E4EC"));

        if (place != Place.Search || details != null)
        {
            var search = ButtonOf(Row(IconOf("search", 16), Text("搜索番剧", 13, "#EBEBEF").Gap(9,0,38),
                Text("Ctrl K", 12, "#BEC0CA")), "搜索番剧", () => Go(Place.Search), "#851C1D25");
            search.SetResourceReference(StyleProperty, "Rounded");
            search.Padding = new(14,0,14,0);
            search.Height = 33;
            ToolsRight.Children.Add(search.Gap(r:10));
        }
        var add = Tool("plus", "添加媒体  Ctrl+O", () => Sources(null), 33, 19);
        add.Background = Ink("#851C1D25");
        add.SetResourceReference(StyleProperty, "Rounded");
        ToolsRight.Children.Add(add);
    }

    private void Go(Place to, bool nested = false)
    {
        if (Shade.IsVisible) Dismiss();
        if (details == null) offsets[place] = to == place ? 0 : Scroll.VerticalOffset;
        previous = nested ? place : null;
        details = null;
        place = to;
        BuildRail();
        Render(offsets.GetValueOrDefault(place));
    }

    private void Back()
    {
        if (Shade.IsVisible) Dismiss();
        else if (details != null)
        {
            details = null;
            Render(offsets.GetValueOrDefault(place));
        }
        else if (previous is { } p) Go(p);
        else if (place != Place.Home) Go(Place.Home);
    }

    private void Refresh() => Render(Scroll.VerticalOffset);

    private void Render(double offset = 0)
    {
        searchWork.Cancel();
        Toolbar();
        Page.Children.Clear();
        if (details != null) DetailPage(details);
        else switch (place)
        {
            case Place.Home: Home(); break;
            case Place.Calendar: CalendarPage(); break;
            case Place.Search: SearchPage(); break;
            case Place.Settings: Settings(); break;
            default: CollectionPage(); break;
        }
        Scroll.ScrollToVerticalOffset(offset);
        UpdateBar(offset);
    }

    private async void FetchHome()
    {
        if (!library.Online) return;
        network.Cancel();
        network.Dispose();
        network = new();
        var token = network.Token;
        busy = true;
        await Task.WhenAll(Popular(), Schedule());
        if (!token.IsCancellationRequested)
        {
            busy = false;
            if (details == null && place is Place.Home or Place.Calendar or Place.Popular) Refresh();
        }

        async Task Popular()
        {
            try
            {
                var list = await catalog.PopularAsync(token);
                if (token.IsCancellationRequested) return;
                popular = list;
                if (details == null && place == Place.Home) Refresh();
            }
            catch (Exception e) when (e is HttpRequestException or OperationCanceledException) { }
        }
        async Task Schedule()
        {
            try
            {
                var data = await catalog.CalendarAsync(token);
                if (!token.IsCancellationRequested) calendar = data;
            }
            catch (Exception e) when (e is HttpRequestException or OperationCanceledException) { }
        }
    }

    private void OnKey(object sender, KeyEventArgs e)
    {
        if (e.Key == Key.Escape) { Back(); e.Handled = true; return; }
        if (Shade.IsVisible) return;
        if (Keyboard.Modifiers == ModifierKeys.Control)
        {
            if (e.Key is Key.K or Key.F) Go(Place.Search);
            else if (e.Key == Key.O) PickFiles(null);
            else if (e.Key >= Key.D1 && e.Key <= Key.D4) Go((Place)(e.Key - Key.D1));
            else return;
            e.Handled = true;
        }
        else if (e.Key == Key.F5) { FetchHome(); e.Handled = true; }
        else if (e.Key == Key.System && e.SystemKey == Key.Left) { Back(); e.Handled = true; }
    }

    private void OnDrag(object sender, DragEventArgs e)
    {
        var allowed = e.AllowedEffects & (DragDropEffects.Link | DragDropEffects.Copy);
        e.Effects = !Shade.IsVisible && e.Data.GetDataPresent(DataFormats.FileDrop) ?
            (allowed.HasFlag(DragDropEffects.Link) ? DragDropEffects.Link : allowed) : DragDropEffects.None;
        e.Handled = true;
    }
    private void OnDrop(object sender, DragEventArgs e)
    {
        if (!Shade.IsVisible && e.Data.GetData(DataFormats.FileDrop) is string[] files) Import(files, details?.Show.Id == 0 ? null : details);
    }
    private void DragTitle(object sender, MouseButtonEventArgs e)
    {
        if (e.ClickCount == 2) ToggleWindow();
        else if (e.LeftButton == MouseButtonState.Pressed) DragMove();
    }
    private void ToggleWindow() => WindowState = WindowState == WindowState.Maximized ? WindowState.Normal : WindowState.Maximized;
    private void Scrolled(object sender, ScrollChangedEventArgs e) => UpdateBar(Scroll.VerticalOffset);
    private void UpdateBar(double offset) => Bar.Background = offset > 15 || (details == null && place != Place.Home)
        ? Ink("#FB101114") : System.Windows.Media.Brushes.Transparent;

    private void Notify(string message)
    {
        ToastText.Text = message;
        Toast.Visibility = Visibility.Visible;
        toastTimer.Stop();
        toastTimer.Start();
    }

    private void Save()
    {
        try { storage.Save(library); }
        catch (Exception ex) when (ex is IOException or UnauthorizedAccessException)
        { Notify("未能保存媒体库，请检查数据目录权限和磁盘空间。"); }
    }
}
