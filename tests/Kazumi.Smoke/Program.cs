using System.IO;
using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Media;
using System.Windows.Input;
using System.Windows.Media.Imaging;
using System.Windows.Threading;
using Kazumi;
using Kazumi.Core;

internal static class Program
{
    [STAThread]
    static int Main(string[] args)
    {
        if (args is ["--installer-registration",var family,var number])
        {
            InstallerWizardSmoke.Registration(family,number);
            return 0;
        }
        if (args is ["--wizard" or "--wizard-dark" or "--wizard-install" or "--wizard-upgrade" or "--wizard-repair" or "--wizard-legacy" or "--wizard-interrupt",var identity])
        {
            InstallerWizardSmoke.Run(identity,args[0]);
            return 0;
        }
        if (args is ["--installer",var source])
        {
            var current = Version.Parse(BuildInfo.Version);
            var path = Path.GetFullPath(source);
            var msi = path.EndsWith(".msi",StringComparison.OrdinalIgnoreCase) ? path : path+".msi";
            WindowsInstallation.CheckPackage(msi,current);
            if (Directory.Exists(path)) IconSmoke.CheckExecutable(Path.Combine(path, "Kazumi.exe"));
            if (Directory.Exists(path) && WindowsInstallation.ValidateTarget(path,current))
                throw new Exception("Portable package misidentified");
            if (File.Exists(msi+".sha256"))
            {
                var digest = File.ReadAllText(msi+".sha256").Split(' ')[0];
                InstallerWizardSmoke.CheckCacheAsync(msi,digest,current).GetAwaiter().GetResult();
                using var locked = WindowsInstallation.VerifyAsync(msi,digest,current,default).GetAwaiter().GetResult();
                try
                {
                    using var bad = WindowsInstallation.VerifyAsync(msi,new string('0',64),current,default).GetAwaiter().GetResult();
                    throw new Exception("Accepted different installer digest");
                }
                catch (InvalidDataException) { }
            }
            try
            {
                WindowsInstallation.CheckPackage(msi,new Version(0,0,1));
                throw new Exception("Accepted wrong MSI product");
            }
            catch (InvalidDataException) { }
            Console.WriteLine("Windows Installer identity, version, package and portable mode verified.");
            return 0;
        }
        if (args is ["--recovery", .. var scenarios]) return HlsRecoverySmoke.Run(scenarios);
        if (args is ["--resume-bits-fixture", var testFolder, var testJob, var testOwner, var testEndpoint])
            return SystemTransferSmoke.ResumeFixture(testFolder, testJob, testOwner, testEndpoint);
        if (args is ["--background"])
        {
            SystemTransferSmoke.RunAsync().GetAwaiter().GetResult();
            return 0;
        }
        bool realRules = args is ["--live-rules", ..];
        bool directHome = args.Contains("--direct-home");
        bool direct = realRules || directHome || args.Contains("--web-pages") || args.Contains("--direct") || args.Contains("--rules-online");
        if (direct && !(realRules && args.Contains("--proxy"))) System.Net.Http.HttpClient.DefaultProxy = new System.Net.WebProxy();
        bool live = args.Contains("--online");
        string output = Path.GetFullPath(".builds/screens");
        string root = Path.GetFullPath(realRules ? ".builds/real-" + Guid.NewGuid().ToString("N") : directHome ? ".builds/home-" + Guid.NewGuid().ToString("N") : live ? ".builds/live" : ".builds/offline");
        Directory.CreateDirectory(output);
        var store = new LibraryStore(root);
        bool wheel = args.Contains("--wheel");
        bool settings = args.Contains("--settings");
        store.Save(wheel || settings ? HomeWheelSmoke.Sample() : new Library { Online = live || directHome, Theme = "Light", RotateFeatured = false });
        WindowsCredentialStore.UseTemporaryNamespace();
        var app = new App();
        app.InitializeComponent();
        var sample = Path.Combine(AppContext.BaseDirectory,"Assets","Dusk.mp4");
        bool empty = live || wheel || settings || direct ||
            args.Any(arg => arg is "--web" or "--audio" or "--icons" or "--resize" or "--selection" or "--quick-rules" or "--edges" or "--stress" or "--frame" or "--media" or "--transfers" or "--player" or "--probes");
        var w = new MainWindow(root, empty ? [] : [sample])
            { Width = 1180, Height = 780, ShowActivated = false, ShowInTaskbar = false };
        Window scope = w;
        app.MainWindow = w;
        w.Show();
        if (w.Sidebar.CornerRadius != new CornerRadius(0) || w.Sidebar.Margin != new Thickness(0) ||
            w.Sidebar.BorderThickness != new Thickness(0,0,1,0))
            throw new Exception("The Windows navigation must meet the window edges.");
        var status = 1;
        w.Dispatcher.InvokeAsync(async () =>
        {
            try
            {
                if (app.Windows.Count != 1 || app.MainWindow != w) throw new Exception("Unexpected window outside isolated smoke");
                if (realRules)
                {
                    try { status = await LiveRuleSmoke.Run(root,args[1..]); }
                    catch (Exception ex) { Console.WriteLine($"Live check stopped: {ex.GetType().Name} {ex.StackTrace?.Split('\n').FirstOrDefault()}"); status = 2; }
                    return;
                }
                if (args.Contains("--web") || args.Contains("--web-pages"))
                {
                    await WebMediaSmoke.RunAsync(root);
                    await WebFixtures.VerifyVisibleSearch(w);
                    if (args.Contains("--web")) await WebFixtures.MemoryPlaylist(root);
                    if (args.Contains("--web-pages")) await WebMediaSmoke.Pages(root, args.Skip(1).ToArray());
                    status = 0;
                    return;
                }
                if (args.Contains("--audio"))
                {
                    await AudioSwitchSmoke.Run(w, sample, args.Contains("--legacy-muted"));
                    status = 0;
                    return;
                }
                if (args.Contains("--icons"))
                {
                    await IconSmoke.Run(w, output, args is ["--icons", var previous] ? previous : null);
                    status = 0;
                    return;
                }
                if (args.Contains("--resize"))
                {
                    await ResizeSmoke.Run(w, root, sample);
                    status = 0;
                    return;
                }
                if (args.Contains("--selection"))
                {
                    await RouteSelectionSmoke.Run(w, root, sample);
                    status = 0;
                    return;
                }
                if (args.Contains("--quick-rules"))
                {
                    DirectSmoke.CheckPortrait();
                    Click("设置");
                    await Task.Delay(240);
                    Click("视频源规则");
                    Click("直连规则");
                    await Shot("rules-direct",180);
                    if (store.Load().Rules.Items.Count != 0) throw new Exception("Opening the list should not grant access");
                    Click("guangsu 安装并启用");
                    if (store.Load().Rules.Items.Single() is not { Name:"guangsu", Enabled:true })
                        throw new Exception("Single install");
                    Click("安装并启用 2 条");
                    Click("完成");
                    var saved = store.Load();
                    if (!saved.Rules.Items.Select(x=>x.Name).SequenceEqual(["guangsu","mdzy","lzizy"]) ||
                        SourceDiscovery.Enabled(saved).Count()!=3 || w.Shade.IsVisible || !w.SettingsHost.IsVisible)
                        throw new Exception("Quick rule persistence or return");
                    Console.WriteLine("Three opt-in rules installed from local data and restored.");
                    status = 0;
                    return;
                }
                if (directHome)
                {
                    await Shot("direct-home-first",6000);
                    await Shot("direct-home",9500);
                    if (!Tree(w.Page).OfType<Border>().Any(b => b.ActualWidth > 500 && b.Background is ImageBrush))
                        throw new Exception("Direct home backdrop did not load.");
                    Console.WriteLine($"Visible covers loaded: {Tree(w.Page).OfType<Border>().Count(b=>b.Background is ImageBrush)}");
                    Click("设置");
                    Click("视频源规则");
                    await Shot("sourcePrefs",220);
                    Click("规则仓库");
                    await RouteSelectionSmoke.Until(()=>Find("安装 lzizy")!=null,"open catalogue");
                    await Shot("direct-catalog",200);
                    Field("按名称搜索").Text="lziz";
                    w.UpdateLayout();
                    Click("安装 lzizy");
                    await RouteSelectionSmoke.Until(()=>Find("安装并启用")!=null,"verify single rule");
                    await Shot("direct-install",200);
                    Click("安装并启用");
                    if (store.Load().Rules.Items.Single() is not { Name:"lzizy", Enabled:true } ||
                        Field("按名称搜索").Text!="lziz" || Find("管理 lzizy")==null)
                        throw new Exception("Installation or list state");
                    Click("完成");
                    Click("代理与图片");
                    await RouteSelectionSmoke.Until(()=>!w.Toast.IsVisible,"rule confirmation dismissed");
                    await Shot("direct-network",180);
                    status = 0;
                    return;
                }
                if (direct)
                {
                    if (args.Contains("--rules-online"))
                        await DirectSmoke.CheckRules(root);
                    else await DirectSmoke.Run(root);
                    status = 0;
                    return;
                }
                if (args.Contains("--edges"))
                {
                    await WindowEdgeSmoke.Run(w, Click);
                    status = 0;
                    return;
                }
                if (settings)
                {
                    await SettingsNavigationSmoke.Run(w, Click, Find, Field, Shot);
                    status = 0;
                    return;
                }
                if (wheel)
                {
                    await HomeWheelSmoke.Run(w);
                    status = 0;
                    return;
                }
                if (args.Contains("--stress"))
                {
                    await LargeLibrary();
                    status = 0;
                    return;
                }
                if (args.Contains("--frame"))
                {
                    await FrameChecks();
                    status = 0;
                    return;
                }
                if (args.Contains("--transfers"))
                {
                    await TransferSmoke();
                    status = 0;
                    return;
                }
                if (args.Contains("--media"))
                {
                    await MediaCopySmoke();
                    status = 0;
                    return;
                }
                if (args.Contains("--probes"))
                {
                    await ProbeSmoke.Run(w, root, sample);
                    status = 0;
                    return;
                }
                if (args.Contains("--player"))
                {
                    await PlayerSmoke.CheckFallback(w, root, sample);
                    await PlayerSmoke.Run(w, root, sample);
                    status = 0;
                    return;
                }
                if (live)
                {
                    for (int i = 0; i < 50 && Find("人气番剧") == null; i++) await Task.Delay(300);
                    await Shot("home",4500);
                    Click("设置");
                    ChooseSettings();
                    await Shot("settingsLight",230);
                    Click("缓存管理");
                    await Shot("cache-populated",350);
                    scope.Width = 760;
                    scope.Height = 520;
                    Click("代理与图片");
                    await Shot("network-compact",250);
                    scope.Width = 1180;
                    scope.Height = 780;
                    Click("软件更新");
                    await Shot("updates",250);
                    Click("检查更新");
                    Click("代理与图片");
                    var draft = Field("代理主机");
                    draft.Text = "unsaved.example";
                    for (int i=0; i < 130 && store.Load().LastUpdateCheck == null; i++) await Task.Delay(250);
                    if (store.Load().LastUpdateCheck == null) throw new Exception("Windows release check failed");
                    if (Field("代理主机") != draft || draft.Text != "unsaved.example")
                        throw new Exception("An update completion replaced the active editor");
                    Console.WriteLine("Live GitHub check left an unrelated proxy draft intact.");
                    Click("通用");
                    Click("深色");
                    ExitSettings();
                    await Shot("homeDark",550);
                    if (store.Load().Theme != "Dark") throw new Exception("Persisted theme");
                    Click("设置");
                    ChooseSettings();
                    Click("浅色");
                    ExitSettings();
                    await Shot("homeLight",550);
                    var shelf = Tree(w).OfType<ScrollViewer>().First(x => x.PanningMode == PanningMode.HorizontalOnly && x.ScrollableWidth > 0);
                    if (!MainWindow.ScrollHorizontal(shelf, 120)) throw new Exception("Horizontal wheel not captured");
                    w.UpdateLayout();
                    if (shelf.HorizontalOffset <= 0) throw new Exception("Horizontal wheel offset");
                    MainWindow.ScrollHorizontal(shelf, -120);
                    w.UpdateLayout();
                    Click("查看详情");
                    await Shot("detail",1000);
                    Click("放送提醒");
                    Field("每周提醒时间（24 小时制）").Text = "03:17";
                    Click("保存提醒");
                    if (store.Load().Reminders.Single().Hour != 3) throw new Exception("Set reminder");
                    Click("放送提醒");
                    Click("移除提醒");
                    if (store.Load().Reminders.Count != 0) throw new Exception("Remove reminder");
                    Click("追番");
                    Click("加入喜爱");
                    Click("喜爱");
                    if (!store.Load().Entries.Single().Favorite) throw new Exception("Favorite");
                    Click("媒体库");
                    Click("想看");
                    Click("表格视图");
                    await Shot("table",3600);
                    Click("海报视图");
                    if (store.Load().Entries.Count != 1) throw new Exception("Follow");
                    Click("时间表");
                    await Shot("calendar",1400);
                    Click("只看追番");
                    Click("只看追番");
                    Click("本周放送");
                    var month = DateTime.Now;
                    string quarter = $"{month.Year} 年 {"冬春夏秋"[(month.Month - 1) / 3]}季";
                    Click(quarter);
                    await Shot("quarter",1800);
                    Click("搜索");
                    await Shot("search",700);
                    var query = Tree(w).OfType<TextBox>().Single(x => x.IsVisible);
                    query.Text = "葬送";
                    var submit = Tree(w).OfType<Button>().Last(b => b.IsVisible && AutomationProperties.GetName(b)=="搜索");
                    submit.RaiseEvent(new RoutedEventArgs(Button.ClickEvent));
                    for (int i=0;i<44 && Find("葬送的芙莉莲")==null;i++) await Task.Delay(250);
                    Click("葬送的芙莉莲");
                    await Shot("frieren",1600);
                    Click("第 1 集详情");
                    Click("标为看过");
                    Click("第 1 集详情");
                    Click("标为未看");
                    if (store.Load().History.Any()) throw new Exception("Episode unmark");
                    Click("返回");
                    Click("首页");
                    if (Find("返回") == null || Find("查看详情") != null)
                        throw new Exception("Home did not restore the previous detail");
                    Click("首页");
                    if (Find("查看详情") == null || Find("返回") != null)
                        throw new Exception("Reselecting Home did not return to its root");
                    Console.WriteLine("Restored Home details after Search and returned to the shelf on reselect.");
                    w.Width = 1600; w.Height = 940;
                    await Shot("wide",3700);
                    w.Width = 860; w.Height = 630;
                    await Shot("compact",750);
                    w.Width = 760; w.Height = 520;
                    await Shot("minimum",400);
                    var sidebarScroll = Tree(w.Sidebar).OfType<ScrollViewer>().Single();
                    if (sidebarScroll.ScrollableHeight > 1 || Find("快速命令") == null || Find("管理片单") == null)
                        throw new Exception($"Collapsed navigation overflow at minimum size: {sidebarScroll.ScrollableHeight}");
                }
                else
                {
                    await Shot("import",600);
                    Click("仅入库");
                    for (int i = 0; i < 100 && Find("整理本地作品") == null; i++) await Task.Delay(120);
                    await Shot("local",250);
                    if (store.Load().Entries.Single().Current?.Source != sample) throw new Exception("Import");
                    Click("整理本地作品");
                    Field("作品名称").Text = "暮色湖畔 · 剧集演示";
                    Click("保存名称");
                    Click("加入片单");
                    Click("新建片单");
                    Field("片单名称").Text = "周末放映";
                    Click("创建片单");
                    Click("完成");
                    if (store.Load().Entries.Single().Groups.Single() != "周末放映") throw new Exception("New group");
                    Click("周末放映");
                    await Shot("mylist",200);
                    Click("重命名");
                    Field("片单名称").Text = "周末片单";
                    Click("保存片单");
                    if (!store.Load().Entries.Single().Groups.Contains("周末片单")) throw new Exception("Rename group");
                    Click("删除片单");
                    Click("确认");
                    if (store.Load().Entries.Single().Groups.Count > 0) throw new Exception("Group membership");
                    Click("暮色湖畔 · 剧集演示");
                    Click("播放");
                    await Task.Delay(1200);
                    if (!w.IsEnabled || app.Windows.OfType<PlayerWindow>().Count() != 1) throw new Exception("Modeless player");
                    Click("媒体库");
                    Click("正在播放");
                    await Task.Delay(1850);
                    app.Windows.OfType<PlayerWindow>().Single().Close();
                    w.UpdateLayout();
                    var progress = store.Load().History.Single().Current!.Position;
                    if (progress < 500) throw new Exception("No playback progress");
                    Console.WriteLine($"Persisted {progress} ms");
                    Click(store.Load().History.Single().Show.Title);
                    Click("移除播放来源");
                    Click("确认");
                    var detached = store.Load().History.Single().Current!;
                    if (detached.HasSource || detached.Position != progress || !File.Exists(sample)) throw new Exception("Detach");
                    await Shot("offline",650);
                    await FrameChecks();
                }
                Click("设置");
                ChooseSettings();
                Click("通用");
                await Shot(live ? "prefs" : "offline-prefs",350);
                if (!live)
                {
                    Click("首页布局");
                    Click("下移精选推荐");
                    Click("我的喜爱");
                    var layout = store.Load().Layout;
                    if (!layout.Hidden.Contains(ShelfKind.Favorites) || layout.Order[0] != ShelfKind.Continue) throw new Exception("Reorder");
                    await Shot("home-layout", 200);
                    Click("恢复默认布局");
                    if (store.Load().Layout.Visible.Count() != 11) throw new Exception("Restore layout");
                    Click("播放");
                    Click("提高步长");
                    if (store.Load().SkipSeconds != 15) throw new Exception("Skip preference");
                    Click("下一个画质选项");
                    w.UpdateLayout();
                    var high = Tree(w).OfType<TextBlock>().Single(t => t.IsVisible && t.Text == "优先最高画质");
                    if (store.Load().StreamPreference != PlaybackImage.Highest || high.ActualWidth < 84)
                        throw new Exception("Highest quality value truncated or not saved");
                    await Shot("playbackPrefs", 150);
                    Click("上一个画质选项");
                    if (store.Load().StreamPreference != 0) throw new Exception("Could not restore adaptive default");
                    Click("最小化播放器后继续播放");
                    if (store.Load().BackgroundAudio) throw new Exception("Background audio preference");
                    Click("最小化播放器后继续播放");
                    Click("长按画面临时加速");
                    Click("横向滑动调整进度");
                    var savedControls = store.Load();
                    if (savedControls.TouchHold || savedControls.TouchSwipe) throw new Exception("Gesture preferences");
                    Click("长按画面临时加速");
                    Click("横向滑动调整进度");
                    Click("字幕与音轨");
                    Click("导入同名字幕");
                    if (store.Load().ImportSubtitles) throw new Exception("Subtitle preference");
                    await Shot("subtitlePrefs", 150);
                    Click("弹幕");
                    await Shot("danmakuPrefs", 150);
                    Click("代理与图片");
                    await Shot("network", 180);
                    Field("代理主机").Text = "bad/endpoint";
                    Click("保存代理");
                    if (store.Load().PublicProxy != null) throw new Exception("Bad proxy saved");
                    Field("代理主机").Text = "127.0.0.1";
                    Click("保存代理");
                    if (store.Load().PublicProxy?.Host != "127.0.0.1") throw new Exception("Missing saved proxy");
                    Click("恢复默认连接");
                    if (store.Load().PublicProxy != null) throw new Exception("Restore default connection");
                    Click("缓存管理");
                    await Shot("cache", 300);
                    Click("账号与数据");
                    await Shot("data", 180);
                    Click("WebDAV 同步");
                    await Shot("webdav", 160);
                    if (Find("连接并预览") != null) throw new Exception("Blank connection form should not be enabled");
                    Click("关于 Kazumi");
                    await Shot("about", 150);
                    Click("视频源规则");
                    await Shot("sourcePrefs", 180);
                    if (store.Load().ProbeSources) throw new Exception("Trial must default to off for a fresh library");
                    Click("管理规则");
                    await Shot("rules",250);
                    Click("离线示例");
                    Click("运行本地测试");
                    await Shot("rule-debug",700);
                    if (!Tree(w).OfType<TextBlock>().Any(t => t.Text == "搜索命中 2 部")) throw new Exception("Rule demo");
                    Click("返回");
                    Click("完成");
                    ChooseSettings();
                    ExitSettings();
                    Click("下载管理");
                    await Shot("downloads", 180);
                    Click("视频空间管理");
                    Click("返回下载队列");
                    Click("完成");
                    await BackupSmoke();
                    Click("设置");
                    ChooseSettings();
                    Click("播放");
                    Click("播放诊断");
                    for (int i = 0; i < 440 && Find("重新检测") == null; i++) await Task.Delay(100);
                    await Shot("diagnostic", 120);
                    if (!Tree(w.Dialog).OfType<TextBlock>().Any(t => t.Text.StartsWith("三项检测通过")))
                        throw new Exception("Diagnostics: " + string.Join(" / ", Tree(w.Dialog).OfType<TextBlock>().Select(t => t.Text)));
                    Click("重新检测");
                    Click("取消检测");
                    ExitSettings();
                    await WebMediaResolver.ClearSessionAsync(root);
                    await MediaCopySmoke();
                    await TransferSmoke();
                    await HlsSmoke.Run(root, sample);
                    await WebMediaSmoke.RunAsync(root);
                    using var timeout = new CancellationTokenSource(TimeSpan.FromSeconds(9));
                    var sampleScore = await Task.Run(() => StreamProbe.Measure(sample, timeout.Token));
                    if (sampleScore == null) throw new Exception("Trial decode");
                    Console.WriteLine($"Trial decode {sampleScore.FirstFrameSeconds:0.00}s, {sampleScore.DownloadBps:0}bps");
                    await PlayerSmoke.CheckFallback(w, root, sample);
                    await ProbeSmoke.Run(w, root, sample);
                    await RecognitionSmoke(root);
                    PlayerSmoke.TemporaryCredential();
                    await PlayerSmoke.Run(w, root, sample);
                }
                if (w.SettingsHost.IsVisible) ExitSettings();
                Click("添加媒体");
                await Shot(live ? "sources" : "offline-sources",300);
                status = 0;
            }
            catch (Exception ex) { Console.WriteLine(ex); }
            finally { w.Close(); app.Shutdown(); Dispatcher.CurrentDispatcher.BeginInvokeShutdown(DispatcherPriority.Background); }
        });
        Dispatcher.Run();
        return status;

        IEnumerable<DependencyObject> Tree(DependencyObject root)
        {
            yield return root;
            for (int i=0;i<VisualTreeHelper.GetChildrenCount(root);i++)
                foreach (var child in Tree(VisualTreeHelper.GetChild(root,i))) yield return child;
        }
        async Task FrameChecks()
        {
            DesktopFrameSmoke.Run(w);
            Click("快速命令");
            await Shot("commands",120);
            var filter = Field("搜索命令");
            void CommandKey(Key key)
            {
                filter.RaiseEvent(new KeyEventArgs(Keyboard.PrimaryDevice, PresentationSource.FromVisual(filter), 0, key)
                    { RoutedEvent = Keyboard.PreviewKeyDownEvent });
                w.UpdateLayout();
            }
            filter.Text = "none-matching";
            CommandKey(Key.Return);
            if (!w.Shade.IsVisible) throw new Exception("A missing command should never execute");
            filter.Text = "Ctrl+H";
            CommandKey(Key.Down);
            CommandKey(Key.Return);
            if (w.Shade.IsVisible || !Tree(w.ToolsLeft).OfType<TextBlock>().Any(t => t.Text == "观看历史"))
                throw new Exception("Command shortcut search");
            Click("快速命令");
            w.UpdateLayout();
            var search = Field("搜索命令");
            search.RaiseEvent(new KeyEventArgs(Keyboard.PrimaryDevice, PresentationSource.FromVisual(search), 0, Key.Escape)
                { RoutedEvent = Keyboard.PreviewKeyDownEvent });
            if (w.Shade.IsVisible || !w.Shell.IsEnabled) throw new Exception("Command cancel");
            Console.WriteLine("Command filter, unmatched Enter, history action and Escape passed.");
            Click("设置");
            ChooseSettings();
            DesktopFrameSmoke.Settings(w);
            Click("播放");
            scope.UpdateLayout();
            DesktopFrameSmoke.Settings(w);
            Click("关于 Kazumi");
            var scale = $"{VisualTreeHelper.GetDpi(w).DpiScaleX:P0}";
            var captions = Tree(scope).OfType<TextBlock>().Select(e => e.Text).ToList();
            if (!captions.Contains(scale) || !captions.Contains(w.Desktop.MaterialStatus))
                throw new Exception("Missing desktop status in About");
            Console.WriteLine($"Main window scale {scale}, backdrop {w.Desktop.MaterialStatus}.");
            await Shot("about",120);
            Click("软件更新");
            await Shot("updates",120);
            ExitSettings();
            Console.WriteLine("Desktop frame, non-client hit regions, occlusion and fallback passed.");
        }
        void ChooseSettings()
        {
            w.UpdateLayout();
            if (!w.SettingsHost.IsVisible || !w.SettingsHost.IsEnabled || w.Shell.IsVisible ||
                w.OwnedWindows.Count > 0 || w.Shade.IsVisible || scope != w)
                throw new Exception("Settings must be part of the active main window");
        }
        void ExitSettings()
        {
            ChooseSettings();
            Click("返回");
            if (w.SettingsHost.IsVisible || !w.Shell.IsVisible || !w.Shell.IsEnabled)
                throw new Exception("Expected the original page after returning from settings");
        }
        TextBox Field(string name) => Tree(scope).OfType<TextBox>().First(b =>
            b.IsVisible && b.IsEnabled && AutomationProperties.GetName(b) == name);
        Button? Find(string name) => Tree(scope).OfType<Button>().FirstOrDefault(b => b.IsVisible && b.IsEnabled && AutomationProperties.GetName(b)==name);
        void Click(string name)
        {
            var b = Find(name) ?? throw new Exception("Missing action " + name);
            b.RaiseEvent(new RoutedEventArgs(Button.ClickEvent));
            scope.UpdateLayout();
        }
        async Task LargeLibrary()
        {
            var temp = Path.Combine(root,"large-library");
            var disk = new LibraryStore(temp);
            var initial = new Library { Online = false, Theme = "Light", RotateFeatured = false, TableView = true };
            for (int id = 1; id <= 10000; id++)
            {
                var entry = new Entry(new Show(-id,"大型片库 "+id)) { Status = WatchStatus.Wish };
                for (int n = 1; n <= 12; n++)
                    entry.Items.Add(new Episode(n,"本地分集 "+n,id == 10000 && n == 1 ? sample : $"samples/{id}/{n}.mp4"));
                initial.Entries.Add(entry);
            }
            disk.Save(initial);
            var clock = System.Diagnostics.Stopwatch.StartNew();
            var window = new MainWindow(temp,[]) { Width = 1180, Height = 780, ShowActivated = false, ShowInTaskbar = false };
            try
            {
                scope = window;
                window.Show();
                window.UpdateLayout();
                long home = clock.ElapsedMilliseconds;
                clock.Restart();
                Click("媒体库");
                long table = clock.ElapsedMilliseconds;
                int VisibleRows() => Tree(window).OfType<Button>().Count(x => x.IsVisible &&
                    AutomationProperties.GetName(x).StartsWith("播放 大型片库 ",StringComparison.Ordinal));
                if (VisibleRows() is < 1 or > 96) throw new Exception("Expected paged library");
                clock.Restart();
                Field("筛选作品").Text = "大型片库 10000";
                window.UpdateLayout();
                long filter = clock.ElapsedMilliseconds;
                if (VisibleRows() != 1) throw new Exception("Media library filter");
                Console.WriteLine($"WPF 10000 works: home {home} ms, paged table {table} ms, single-title filter {filter} ms.");
                Click("播放 大型片库 10000");
                string marker = Path.Combine(temp,"library.json.progress");
                var player = app.Windows.OfType<PlayerWindow>().Single();
                for (int i=0; i<280 && !File.Exists(marker); ++i) await Task.Delay(100);
                if (!File.Exists(marker)) throw new Exception("No checkpoint written by live player");
                var during = new LibraryStore(temp).Load().Entries.Single(e => e.LibraryId == -10000).Current?.Resume ?? 0;
                if (during < 500) throw new Exception("Empty playing checkpoint");
                player.Close();
                var after = disk.Load().Entries.Single(e => e.LibraryId == -10000).Current?.Resume ?? 0;
                if (File.Exists(marker) || after < during) throw new Exception("Normal close did not consolidate checkpoint");
                Console.WriteLine($"WPF live playback checkpoint recovered at {during} ms, saved on close at {after} ms.");
            }
            finally
            {
                window.Close();
                scope = w;
            }
        }
        async Task MediaCopySmoke()
        {
            string temp = Path.Combine(root, "media-storage");
            var disk = new LibraryStore(temp);
            disk.Save(new Library { Online = false, Theme = "Light", ImportSubtitles = true });
            string file = Path.Combine(temp, "暮色湖畔 S01E01.mp4");
            string subtitle = Path.ChangeExtension(file, ".srt");
            File.Copy(sample, file, true);
            File.WriteAllText(subtitle, "1\n00:00:01,000 --> 00:00:02,000\n暮色湖畔\n");
            var window = new MainWindow(temp, [file])
                { Width = 1010, Height = 740, ShowActivated = false, ShowInTaskbar = false };
            try
            {
                scope = window;
                window.Show();
                await Ready("复制到媒体库");
                Click("复制到媒体库");
                await Ready("仅入库");
                await Shot("copy-import", 160);
                Click("仅入库");
                await Ready("整理本地作品");
                var saved = disk.Load();
                var files = new MediaStore(temp);
                var copy = saved.MediaCopies.Single();
                string stored = files.Video(copy);
                if (!File.Exists(stored) || !File.Exists(files.Subtitle(copy)) ||
                    saved.Entries.Single().Current?.Source != stored) throw new Exception("Missing managed copy");
                string moved = Path.ChangeExtension(file, ".moved");
                File.Move(file, moved, true);
                try
                {
                    if (await Task.Run(() => StreamProbe.Measure(stored, default)) == null)
                        throw new Exception("Copied MP4 cannot play on its own");
                }
                finally { File.Move(moved, file); }
                Click("快速命令");
                Field("搜索命令").Text = "媒体库副本";
                await Ready("媒体库副本");
                Click("媒体库副本");
                await Ready("移除副本");
                await Shot("copies", 160);
                Click("移除副本");
                Click("确认");
                await Ready("视频空间管理");
                var final = disk.Load();
                if (final.MediaCopies.Count != 0 || final.Entries.Single().Current?.Source != file ||
                    File.Exists(stored) || !File.Exists(file) || !File.Exists(subtitle))
                    throw new Exception("Removing the copy must keep both originals");
                Console.WriteLine("Media UI: estimated, copied, decoded without original and removed only the managed copy.");
            }
            finally { window.Close(); scope = w; }

            async Task Ready(string label)
            {
                for (int i = 0; i < 240 && Find(label) == null; i++) await Task.Delay(50);
                if (Find(label) == null) throw new Exception($"Media action {label}, {window.SheetTitle.Text}");
            }
        }
        async Task TransferSmoke()
        {
            var temp = Path.Combine(root, "transfer");
            var disk = new LibraryStore(temp);
            var daylight = new Entry(new Show(77, "暮色湖畔 · 离线试播")) { Status = WatchStatus.Watching };
            daylight.Bind(Enumerable.Range(1, 4).Select(n => new Episode(n, $"第 {n} 集",
                $"https://media.example.org/demo-{n}.mp4")), "视频直链");
            disk.Save(new Library { Entries = [daylight], Online = false, AutoMatch = false, ProbeSources = false, Theme = "Light" });
            var handler = new SampleStream(sample);
            using var client = new System.Net.Http.HttpClient(handler);
            var window = new MainWindow(temp, [])
            {
                Width = 1080, Height = 726, ShowActivated = false, ShowInTaskbar = false,
                OfflineFactory = files => new OfflineTransfer(files, client)
            };
            try
            {
                scope = window;
                window.Show();
                window.UpdateLayout();
                Click("媒体库");
                Click(daylight.Show.Title);
                Click("选集下载");
                await Shot("download-select", 200);
                Click("开始下载");
                Click("Windows 后台传输");
                await Shot("system-download", 170);
                Click("应用内下载");
                if (handler.Requests != 0 || disk.Load().Downloads.Count != 0) throw new Exception("Unconfirmed download");
                Click("有权保存，加入队列");
                await handler.Started.Task.WaitAsync(TimeSpan.FromSeconds(5));
                Click("暂停");
                await Ready("继续");
                if (disk.Load().Downloads.Single().UseWindows || disk.Load().Downloads.Single().State != OfflineState.Paused) throw new Exception("Pause not saved");
                Click("继续");
                await Ready("离线播放");
                var state = disk.Load();
                var job = state.Downloads.Single();
                var copy = new OfflineFiles(temp).Inventory(state, job)!;
                if (handler.Requests != 2 || job.State != OfflineState.Ready || !File.Exists(copy.Path) ||
                    !File.ReadAllBytes(sample).SequenceEqual(File.ReadAllBytes(copy.Path)) ||
                    state.Entries.Single().Find(job.Number)?.Source != copy.Path) throw new Exception("Offline validation");
                await Shot("download-queue", 180);
                Click("离线播放");
                await Task.Delay(1900);
                Click("下载管理");
                Click("视频空间管理");
                await Ready("只选已看完");
                if (Find("选择整部") != null) throw new Exception("Active playback must block removal");
                Click("返回下载队列");
                Click("完成");
                app.Windows.OfType<PlayerWindow>().Single().Close();
                window.UpdateLayout();
                if (disk.Load().History.Single().Current?.Position is not > 250) throw new Exception("Offline playback");
                Click("下载管理");
                Click("视频空间管理");
                await Ready("选择整部");
                Click("选择整部");
                await Shot("storage", 170);
                Click("移除所选");
                Click("确认");
                var remaining = disk.Load();
                if (remaining.Downloads.Count != 0 || File.Exists(copy.Path) || !File.Exists(sample) ||
                    remaining.History.Single().Current?.Primary?.Online != true) throw new Exception("Original source lost");
                Console.WriteLine("Offline UI: confirmation, pause, resume, decode, play, protect active file and remove passed.");
            }
            finally { window.Close(); scope = w; }

            async Task Ready(string label)
            {
                for (int i = 0; i < 240 && Find(label) == null; i++) await Task.Delay(50);
                if (Find(label) == null) throw new Exception($"Queue action {label}, {window.SheetTitle.Text}, {disk.Load().Downloads.FirstOrDefault()?.Error}");
            }
        }
        async Task BackupSmoke()
        {
            var imported = new Library();
            var show = new Show(101, "星辰");
            var story = new Entry(show) { Status = WatchStatus.Watching, Favorite = true, Groups = ["周末放映"] };
            story.MarkWatched(2, true);
            imported.Store(story);
            var file = Path.Combine(root, "export.json");
            MainWindow.WriteBackupFile(file, LibraryExchange.Export(imported), default);
            using (var stop = new CancellationTokenSource())
            {
                stop.Cancel();
                try { MainWindow.WriteBackupFile(file, [1,2,3], stop.Token); throw new Exception("Canceled overwrite"); }
                catch (OperationCanceledException) { }
            }
            w.PreviewBackup(await LibraryExchange.ReadFileAsync(file, default), false);
            await AwaitAction("合并到本机");
            Click("合并到本机");
            await AwaitDismiss();
            var local = store.Load();
            if (local.Entries.Count != 2 || local.Resolve(show).Current?.Number != 2 || !local.Entries.Any(e => e.Private))
                throw new Exception("Preview merge lost local data");
            story.Status = WatchStatus.Finished; story.Favorite = false; story.IntroSeconds = 90;
            story.MarkWatched(3, true);
            imported.Store(new Entry(new Show(102, "日落")) { Favorite = true, Groups = ["收藏"] });
            int writes = 0;
            Task Write(byte[] bytes, CancellationToken token)
            {
                token.ThrowIfCancellationRequested();
                var sending = LibraryExchange.Import(bytes, true);
                if (sending.Entries.Count != 2 || sending.Resolve(show).Status != WatchStatus.Finished ||
                    store.Load().Resolve(show).Status != WatchStatus.Watching)
                    throw new Exception("Upload missing content or premature local commit");
                writes++;
                return Task.CompletedTask;
            }
            var other = LibraryExchange.Export(imported, true);
            w.PreviewBackup(other, true, Write, "示例媒体库 · Kazumi-Library-v1.json");
            await AwaitAction("合并并写回");
            await Shot("compare", 160);
            Click("星辰 · 远端 · 看完 · 片头 90 秒");
            Click("合并并写回");
            if (writes != 0) throw new Exception("Remote write without confirmation");
            Click("返回对照");
            Click("取消");
            if (writes != 0 || store.Load().Resolve(show).Status != WatchStatus.Watching) throw new Exception("Canceled preview");
            w.PreviewBackup(other, true, Write);
            await AwaitAction("合并并写回");
            Click("星辰 · 远端 · 看完 · 片头 90 秒");
            Click("合并并写回");
            Click("确认写回");
            await AwaitDismiss();
            if (writes != 1 || store.Load().Resolve(show).Status != WatchStatus.Finished) throw new Exception("Confirmed merge");
            Console.WriteLine("Local import, WebDAV confirmation, cancellation and fake upload passed.");
            async Task AwaitAction(string name)
            {
                for (int i = 0; i < 100 && Find(name) == null; i++) await Task.Delay(40);
                if (Find(name) == null) throw new Exception("Backup dialog missing " + name);
            }
            async Task AwaitDismiss()
            {
                for (int i = 0; i < 100 && w.Shade.IsVisible; i++) await Task.Delay(40);
                if (w.Shade.IsVisible) throw new Exception("Backup dialog failed: " + w.SheetTitle.Text);
                w.UpdateLayout();
            }
        }
        async Task RecognitionSmoke(string folder)
        {
            string file = Path.Combine(folder, "test-caption.png");
            var title = new TextBlock
            {
                FontFamily = new FontFamily("Segoe UI"), FontSize = 56, Padding = new Thickness(50),
                Background = Brushes.White, Foreground = Brushes.Black, Text = "KAZUMI NATIVE"
            };
            var size = new Size(620,190);
            title.Measure(size);
            title.Arrange(new Rect(size));
            var bitmap = new RenderTargetBitmap(620, 190, 96, 96, PixelFormats.Pbgra32);
            bitmap.Render(title);
            var encoder = new PngBitmapEncoder();
            encoder.Frames.Add(BitmapFrame.Create(bitmap));
            using (var output = File.Create(file)) encoder.Save(output);
            var preview = SearchRecognition.Preview(file, CancellationToken.None);
            var candidates = await SearchRecognition.ReadAsync(preview, CancellationToken.None);
            if (!candidates.Any(text => text.Contains("KAZUMI",StringComparison.OrdinalIgnoreCase)))
                throw new Exception("OCR did not recognize the synthetic title: " + string.Join(", ",candidates));
            Console.WriteLine("Offline OCR and in-memory JPEG re-encoding passed.");
        }
        async Task Shot(string name,int wait)
        {
            await Task.Delay(wait);
            scope.UpdateLayout();
            var bitmap = new RenderTargetBitmap((int)scope.ActualWidth,(int)scope.ActualHeight,96,96,PixelFormats.Pbgra32);
            bitmap.Render(scope);
            var png = new PngBitmapEncoder();
            png.Frames.Add(BitmapFrame.Create(bitmap));
            using var file = File.Create(Path.Combine(output,name+".png"));
            png.Save(file);
            Console.WriteLine(name);
        }
    }
}
