using System.Windows;
using System.Windows.Controls;
using Kazumi;
using Kazumi.Core;
using LibVLCSharp.Shared;

internal static class ProbeSmoke
{
    private sealed class LocalRoutes(Library library, Entry entry, string root, string sample) : SourcePlayback(library, entry, root)
    {
        public int Resolved { get; private set; }
        public const string First = "https://video.example.invalid/1-a.mp4";
        public const string Second = "https://video.example.invalid/1-b.mp4";

        internal override Task<List<SourceLine>> FetchLines(RuleClient client, string key, CancellationToken ct)
        {
            ct.ThrowIfCancellationRequested();
            return Task.FromResult<List<SourceLine>>([new("A", [new("第 1 集", First)]), new("B", [new("第 1 集", Second)])]);
        }

        internal override Task<ResolvedMedia?> Address(PlaySource source, CancellationToken ct)
        {
            ct.ThrowIfCancellationRequested();
            if (source.Address is not (First or Second)) throw new Exception("Unexpected fixture address");
            Resolved++;
            return Task.FromResult<ResolvedMedia?>(new(sample));
        }
    }

    internal static async Task Run(Window owner, string root, string sample)
    {
        var fixtureRule = RuleBookSamples.Template.Replace("video.example.invalid", "video.example.com");
        var client = new RuleClient(fixtureRule);
        var library = new Library { AutoMatch = true, ProbeSources = true, Online = false, SystemMediaControls = false };
        library.Rules.Items.Add(new() { Name = client.Name, Json = fixtureRule, Enabled = true });
        var item = new Entry(new Show(12, "测试：自动匹配"));
        var episode = new Episode(1, "1", "") { Position = 14200, Duration = 40000 };
        var original = new PlaySource(LocalRoutes.First, client.Name, new(client.Name, client.Host, "id", "A", 1, "第 1 集", false))
            { AutoMatched = true };
        episode.Add(original, true);
        item.Bind([episode], "样例");
        var routes = new LocalRoutes(library, item, root, sample);
        using var timeout = new CancellationTokenSource(TimeSpan.FromSeconds(24));
        async Task<StreamChoice?> FirstChoice(PlaySource? preferred = null, bool visible = true)
        {
            await foreach (var result in routes.Options(episode, _ => {}, preferred, timeout.Token,
                point: episode.Resume, previousDuration: episode.Duration, visible: () => visible))
                return result;
            return null;
        }
        var available = new List<StreamChoice>();
        await foreach (var option in routes.Options(episode, _ => { }, null, timeout.Token,
            point: episode.Resume, previousDuration: episode.Duration)) available.Add(option);
        if (available.Count != 2 || routes.Trials.Count != 2 ||
            routes.Trials.Any(t => t.Sample is not { MeasuredPosition: >= 13850 and <= 15800 }))
            throw new Exception("No confirmed resume samples " + string.Join(", ", routes.Trials.Select(t =>
                $"{t.Result} {t.Sample?.MeasuredPosition}")));
        if (episode.Primary != original || episode.Sources.Count != 1 || episode.Position != 14200)
            throw new Exception("Probe mutated a stored episode");
        Console.WriteLine("Resume probes at 14200 ms decoded at " + string.Join(" and ", routes.Trials.Select(t => t.Sample!.MeasuredPosition)) + " ms.");
        if (await Task.Run(() => StreamProbe.Measure(new(sample), timeout.Token, 14200, 92000)) != null)
            throw new Exception("Wrong duration accepted");
        if (await Task.Run(() => StreamProbe.Measure(new(sample), timeout.Token, 65000, 40000)) != null)
            throw new Exception("Out of range accepted");
        int before = routes.Resolved;
        library.FastStart = false;
        if (await FirstChoice() == null || routes.Resolved != before + 1 || routes.Trials.Count != 0)
            throw new Exception("Disabling automatic startup probes still spent extra traffic");
        library.FastStart = true;
        var pinned = original with { AutoMatched = false };
        var store = new LibraryStore(System.IO.Path.Combine(root, "selection"));
        library.Store(item);
        store.Save(library);
        if (store.Load().Entries.Single().Current?.Primary?.CanProbe != true) throw new Exception("Auto choice lost");
        var count = routes.Resolved;
        if (await FirstChoice(pinned) == null || routes.Trials.Count != 0 || routes.Resolved != count+1)
            throw new Exception("Selected a manual route but resolved another");
        count = routes.Resolved;
        if (await FirstChoice(visible:false) == null || routes.Trials.Count != 0 || routes.Resolved != count+1)
            throw new Exception("Background probes should not start");
        episode.Add(pinned, true);
        episode.Add(original, false);
        store.Save(library);
        if (episode.Primary?.CanProbe != false || store.Load().Entries.Single().Current?.Primary?.CanProbe != false)
            throw new Exception("Rebinding reset a manual choice");
        await foreach (var _ in routes.Options(episode, _ => {}, null, timeout.Token, [pinned]))
            throw new Exception("Manual recovery not blocked");
        if (routes.AllowProbe(original with { Rule = null }) ||
            routes.AllowProbe(original with { Rule = original.Rule! with { Manual = true } }) ||
            routes.AllowProbe(original with { Address = sample }) || routes.AllowProbe(pinned))
            throw new Exception("Unexpected auto-probe eligibility");
        library.AutoMatch = false;
        if (routes.AllowProbe(original)) throw new Exception("Automatic search disabled");
        Console.WriteLine("Duration, visibility, explicit source, local, disabled and route identity guards passed.");
        await Background(owner, root, sample);
    }

    private static async Task Background(Window owner, string root, string sample)
    {
        var library = new Library { Online = false, SystemMediaControls = false, Volume = 29 };
        var entry = new Entry(new Show(-123, "静音测试"));
        entry.Bind([new(1, "1", sample)], "测试");
        var w = new PlayerWindow(entry, entry.Current!, library, () => {})
            { Owner = owner, ShowInTaskbar = false, ShowActivated = false, DataRoot = root };
        static async Task Until(Func<bool> check, string description)
        {
            for (int i = 0; i < 90; ++i)
            {
                if (check()) return;
                await Task.Delay(60);
            }
            throw new Exception("Background policy " + description);
        }
        try
        {
            w.Show();
            await Until(() => w.PlayButton.IsEnabled && w.CurrentPlayer is { IsPlaying: true, Time: > 1000 }, "start");
            var playing = w.CurrentPlayer!;
            long point = playing.Time;
            w.WindowState = WindowState.Minimized;
            await Until(() => playing.IsPlaying && playing.Time > point + 450, "default continue");
            library.BackgroundAudio = false;
            w.RefreshBackgroundPlayback();
            await Until(() => playing.State == VLCState.Paused, "pause while minimized");
            long paused = playing.Time;
            w.WindowState = WindowState.Normal;
            await Task.Delay(550);
            if (playing.State != VLCState.Paused || playing.Time > paused + 300 || entry.Current!.Position < 500)
                throw new Exception("Unwanted auto-resume or missing progress");
            w.PlayButton.RaiseEvent(new RoutedEventArgs(Button.ClickEvent));
            await Until(() => playing.IsPlaying && playing.Time > paused + 300, "user resume");
            w.WindowState = WindowState.Minimized;
            await Until(() => playing.State == VLCState.Paused, "next minimize");
            Console.WriteLine("Background audio default, pause on minimize, explicit resume and saved progress passed.");
        }
        finally { w.Close(); }
    }
}
