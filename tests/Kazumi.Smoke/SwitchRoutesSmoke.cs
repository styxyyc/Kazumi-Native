using System.Runtime.CompilerServices;
using System.Windows;
using System.Windows.Controls;
using Kazumi;
using Kazumi.Core;
using LibVLCSharp.Shared;
using static RouteSelectionSmoke;

internal static class SwitchRoutesSmoke
{
    // The first URL resolves instantly but cannot decode. The first *picture* comes from B,
    // a later alternative from C. The names and addresses never go over the network.
    private sealed class Fixtures(Library config, Entry entry, string root, string sample) : SourcePlayback(config, entry, root)
    {
        internal int Active, Finished, Opens;
        internal bool Hold;
        internal int Consulted;
        internal override async IAsyncEnumerable<List<ResolvedLine>> Matches(int episode, IEnumerable<RuleClient> clients,
            Action<RuleHit> collect, [EnumeratorCancellation] CancellationToken token)
        {
            Consulted++;
            foreach (var name in new[] { "无画面", "测试源 B", "测试源 C", "测试源 D" })
            {
                await Task.Delay(25, token);
                var client = new RuleClient(RuleBookSamples.Template.Replace(".invalid", ".com").Replace("本地练习", name));
                var list = new SourceLineup(new("线路 1", Enumerable.Range(1, 2)
                    .Select(n => new SourceEpisode($"第 {n} 集", $"https://media.example.com/{name}/{n}")).ToList()));
                var hit = new RuleHit(client, new("播放器测试", "test"));
                collect(hit);
                yield return [new(hit, list, list.Select(list.Find(episode)!, episode, false))];
            }
        }
        internal override async Task<ResolvedMedia?> Address(PlaySource source, CancellationToken ct)
        {
            Active++;
            try
            {
                if (source.Rule?.Name == "测试源 D" || Hold) await Task.Delay(Timeout.Infinite, ct);
                if (source.Rule?.Name == "测试源 C")
                {
                    Opens++;
                    await Task.Delay(480, ct);
                }
                return new(sample);
            }
            finally { Active--; Finished++; }
        }
        internal override async Task<SourcePerformance?> CheckPicture(StreamChoice choice, long point, long length, CancellationToken ct)
        {
            if (choice.Source.Rule?.Name == "无画面") return null;
            return await base.CheckPicture(choice, point, length, ct);
        }
    }

    internal static void CapturePanel(FrameworkElement panel, string name)
    {
        panel.UpdateLayout();
        var bounds = new Rect(panel.RenderSize);
        var visual = new System.Windows.Media.DrawingVisual();
        using (var graphics = visual.RenderOpen())
            graphics.DrawRectangle(new System.Windows.Media.VisualBrush(panel), null, bounds);
        var image = new System.Windows.Media.Imaging.RenderTargetBitmap((int)Math.Ceiling(bounds.Width * 1.5),
            (int)Math.Ceiling(bounds.Height * 1.5), 144, 144, System.Windows.Media.PixelFormats.Pbgra32);
        image.Render(visual);
        var encoder = new System.Windows.Media.Imaging.PngBitmapEncoder();
        encoder.Frames.Add(System.Windows.Media.Imaging.BitmapFrame.Create(image));
        using var file = System.IO.File.Create(System.IO.Path.Combine(".builds", "screens", name + ".png"));
        encoder.Save(file);
    }

    private sealed class OldBinding(Library config, Entry entry, string root, string sample)
        : SourcePlayback(config, entry, root)
    {
        internal int Searches;
        internal bool NoPicture;
        internal override Task<List<SourceLine>> FetchLines(RuleClient client, string key, CancellationToken ct) =>
            Task.FromResult<List<SourceLine>>([]);

        internal override async IAsyncEnumerable<List<ResolvedLine>> Matches(int episode, IEnumerable<RuleClient> clients,
            Action<RuleHit> collect, [EnumeratorCancellation] CancellationToken token)
        {
            foreach (var client in clients)
            {
                Searches++;
                await Task.Delay(10, token);
                var line = new SourceLineup(new("线路 1", [new("第 1 集", "https://video.example.com/new")]));
                var hit = new RuleHit(client, new("更新测试", "new"));
                collect(hit);
                yield return [new(hit, line, line.Select(line.Find(episode)!, episode, false))];
            }
        }

        internal override Task<ResolvedMedia?> Address(PlaySource source, CancellationToken ct) =>
            Task.FromResult<ResolvedMedia?>(new(sample));
        internal override Task<SourcePerformance?> CheckPicture(StreamChoice choice, long point, long length, CancellationToken ct) =>
            Task.FromResult<SourcePerformance?>(new(0.5, 0, 0) { MediaDuration = NoPicture ? 2500 : 1440000 });
    }

    private static async Task VerifyOldBinding(string root, string sample)
    {
        var item = new Entry(new Show(266, "更新测试"));
        var settings = new Library { Online = false, FastStart = true };
        string json = RuleBookSamples.Template.Replace(".invalid", ".com");
        var client = new RuleClient(json);
        settings.Rules.Items.Add(new() { Name = client.Name, Json = json, Enabled = true });
        var source = new PlaySource("https://video.example.com/old", client.Name,
            new(client.Name, client.Host, "old", "线路 1", 1, "第 1 集", false)) { AutoMatched = true };
        var ep = new Episode(1, "第 1 集", "") { Duration = 1440000 };
        ep.Add(source, true);
        var saved = new PlaySource(sample, "本地文件");
        ep.Add(saved, false);
        var routes = new OldBinding(settings, item, root, sample);
        using var limit = new CancellationTokenSource(7000);
        async Task<PlaySource?> First()
        {
            await foreach (var option in routes.Options(ep, _ => { }, null, limit.Token)) return option.Source;
            return null;
        }
        if ((await First())?.Rule?.Key != "new" || routes.Searches != 1 || ep.Primary != source || item.HasSources)
            throw new Exception("Failed to relocate the stale detail key without modifying the episode.");
        routes.NoPicture = true;
        if (await First() != saved || routes.Searches != 2 || routes.Trials.Single().Result != "视频过短")
            throw new Exception("Accepted a short clip or lost an explicitly saved fallback.");
        settings.Rules.Items.Single().Enabled = false;
        if (await First() != saved || routes.Searches != 2) throw new Exception("Contacted a disabled provider.");
        Console.WriteLine("Stale detail keys, rejected short clips, disabled rules and saved fallback passed.");
    }

    private static async Task VerifyMainList(MainWindow owner, string sample)
    {
        var local = new Entry(new Show(-229, "本地播放测试"));
        var episode = new Episode(1, "第 1 集", sample);
        episode.Add(new(sample + ".missing", "缺失文件"), false);
        local.Bind([episode], "本地");
        static IEnumerable<DependencyObject> Elements(DependencyObject view)
        {
            yield return view;
            for (int i = 0; i < System.Windows.Media.VisualTreeHelper.GetChildrenCount(view); i++)
                foreach (var node in Elements(System.Windows.Media.VisualTreeHelper.GetChild(view, i))) yield return node;
        }
        Button? ButtonNamed(string name) => Elements(owner.Sheet).OfType<Button>().FirstOrDefault(b =>
            b.IsVisible && System.Windows.Automation.AutomationProperties.GetName(b).StartsWith(name, StringComparison.Ordinal));
        void Click(string name) => (ButtonNamed(name) ?? throw new Exception("Missing " + name))
            .RaiseEvent(new RoutedEventArgs(Button.ClickEvent));
        owner.Sources(local, 1);
        await Until(() => Elements(owner.Sheet).OfType<TextBlock>().Any(t => t.Text == "1 个可用"), "main source list");
        if (ButtonNamed("播放 Dusk.mp4") == null || ButtonNamed("播放 Dusk.mp4.missing") != null ||
            episode.Sources.Count != 2 || ButtonNamed("选择视频") != null)
            throw new Exception("Main selection filters, tools or source mutation.");
        CapturePanel(owner.Sheet, "source-list");
        Click("重新检测");
        Click("更多来源");
        await Task.Delay(240);
        if (!owner.SheetTitle.Text.StartsWith("更多来源") || ButtonNamed("管理本集来源") == null || ButtonNamed("播放 Dusk.mp4") != null)
            throw new Exception("Late verification overwrote another sheet.");
        Click("关闭弹窗");
        var work = new Entry(new Show(379, "本集设置"));
        var cfg = new RuleClient(RuleBookSamples.Template.Replace(".invalid", ".test"));
        var ep = new Episode(1, "第 1 集", "");
        ep.Add(new PlaySource("https://video.example.test/1", cfg.Name,
            new(cfg.Name, cfg.Host, "key", "线路 1", 1, "第 1 集", true)) { AutoMatched = true }, true);
        work.Bind([ep], cfg.Name);
        owner.Sources(work, 1);
        Click("更多来源");
        Click("管理本集来源");
        Click("本集优先使用当前线路");
        if (ep.Primary?.CanProbe != false) throw new Exception("Could not pin selected route.");
        Click("本集恢复自动选源");
        if (ep.Primary?.CanProbe != true) throw new Exception("Could not re-enable automatic choice.");
        Click("关闭弹窗");
        Console.WriteLine("Main verified-only source sheet, missing files, per-episode preference and late results passed.");
    }

    internal static async Task Run(Window owner, string root, string sample)
    {
        await VerifyOldBinding(root, sample);
        await VerifyMainList((MainWindow)owner, sample);
        var entry = new Entry(new Show(225, "播放器测试"));
        var config = new Library { Online = false, AutoNext = false, SystemMediaControls = false };
        var ep = new Episode(1, "第 1 集", "");
        var sources = new Fixtures(config, entry, root, sample);
        var window = new PlayerWindow(entry, ep, config, () => { })
        {
            DataRoot = root, Owner = owner, Sources = sources,
            ShowInTaskbar = false, ShowActivated = false, Width = 900, Height = 510
        };
        static void Click(Button button) => button.RaiseEvent(new RoutedEventArgs(Button.ClickEvent));
        Button? Find(string title) => window.Options.Children.OfType<Button>().FirstOrDefault(b =>
            b.IsVisible && (b.ToolTip as string)?.StartsWith(title) == true);
        try
        {
            window.Show();
            await Until(() => entry.Current?.Primary?.Label == "测试源 B" && window.CurrentPlayer?.Time > 600, "first picture");
            if (entry.Items.Count != 2 || entry.Find(2)?.Primary is not { CanProbe: true })
                throw new Exception("Auto selection did not preserve the next episode");
            var playing = window.CurrentPlayer!;
            await Until(() => sources.Active == 0, "cancelled startup lookups");
            Click(window.SourceButton);
            await Until(() => Find("测试源 C") != null, "verified alternative");
            if (Find("无画面") != null || Find("测试源 D") != null || Find("测试源 B") == null ||
                !ReferenceEquals(playing, window.CurrentPlayer) || !playing.IsPlaying || entry.Current?.Sources.Count != 1)
                throw new Exception("Unverified option shown, playback interrupted or premature bind");
            Click(window.SourceButton);
            await Until(() => sources.Active == 0 && !window.MenuPanel.IsVisible, "cancel picker");
            Click(window.PlayButton);
            await Until(() => playing.State == VLCState.Paused, "pause for switch");
            long bookmark = playing.Time;
            Click(window.SourceButton);
            await Until(() => Find("测试源 C") != null, "paused picker");
            window.Width = 650;
            window.Height = 366;
            await Task.Delay(180);
            window.UpdateLayout();
            if (Find("测试源 C")!.ActualWidth < 220 || window.MenuPanel.ActualHeight < 126 ||
                window.MenuPanel.VerticalAlignment != VerticalAlignment.Top)
                throw new Exception("Small source list clipped");
            PlayerSmoke.Capture(window.Overlay, "source-switch-window");
            CapturePanel(window.MenuPanel, "source-switch");
            int opens = sources.Opens;
            Click(Find("测试源 C")!);
            await Until(() => entry.Current?.Primary?.Label == "测试源 C" &&
                window.CurrentPlayer?.State == VLCState.Paused && !window.MenuPanel.IsVisible, "switch from menu");
            if (sources.Opens != opens || sources.Active != 0 || entry.Current?.Primary?.AutoMatched != false ||
                entry.Find(2)?.Primary?.Label != "测试源 B" || Math.Abs(window.CurrentPlayer!.Time - bookmark) > 1200)
                throw new Exception("Reopened the page, changed another episode, or lost paused progress");
            sources.Hold = true;
            Click(window.SourceButton);
            await Until(() => sources.Active > 0, "open cancellation");
            Console.WriteLine($"First picture, filtered menu, cancel and immediate switch at {bookmark} ms passed.");
        }
        finally { window.Close(); }
        await Until(() => sources.Active == 0, "close cancelled all lookups");
    }
}
