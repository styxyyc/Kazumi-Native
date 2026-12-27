using Kazumi.Core;
using System.Text;
using System.Text.Json;

namespace Kazumi.Tests;

internal static class ExchangeTests
{
    // The field names and times in this fixture follow KazumiCore MediaLibrary.encoder(), including
    // an Apple private Int64 key, optional shelf, a catalog match, and fractional Unix milliseconds.
    private const string Fixture = """
    {"entries":{
        "-8412345678901":{
            "favorite":true,"links":{"2":"https://private.invalid/video"},"files":{"1":{"name":"device-only"}},
            "groups":["家庭"," 家庭 "],"binding":{"source":"local-source"},"sourceChoices":{"2":"link"},
            "match":{"originalTitle":"原名","startingEpisode":3,"subjectID":101},
            "intro":2,"outro":3,"progress":{
                "2":{"completed":false,"duration":500.5,"elapsed":65.123,"episode":2,"updated":1710000000123.25}},
            "show":{"date":"2025","episodeCount":4,"format":"TV","id":-8412345678901,
                "image":"https://lain.bgm.tv/pic/cover/l/10/101.jpg","thumbnail":"file:///local-path",
                "original":"The Stars","summary":"","tags":["动画"],"title":"星辰","weekday":2},
            "updated":1710000000123.25},
        "101":{"favorite":false,"files":{},"groups":["周末"],"intro":0,"links":{},"outro":0,"progress":{},
            "shelf":3,"show":{"date":"","format":"","id":101,"original":"","summary":"","tags":[],"title":"星辰"},
            "updated":1700000000000}
        },"groups":["周末","周末"],"searches":["private-search"],"version":1}
    """;

    public static async Task Run()
    {
        static void Check(bool ok, string detail)
        {
            if (!ok) throw new Exception("Backup: " + detail);
        }
        static void Reject(Action action)
        {
            try { action(); }
            catch (InvalidDataException) { return; }
            throw new Exception("Invalid backup accepted.");
        }
        static byte[] Bytes(string text) => Encoding.UTF8.GetBytes(text);
        var backup = LibraryExchange.Import(Bytes(Fixture));
        var entry = backup.Entries.Single(e => e.Private);
        Check(entry.Personal?.Title == "原名" && entry.LibraryId < 0 && entry.ExchangeId == -8412345678901 &&
            entry.Show.Id == 101 && entry.CatalogStart == 3 && entry.Show.Image.StartsWith("https://lain.bgm.tv/") &&
            entry.Show.Banner == "" && !entry.HasSources && entry.Current?.Position == 65123 && entry.Current.Duration == 500500,
            "Apple private identity, artwork and seconds");
        Check(backup.Groups.SequenceEqual(["周末", "家庭"]) && backup.Entries.Single(x => !x.Private).Status == WatchStatus.Watching,
            "groups and shelf");
        var exported = LibraryExchange.Export(backup);
        var text = Encoding.UTF8.GetString(exported);
        Check(!new[] { "local-source", "device-only", "private.invalid", "private-search", "local-path", "sourceChoices" }
            .Any(text.Contains), "incoming private values removed");
        using var json = JsonDocument.Parse(exported);
        var root = json.RootElement;
        var personal = root.GetProperty("entries").GetProperty("-8412345678901");
        Check(root.GetProperty("version").GetInt32() == 1 && root.GetProperty("searches").GetArrayLength() == 0 &&
            !personal.TryGetProperty("shelf", out _) && personal.GetProperty("files").GetRawText() == "{}" &&
            personal.GetProperty("links").GetRawText() == "{}" &&
            personal.GetProperty("match").GetProperty("subjectID").GetInt32() == 101 &&
            personal.GetProperty("progress").GetProperty("2").GetProperty("updated").GetDecimal() == 1710000000123.25m &&
            personal.GetProperty("show").GetProperty("format").GetString() == "TV", "Swift-shaped output");
        Check(LibraryExchange.Export(LibraryExchange.Import(exported)).SequenceEqual(exported), "stable round trip");
        var shared = LibraryExchange.Import(LibraryExchange.Export(backup, true), true);
        Check(shared.Entries.Count == 1 && shared.Groups.SequenceEqual(["周末"]), "no private matches or their groups in DAV");
        Reject(() => LibraryExchange.Import(Bytes(Fixture), true));
        foreach (var (from, to) in new[]
        {
            ("\"version\":1","\"version\":2"), ("\"version\":1","\"version\":1,\"version\":1"),
            ("\"101\":{","\"0101\":{"), ("\"id\":101","\"id\":102"),
            ("\"shelf\":3","\"shelf\":0"), ("\"shelf\":3","\"shelf\":6"),
            ("\"intro\":2","\"intro\":3601"), ("\"intro\":2,",""), ("\"favorite\":true,",""),
            ("\"episode\":2","\"episode\":1"), ("\"episodeCount\":4","\"episodeCount\":100001"),
            ("\"startingEpisode\":3","\"startingEpisode\":0"), ("\"subjectID\":101","\"subjectID\":-101"),
            ("65.123","-1"), ("500.5","1000000000"), ("1710000000123.25","3553000000000"),
            ("\"completed\":false","\"completed\":null"), ("\"groups\":[\"家庭\"","\"groups\":[\"\""),
            ("\"show\":{\"date\":\"2025\"","\"show\":{\"date\":null")
        })
        {
            Check(Fixture.Contains(from), "fixture replacement " + from);
            Reject(() => LibraryExchange.Import(Bytes(Fixture.Replace(from, to))));
        }
        Reject(() => LibraryExchange.Import([]));
        Reject(() => LibraryExchange.Import(new byte[LibraryExchange.MaxBytes+1]));
        var max = new Entry(new Show(1, "上限"));
        Check(max.MarkWatched(100000, true) && !max.MarkWatched(100001, true) &&
            LibraryExchange.Import(LibraryExchange.Export(new() { Entries = [max] })).Entries.Single().Current?.Number == 100000,
            "inclusive upper episode bound");

        // Same conflict pattern as the Apple manual-resolution suite. Device-only references must survive.
        var local = new Library();
        var a = local.Resolve(new Show(101, "星辰", Image: @"D:\cache\poster.png"));
        a.Favorite = true;
        a.Status = WatchStatus.Watching;
        a.Groups = ["周末"];
        a.Bind([new Episode(1, "一", @"D:\videos\clip.mp4"), new Episode(2, "二", "https://private.invalid/watch?token=secret", "my.srt")], "device");
        var first = a.Items[0]; var second = a.Items[1];
        first.Position = 12000; first.Updated = DateTimeOffset.FromUnixTimeSeconds(100);
        second.Position = 5000; second.Updated = DateTimeOffset.FromUnixTimeSeconds(35);
        local.Store(a);
        var hidden = local.Create("私有记录"); hidden.Favorite = true; local.Store(hidden);
        var onlySource = local.Create("仅播放地址"); onlySource.Bind([new(1, "", "local.mov")], "private"); local.Store(onlySource);
        var remote = new Library();
        var b = remote.Resolve(a.Show);
        b.Status = WatchStatus.Finished; b.IntroSeconds = 90; b.Groups = ["放松"];
        b.Items = [new() { Number = 1, Position = 76000, Updated = DateTimeOffset.FromUnixTimeSeconds(50) },
            new() { Number = 2, Position = 88000, Updated = DateTimeOffset.FromUnixTimeSeconds(123) }];
        remote.Store(b);
        remote.Store(new Entry(new(102, "日落")) { Favorite = true });
        var before = LibraryExchange.Export(local, true);
        Check(!new[] { "poster.png", "clip.mp4", "watch?", "secret", "my.srt", "local.mov" }.Any(Encoding.UTF8.GetString(before).Contains),
            "local paths and links excluded");
        Check(LibraryExchange.Import(LibraryExchange.Export(local)).Entries.Count == 2, "no source-only items");
        var compare = new LibraryComparison(before, LibraryExchange.Export(remote, true), true);
        Check(compare.LocalOnly == 0 && compare.IncomingOnly == 1 && compare.Conflicts.Count == 1 &&
            compare.LocalProgress == 1 && compare.IncomingProgress == 1, "diff");
        var keep = LibraryExchange.Import(compare.Resolve(new HashSet<long>()).Export()).Entries.Single(e => e.Show.Id == 101);
        Check(keep.Status == WatchStatus.Watching && keep.Favorite && keep.IntroSeconds == 0, "local conflict default");
        var resolution = compare.Resolve(new HashSet<long> { 101 });
        Check(before.SequenceEqual(LibraryExchange.Export(local, true)), "preview does not commit");
        string original = JsonSerializer.Serialize(local);
        try { resolution.Commit(local, _ => throw new IOException("test")); throw new Exception("Expected save failure"); }
        catch (IOException) { }
        Check(original == JsonSerializer.Serialize(local), "full rollback on save failure");
        a.Favorite = false;
        Reject(() => resolution.Commit(local, _ => throw new Exception("stale confirmation wrote data")));
        a.Favorite = true;
        second.Subtitle = "new-local.srt";
        resolution.Commit(local, _ => { });
        Check(a.Status == WatchStatus.Finished && a.IntroSeconds == 90 && !a.Favorite &&
            a.Items[0] == first && a.Items[1] == second && a.Current == second &&
            first.Position == 12000 && second.Position == 88000 && second.Subtitle == "new-local.srt" &&
            second.Source.Contains("token=secret") && a.Groups.SequenceEqual(["周末", "放松"]) &&
            local.Entries.Contains(hidden) && local.Entries.Contains(onlySource), "identity and progress by timestamp");

        var dir = Path.Combine(Path.GetTempPath(), "Kazumi-Exchange-" + Guid.NewGuid().ToString("N"));
        Directory.CreateDirectory(dir);
        try
        {
            var state = new LibraryStore(dir);
            var empty = new Library();
            empty.Downloads.Add(new OfflineJob { LibraryId = -1, Number = 1, SourceHash = new string('a', 64), State = OfflineState.Ready });
            var existing = empty.Create("留在本机");
            Check(existing.LibraryId < -1, "reserved download owner"); existing.Favorite = true;
            empty.Store(existing);
            var import = new LibraryComparison(LibraryExchange.Export(empty), exported, false);
            import.Resolve(new HashSet<long>()).Commit(empty, state.Save);
            var loaded = state.Load();
            var mapped = loaded.Entries.Single(x => x.PortableId == entry.PortableId);
            Check(mapped.LibraryId < -1 && mapped.LibraryId != existing.LibraryId && mapped.Personal?.Title == "原名" && mapped.ExchangeId == entry.ExchangeId,
                "persisted portable identity and no local collision");
            Check(new LibraryComparison(LibraryExchange.Export(loaded), exported, false).IncomingOnly == 0, "no duplicates");
            var path = Path.Combine(dir, "snapshot.json");
            await File.WriteAllBytesAsync(path, exported);
            Check((await LibraryExchange.ReadFileAsync(path, default)).SequenceEqual(exported), "file read");
            using (var output = File.Create(path)) output.SetLength(LibraryExchange.MaxBytes+1);
            try { await LibraryExchange.ReadFileAsync(path, default); throw new Exception("oversized file"); }
            catch (InvalidDataException) { }
        }
        finally
        {
            foreach (string file in Directory.GetFiles(dir)) File.Delete(file);
            Directory.Delete(dir);
        }
        Console.WriteLine("Backups: Apple v1 shape, isolation, private IDs, diff, stale preview and rollback passed.");
    }
}
