using System.IO;
using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Media;
using System.Windows.Media.Imaging;
using System.Windows.Threading;
using Kazumi;
using Kazumi.Core;

internal static class Program
{
    [STAThread]
    static int Main(string[] args)
    {
        bool live = args.Contains("--online");
        string output = Path.GetFullPath(".builds/screens");
        string root = Path.GetFullPath(live ? ".builds/live" : ".builds/offline");
        Directory.CreateDirectory(output);
        var store = new LibraryStore(root);
        store.Save(new Library { Online = live, Theme = "Light", RotateFeatured = false });
        var app = new App();
        app.InitializeComponent();
        var sample = Path.Combine(AppContext.BaseDirectory,"Assets","Dusk.mp4");
        var w = new MainWindow(root,live ? [] : [sample]) { Width = 1180, Height = 780, ShowActivated = false, ShowInTaskbar = false };
        Window scope = w;
        w.Show();
        if (w.Sidebar.CornerRadius != new CornerRadius(0) || w.Sidebar.Margin != new Thickness(0) ||
            w.Sidebar.BorderThickness != new Thickness(0,0,1,0))
            throw new Exception("The Windows navigation must meet the window edges.");
        var status = 1;
        w.Dispatcher.InvokeAsync(async () =>
        {
            try
            {
                if (live)
                {
                    for (int i = 0; i < 50 && Find("人气番剧") == null; i++) await Task.Delay(300);
                    await Shot("home",4500);
                    Click("设置");
                    ChooseSettings();
                    await Shot("settingsLight",230);
                    Click("软件更新");
                    await Shot("updates",250);
                    Click("检查更新");
                    for (int i=0; i < 130 && Find("检查更新")==null; i++) await Task.Delay(250);
                    if (store.Load().LastUpdateCheck == null) throw new Exception("Windows release check failed");
                    Click("通用");
                    Click("深色");
                    scope.Close();
                    scope = w;
                    await Shot("homeDark",550);
                    if (store.Load().Theme != "Dark") throw new Exception("Persisted theme");
                    Click("设置");
                    ChooseSettings();
                    Click("浅色");
                    scope.Close();
                    scope = w;
                    await Shot("homeLight",550);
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
                    w.Width = 1600; w.Height = 940;
                    await Shot("wide",3700);
                    w.Width = 860; w.Height = 630;
                    await Shot("compact",750);
                    w.Width = 760; w.Height = 520;
                    await Shot("minimum",400);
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
                }
                Click("设置");
                ChooseSettings();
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
                    await Shot("playbackPrefs", 150);
                    Click("字幕与音轨");
                    Click("导入同名字幕");
                    if (store.Load().ImportSubtitles) throw new Exception("Subtitle preference");
                    await Shot("subtitlePrefs", 150);
                    Click("弹幕");
                    await Shot("danmakuPrefs", 150);
                    Click("关于 Kazumi");
                    await Shot("about", 150);
                    Click("视频源规则");
                    Click("管理规则");
                    scope = w;
                    await Shot("rules",250);
                    Click("离线示例");
                    Click("运行本地测试");
                    await Shot("rule-debug",700);
                    if (!Tree(w).OfType<TextBlock>().Any(t => t.Text == "搜索命中 2 部")) throw new Exception("Rule demo");
                    Click("返回");
                    Click("完成");
                    ChooseSettings();
                    scope.Close();
                    scope = w;
                    await WebMediaSmoke.RunAsync(root);
                    using var timeout = new CancellationTokenSource(TimeSpan.FromSeconds(9));
                    var sampleScore = await Task.Run(() => StreamProbe.Measure(sample, timeout.Token));
                    if (sampleScore == null) throw new Exception("Trial decode");
                    Console.WriteLine($"Trial decode {sampleScore.FirstFrameSeconds:0.00}s, {sampleScore.DownloadBps:0}bps");
                    var fallbacks = new Entry(new Show(-50, "测试回退"));
                    fallbacks.Bind([new(1, "缺失", sample)], "有效");
                    fallbacks.Bind([new(1, "缺失", sample + ".missing")], "无效");
                    var temp = new Library { Online = false };
                    var player = new PlayerWindow(fallbacks, fallbacks.Current!, temp, () => {}) { Owner = w, ShowInTaskbar = false, DataRoot = root };
                    player.Show();
                    await Task.Delay(2900);
                    player.Close();
                    if (fallbacks.Current!.Source != sample || fallbacks.Current.Position < 500) throw new Exception("Before-ready fallback");
                    Console.WriteLine("Fallback from unavailable preferred source passed.");
                    await RecognitionSmoke(root);
                    PlayerSmoke.TemporaryCredential();
                    await PlayerSmoke.Run(w, root, sample);
                }
                if (scope != w) { scope.Close(); scope = w; }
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
        void ChooseSettings()
        {
            scope = w.OwnedWindows.Cast<Window>().Single(x => x.Name == "PreferencesWindow");
            scope.UpdateLayout();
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
