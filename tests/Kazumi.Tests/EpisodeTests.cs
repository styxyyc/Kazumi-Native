using System.Text.Json;
using Kazumi.Core;

internal static class EpisodeTests
{
    public static async Task Run()
    {
        static void Check(bool condition, string reason)
        {
            if (!condition) throw new InvalidOperationException("Episode directory: " + reason);
        }
        static Catalog.EpisodePage Page(string data, bool legacy = false)
        {
            using var document = JsonDocument.Parse(data);
            return Catalog.ParsePage(document.RootElement, 42, legacy);
        }

        var first = Page("""
            {"total":7,"data":[
              {"id":3,"type":0,"sort":14,"name":"原名","airdate":"2026-10-11","duration_seconds":1366},
              {"id":2,"type":0,"sort":13.0,"name":"Original","name_cn":"第一集","duration":"00:23:41","desc":"  简介  "},
              {"id":4,"type":1,"sort":1},{"id":5,"type":0,"subject_id":25},{"type":0}]}
            """);
        var last = Page("""
            {"total":7,"data":[{"id":2,"type":0,"sort":13},{"id":6,"type":0,"sort":"15.5","duration":"invalid"}]}
            """);
        var starts = new List<int>();
        var rows = await Catalog.ReadEpisodesAsync((offset, _) =>
        {
            starts.Add(offset);
            return Task.FromResult(offset == 0 ? first : last);
        }, default);
        Check(starts.SequenceEqual([0, 5]), "offset counts all raw rows");
        Check(rows is [
            { Number: 1, Ordinal: "13", Title: "第一集", Seconds: 1421, Synopsis: "简介" },
            { Number: 2, Ordinal: "14", Title: "原名", Seconds: 1366, AirDate: "2026-10-11" },
            { Number: 3, Ordinal: "15.5", Seconds: 0 }
        ], "main episodes, stable season numbering, cross-page duplicates");
        var entry = new Entry(new Show(42, "续集", Episodes: 5))
        {
            Items = [new(1, "本机标题", "one.mp4") { Position = 1700 }, new(9, "额外条目", "extra.mp4")]
        };
        var view = CatalogEpisode.DirectoryFor(entry, rows);
        Check(view.Count == 6 && view[3].Ordinal == "4" && view[5].Title == "额外条目", "partial list and bound extras");
        Check(view[0].HasAlternateNumber && entry.Find(view[0].Number)?.Position == 1700 && entry.Find(13) == null,
            "display numbering must not change progress or source keys");
        Check(CatalogEpisode.DirectoryFor(entry, []).Count == 6 && entry.Items.Count == 2, "directory is not a binding");
        entry.Show = new Show(-1, "本机作品", Episodes: 90);
        Check(CatalogEpisode.DirectoryFor(entry, rows).Count == 2, "personal entries only use local items");
        var duplicate = await Catalog.ReadEpisodesAsync((_, _) => Task.FromResult(first), default);
        Check(duplicate.Count == 2, "stop on repeated pages");
        var partial = await Catalog.ReadEpisodesAsync((offset, _) =>
            offset == 0 ? Task.FromResult(first) : throw new HttpRequestException(), default);
        Check(partial.Count == 2, "retain fetched pages on failure");
        Check(Page("""{"id":42,"eps":[{"id":2,"type":0,"sort":7},{"id":3,"type":1}]}""", true).Rows.Count == 1,
            "legacy endpoint");
        using var canceled = new CancellationTokenSource();
        canceled.Cancel();
        try
        {
            await Catalog.ReadEpisodesAsync((_, _) => throw new Exception("fetch after cancellation"), canceled.Token);
            throw new Exception("missed cancellation");
        }
        catch (OperationCanceledException) { }
        Console.WriteLine("Episode directory, numbering, paging, cancellation and local fallback passed.");
    }
}
