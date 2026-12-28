using System.Diagnostics;
using System.Net.Http;
using Kazumi;
using Kazumi.Core;
using LibVLCSharp.Shared;

// Explicit opt-in only. Use the actual repository, source selection, web resolver,
// decoded-frame probe and media player. Never persist rules, media or temporary URLs.
internal static class LiveRuleSmoke
{
    internal static async Task<int> Run(string root, string[] args)
    {
        var config = new Library { Online = true, DirectPublicHttp = true, AutoMatch = true, FastStart = true };
        bool proxy = args.Contains("--proxy");
        config.DirectPublicHttp = !proxy;
        config.FollowLocalPlaybackProxy = proxy;
        config.ApplyNetwork();
        if ((PlaybackNetwork.Endpoint != null) != proxy) throw new InvalidOperationException("Requested connection unavailable");
        Console.WriteLine($"PID {Environment.ProcessId} local HTTP proxy: {proxy}");
        using var run = new CancellationTokenSource(TimeSpan.FromMinutes(7));
        var repo = new RuleBookRepository(RuleBookRepository.Default);
        var index = await repo.BrowseAsync(root, run.Token);
        if (index.SavedUtc != null) throw new InvalidOperationException("Expected live repository");
        Console.WriteLine($"Live index: {index.Host}, {index.Items.Count} entries");
        var show = await new Catalog(root).DetailAsync(328313, run.Token);
        var directory = args.Contains("--no-directory") ? [] : await new Catalog(root).EpisodesAsync(show.Id,run.Token);
        Console.WriteLine($"Directory: {directory.Count}, E1 length {directory.FirstOrDefault(e=>e.Number==1)?.Seconds}s");
        var tile = await new ArtworkCache(root).GetAsync(show.Image,340);
        Console.WriteLine($"Subject {show.Id}, decoded cover {tile?.PixelWidth}x{tile?.PixelHeight}");
        var episodes = args.Contains("--first") ? new[]{1} : args.Contains("--second") ? new[]{2} : new[]{1,2};
        var names = args.Where(n => !n.StartsWith("--")).Distinct(StringComparer.OrdinalIgnoreCase).ToArray();
        if (names.Length == 0) names = ["mifun","DM84"];
        int passed = 0;
        var groups = args.Contains("--together") ? new[] { names } : names.Select(n => new[] { n }).ToArray();
        foreach (var group in groups)
        {
            var library = new Library { Online = true, DirectPublicHttp = true, AutoMatch = true, FastStart = true };
            library.DirectPublicHttp = !proxy;
            library.FollowLocalPlaybackProxy = proxy;
            library.ApplyNetwork();
            foreach (var name in group)
            {
                run.Token.ThrowIfCancellationRequested();
                var row = index.Items.FirstOrDefault(r => r.Name.Equals(name,StringComparison.OrdinalIgnoreCase));
                if (row == null)
                {
                    var bundled = StarterRule.All.FirstOrDefault(r => r.Draft.Name == name);
                    if (bundled != null) bundled.AddTo(library.Rules);
                    else Console.WriteLine($"{name}: missing");
                    continue;
                }
                try
                {
                    var draft = await repo.DownloadAsync(row,run.Token);
                    var installed = library.Rules.Install(draft,repo.Root.AbsoluteUri);
                    library.Rules.SetEnabled(installed,true);
                    Console.WriteLine($"Live rule {row.Name} v{row.Version}");
                }
                catch (Exception e) when (SourceDiscovery.Recoverable(e) || e is InvalidOperationException)
                { Console.WriteLine($"{name}: rule {e.GetType().Name}"); }
            }
            if (!SourceDiscovery.Enabled(library).Any()) continue;
            foreach (var number in episodes)
            {
                var label = $"{string.Join("+", group)} E{number}";
                Console.WriteLine(label);
                var entry = new Entry(show);
                var sources = new SourcePlayback(library,entry,root) { Directory = directory };
                var target = new Episode(number,$"第 {number} 集","");
                if (args.Contains("--window"))
                {
                    library.Volume = 0;
                    library.SystemMediaControls = false;
                    var window = new PlayerWindow(entry,target,library,()=>{})
                        { Sources=sources,DataRoot=root,ShowActivated=false,ShowInTaskbar=false };
                    var elapsed = Stopwatch.StartNew();
                    long firstPicture = -1;
                    long report = 0;
                    try
                    {
                        window.Show();
                        while (elapsed.Elapsed.TotalSeconds < 80 && window.IsVisible)
                        {
                            await Task.Delay(200,run.Token);
                            if (window.Retry.IsVisible) { Console.WriteLine($"E{number} failed {window.Message.Text}"); break; }
                            if (window.CurrentPlayer is not { } player) continue;
                            using var media = player.Media;
                            if (media != null && elapsed.ElapsedMilliseconds >= report)
                            {
                                report = elapsed.ElapsedMilliseconds + 4000;
                                Console.WriteLine($"state={player.State} time={player.Time}/{player.Length} displayed={media.Statistics.DisplayedPictures} audio={media.Statistics.DecodedAudio}");
                            }
                            if (media == null || media.Statistics.DisplayedPictures < 2) continue;
                            if (firstPicture < 0)
                            {
                                firstPicture = elapsed.ElapsedMilliseconds;
                                Console.WriteLine($"E{number} first displayed {firstPicture}ms {entry.Current?.Primary?.Rule?.Name}");
                            }
                            if (player.Time < (args.Contains("--sustain") ? 30000 : 4000) || player.Length < 120000 ||
                                media.Statistics.DecodedAudio < 2 || player.VoutCount == 0) continue;
                            Console.WriteLine($"E{number} playing {player.Time}ms displayed={media.Statistics.DisplayedPictures} audio={media.Statistics.DecodedAudio}");
                            passed++;
                            break;
                        }
                    }
                    finally
                    {
                        window.Close();
                        foreach(var trial in sources.Trials) Console.WriteLine($"{trial.Name}: {trial.Result}");
                    }
                    continue;
                }
                var watch = Stopwatch.StartNew();
                var pending = new CandidateRun(sources,target,_ => {});
                using var cancel = run.Token.Register(pending.Cancel, useSynchronizationContext: true);
                try
                {
                    var first = await pending.NextAsync();
                    if (first == null) { Console.WriteLine($"{label}: {sources.FailureHint ?? "no source"}"); continue; }
                    long elapsed = watch.ElapsedMilliseconds;
                    var verified = sources.Trials.LastOrDefault(t => t.Name == first.Source.Description && t.Result == "已出画")?.Sample;
                    Console.WriteLine($"{label}: selected {first.Source.Rule?.Name} {first.Source.Rule?.Line} {verified?.VideoWidth}x{verified?.VideoHeight}");
                    var left = Math.Min(CandidateRun.FirstFrameMs, pending.Remaining);
                    pending.Cancel();
                    Console.WriteLine($"{label}: first verified in {elapsed}ms");
                    var result = await Task.Run(() => Decode(first, args.Contains("--sustain") ? 30000 : 2000, left, run.Token));
                    Console.WriteLine($"{label}: {result.Description}");
                    if (result.Ok) passed++;
                }
                catch (Exception e) when (SourceDiscovery.Recoverable(e) || e is InvalidOperationException or VLCException)
                { Console.WriteLine($"{label}: {e.GetType().Name} after {watch.ElapsedMilliseconds}ms"); }
                finally
                {
                    pending.Cancel();
                    foreach (var trial in sources.Trials)
                        Console.WriteLine($"{label}: trial {trial.Result} {trial.Sample?.MediaDuration.ToString() ?? "-"}");
                }
            }
        }
        Console.WriteLine($"Real media with decoded audio and moving video: {passed}/{groups.Length * episodes.Length}");
        return passed == groups.Length * episodes.Length && tile != null ? 0 : 2;
    }

    private static async Task<(bool Ok,string Description)> Decode(StreamChoice choice, int needed, long handoff, CancellationToken ct)
    {
        using var engine = new LibVLC(["--quiet","--vout=dummy","--aout=dummy","--no-video-title-show",
            "--no-sub-autodetect-file","--avcodec-hw=none","--network-caching=500",.. PlaybackNetwork.VlcOptions(true)]);
        using var media = choice.Media.Open(engine);
        choice.Headers.Apply(media,0,false);
        using var player = new MediaPlayer(engine);
        var clock = Stopwatch.StartNew();
        long firstFrame = -1, lastProgress = 0, previous = 0, longestStall = 0;
        if (!player.Play(media)) return (false,"open rejected");
        while (clock.ElapsedMilliseconds < needed + 12000)
        {
            await Task.Delay(100,ct);
            var stats = media.Statistics;
            if (stats.DecodedVideo > 0 && firstFrame < 0) firstFrame = clock.ElapsedMilliseconds;
            if (firstFrame >= 0)
            {
                long now = clock.ElapsedMilliseconds;
                if (lastProgress == 0) lastProgress = now;
                if (player.Time > previous)
                {
                    previous = player.Time;
                    lastProgress = now;
                }
                longestStall = Math.Max(longestStall, now - lastProgress);
            }
            if (player.State is VLCState.Error or VLCState.Ended or VLCState.Stopped) break;
            if (stats.DecodedVideo > 1 && stats.DecodedAudio > 1 && player.Time >= needed) break;
        }
        var final = media.Statistics;
        long position = player.Time;
        // This fixed public test subject has full-length episodes, not shorts.
        bool ok = longestStall < 3000 && firstFrame >= 0 && firstFrame <= handoff && player.Length >= 120000 && position >= needed && final.DecodedVideo > 1 && final.DecodedAudio > 1 &&
            player.State == VLCState.Playing;
        return (ok,$"state={player.State} time={position}ms first={firstFrame}/{handoff}ms stall={longestStall}ms length={player.Length} video={final.DecodedVideo} audio={final.DecodedAudio} pass={ok}");
    }
}
