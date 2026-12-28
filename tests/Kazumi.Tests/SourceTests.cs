using System.Net;
using System.Text;
using System.Text.Json;
using Kazumi.Core;

internal static class SourceTests
{
    private static void Assert(bool ok, string detail)
    {
        if (!ok) throw new Exception("Source tests: " + detail);
    }

    public static async Task Run()
    {
        var line = new SourceLine("清晰", [
            new("第04话", "https://a.example.com/4"), new("预告", "skip"), new("第01话", "1"),
            new("02", "2a"), new("第2集", "2b"), new("第3集", "3", true), new("第5.5集", "skip")]);
        var info = new SourceLineup(line);
        var map = info.Select(info.Find(1)!, 13, false);
        Assert(map.Select(x => x.Number).SequenceEqual([13,16]), "offset, reverse, gap, special and duplicate");
        Assert(info.Find(2) == null && info.Find(3) == null, "ambiguous numbering");
        Assert(info.Select(info.Items[3],2,false).Count == 1, "explicit duplicate only");
        var unlabeled = new SourceLineup(new("顺序", [new("开端","a"), new("结尾","b")]));
        Assert(unlabeled.OrderOnly && unlabeled.Find(1) == null &&
            unlabeled.Select(unlabeled.Items[1], 9, false)[0].Number == 8, "manual order");
        var rule = new RuleBinding("示例", "example.com", "id", "清晰", 4, "第04话", false, -12);
        var source = new PlaySource("old","示例",rule);
        Assert(SourceLineup.Restore(source, [new("其它", []),line],16)?.Address.EndsWith("/4") == true, "reorder");
        Assert(SourceLineup.Restore(source, [line,line],16) == null, "ambiguous lines");
        var show = new Show(1,"新番 Ａ","Original");
        Assert(SourceLineup.UniqueMatch(show,[new("新番a","1"), new("新番a 2","2")])?.Key == "1", "width and season");
        Assert(SourceLineup.UniqueMatch(show,[new("新番a","1"), new("ORIGINAL","2")]) == null, "unique hit");
        Assert(SourceLineup.UniqueMatch(new(-2,"私人"),[new("私人","1")]) == null,"private");

        var folder = Directory.CreateTempSubdirectory("KazumiMigration");
        try
        {
            var file = Path.Combine(folder.FullName,"library.json");
            var legacy = new
            {
                Entries = new[] { new { Show = show, LastNumber=2, Watched=DateTimeOffset.UtcNow, Following=true,
                    Items = new[] { new { Number=2, Name="原集", Source="local.mp4", Position=3000, Duration=15000, Subtitle="a.srt" } } } },
                Rule = RuleBookSamples.Template
            };
            File.WriteAllText(file, JsonSerializer.Serialize(legacy));
            var store = new LibraryStore(folder.FullName);
            var library = store.Load();
            Assert(library.Rules.Items.Count == 1 && !library.Rules.Items[0].Enabled, "legacy privacy");
            var entry = library.History.Single();
            var item = entry.Find(2)!;
            Assert(item.Source == "local.mp4" && item.Updated != null, "legacy file");
            entry.Bind([new(1,"一","one.mp4"),new(2,"二","https://example.com/2")],"网址");
            Assert(entry.Items.Count == 2 && item.Sources.Count == 2 && item.Position == 3000 && item.Online, "non-destructive merge");
            Assert(item.Subtitle == "a.srt", "subtitle");
            item.Add(item.Sources[1],true);
            Assert(item.Source == "local.mp4" && item.Sources.Count == 2, "preference");
            entry.Unbind(item,item.Primary);
            Assert(item.Source == "https://example.com/2", "detach only local");
            entry.Unbind();
            store.Save(library);
            var loaded = store.Load().History.Single().Current!;
            Assert(!loaded.HasSource && loaded.Position == 3000 && loaded.Number == 2, "detach keeps progress");
            File.WriteAllText(file,"{");
            Assert(store.Load().History.Single().Current!.Source == "local.mp4", "legacy recovery");
            Assert(store.Load().Entries.Count == 1, "recover before next save");
            File.WriteAllText(file,"""{"Schema":1000,"Entries":[]}""");
            try { store.Load(); throw new Exception("future schema accepted"); }
            catch (InvalidDataException) { Assert(File.ReadAllText(file).Contains("1000"), "never overwrite future library"); }
        }
        finally
        {
            foreach (var file in folder.GetFiles()) file.Delete();
            folder.Delete();
        }
        var slow = new SourcePerformance(.5, 1_000_000, 2_000_000);
        var fast = new SourcePerformance(.7, 12_000_000, 2_000_000);
        Assert(slow.Shortfall(1) && !fast.Shortfall(2) && slow.Cost(1) > fast.Cost(1), "shortfall");
        Assert(SourcePerformance.Compatible(3000,41000,40000) && !SourcePerformance.Compatible(3000,48000,40000), "different cut");
        Assert(!SourcePerformance.Compatible(39999,40000,40000), "past end");
        var watch = new StallWatch();
        Assert(!watch.Observe(true,0) && watch.Observe(true,4000), "continuous stall");
        watch.Observe(false,4200);
        Assert(!watch.Observe(true,5000) && watch.Observe(true,6800), "accumulated stalls");
        var raw = RuleBookSamples.Template.Replace("video.example.invalid","video.example.com");
        var handler = new Fixture();
        using var http = new HttpClient(handler);
        var client = new RuleClient(raw,http);
        using var cancel = new CancellationTokenSource();
        cancel.Cancel();
        try
        {
            await foreach (var _ in SourceDiscovery.MatchAsync(show, 1, [client], ct:cancel.Token)) { }
            throw new Exception("cancellation was ignored");
        }
        catch (OperationCanceledException) { }
        await foreach (var _ in SourceDiscovery.MatchAsync(new(-2,"个人"), 1, [client])) { }
        Assert(handler.Calls == 0, "private or cancelled lookup reached network");
        var options = new List<ResolvedLine>();
        await foreach (var matches in SourceDiscovery.MatchAsync(new(9,"暮色湖畔"),2,[client,client]))
            options.AddRange(matches);
        Assert(options.Count == 2 && handler.Calls == 2 && options.All(o => o.Episodes().Count == 2), "auto match and dedupe");
        options.Clear();
        await foreach (var matches in SourceDiscovery.MatchAsync(new(9, "Other", "暮色湖畔"), 2, [client]))
            options.AddRange(matches);
        Assert(options.Count == 2 && handler.Calls == 5, "empty translation should retry the exact original title once");
        var named = new Library { LastGoodRule = "B" };
        foreach (string name in new[] { "A", "B", "C" })
            named.Rules.Items.Add(new InstalledRule { Name = name, Enabled = name != "C", Json = raw.Replace("本地练习",name) });
        Assert(SourceDiscovery.Enabled(named,true).Select(c => c.Name).SequenceEqual(["B","A"]), "enabled priority");
        Console.WriteLine("Lineup, automatic match guards, legacy migration, source switching and stall rules passed.");
    }

    private sealed class Fixture : HttpMessageHandler
    {
        public int Calls;
        protected override Task<HttpResponseMessage> SendAsync(HttpRequestMessage req, CancellationToken ct)
        {
            ct.ThrowIfCancellationRequested();
            Calls++;
            string response = req.RequestUri!.AbsolutePath != "/search" ? RuleBookSamples.Episodes :
                req.RequestUri.Query == "?q=Other" ? "<body>无结果</body>" : RuleBookSamples.Search;
            return Task.FromResult(new HttpResponseMessage(HttpStatusCode.OK)
                { Content = new StringContent(response, Encoding.UTF8) });
        }
    }
}
