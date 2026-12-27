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
        store.Save(new Library { Online = live });
        var app = new App();
        app.InitializeComponent();
        var sample = Path.Combine(AppContext.BaseDirectory,"Assets","Dusk.mp4");
        var w = new MainWindow(root,live ? [] : [sample]) { Width = 1320, Height = 850, ShowActivated = false, ShowInTaskbar = false };
        w.Show();
        var status = 1;
        w.Dispatcher.InvokeAsync(async () =>
        {
            try
            {
                if (live)
                {
                    for (int i = 0; i < 50 && Find("人气番剧") == null; i++) await Task.Delay(300);
                    await Shot("home",4500);
                    Click("查看详情");
                    await Shot("detail",1000);
                    Click("追番");
                    Click("我的追番");
                    if (store.Load().Entries.Count != 1) throw new Exception("Follow");
                    Click("时间表");
                    await Shot("calendar",2800);
                    Click("搜索");
                    await Shot("search",700);
                    var query = Tree(w).OfType<TextBox>().Single(x => x.IsVisible);
                    query.Text = "葬送";
                    var submit = Tree(w).OfType<Button>().Last(b => b.IsVisible && AutomationProperties.GetName(b)=="搜索");
                    submit.RaiseEvent(new RoutedEventArgs(Button.ClickEvent));
                    for (int i=0;i<44 && Find("葬送的芙莉莲")==null;i++) await Task.Delay(250);
                    Click("葬送的芙莉莲");
                    await Shot("frieren",1300);
                    Click("返回");
                    Click("首页");
                    w.Width = 860; w.Height = 630;
                    await Shot("compact",750);
                    w.Width = 760; w.Height = 540;
                    await Shot("minimum",400);
                }
                else
                {
                    await Shot("import",600);
                    Click("仅入库");
                    await Shot("local",500);
                    if (store.Load().Entries.Single().Current?.Source != sample) throw new Exception("Import");
                    var clock = new DispatcherTimer { Interval = TimeSpan.FromMilliseconds(3500) };
                    clock.Tick += (_,_) =>
                    {
                        clock.Stop();
                        app.Windows.OfType<PlayerWindow>().Single().Close();
                    };
                    clock.Start();
                    Click("播放");
                    var progress = store.Load().History.Single().Current!.Position;
                    if (progress < 500) throw new Exception("No playback progress");
                    Console.WriteLine($"Persisted {progress} ms");
                    Click("移除播放来源");
                    Click("确认");
                    var detached = store.Load().History.Single().Current!;
                    if (detached.HasSource || detached.Position != progress || !File.Exists(sample)) throw new Exception("Detach");
                    await Shot("offline",650);
                }
                Click("设置");
                await Shot(live ? "prefs" : "offline-prefs",350);
                if (!live)
                {
                    Click("视频源规则");
                    await Shot("rules",250);
                    Click("离线示例");
                    Click("运行本地测试");
                    await Shot("rule-debug",700);
                    if (!Tree(w).OfType<TextBlock>().Any(t => t.Text == "搜索命中 2 部")) throw new Exception("Rule demo");
                    Click("返回");
                    Click("完成");
                    await WebMediaSmoke.RunAsync(root);
                    using var timeout = new CancellationTokenSource(TimeSpan.FromSeconds(9));
                    var sampleScore = await Task.Run(() => StreamProbe.Measure(sample, timeout.Token));
                    if (sampleScore == null) throw new Exception("Trial decode");
                    Console.WriteLine($"Trial decode {sampleScore.FirstFrameSeconds:0.00}s, {sampleScore.DownloadBps:0}bps");
                    var fallbacks = new Entry(new Show(-50, "测试回退"));
                    fallbacks.Bind([new(1, "缺失", sample)], "有效");
                    fallbacks.Bind([new(1, "缺失", sample + ".missing")], "无效");
                    var temp = new Library { Online = false };
                    var player = new PlayerWindow(fallbacks, fallbacks.Current!, temp, () => {}) { Owner = w, ShowInTaskbar = false };
                    player.Show();
                    await Task.Delay(2900);
                    player.Close();
                    if (fallbacks.Current!.Source != sample || fallbacks.Current.Position < 500) throw new Exception("Before-ready fallback");
                    Console.WriteLine("Fallback from unavailable preferred source passed.");
                }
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
        Button? Find(string name) => Tree(w).OfType<Button>().FirstOrDefault(b => b.IsVisible && AutomationProperties.GetName(b)==name);
        void Click(string name)
        {
            var b = Find(name) ?? throw new Exception("Missing action " + name);
            b.RaiseEvent(new RoutedEventArgs(Button.ClickEvent));
            w.UpdateLayout();
        }
        async Task Shot(string name,int wait)
        {
            await Task.Delay(wait);
            w.UpdateLayout();
            var bitmap = new RenderTargetBitmap((int)w.ActualWidth,(int)w.ActualHeight,96,96,PixelFormats.Pbgra32);
            bitmap.Render(w);
            var png = new PngBitmapEncoder();
            png.Frames.Add(BitmapFrame.Create(bitmap));
            using var file = File.Create(Path.Combine(output,name+".png"));
            png.Save(file);
            Console.WriteLine(name);
        }
    }
}
