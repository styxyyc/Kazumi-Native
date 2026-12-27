using System.Text.Json;
using Kazumi.Core;

internal static class FolderReviewTests
{
    public static async Task Run()
    {
        var folder = Directory.CreateTempSubdirectory("KazumiReview-");
        try
        {
            await NumberingAndProbes(folder.FullName);
            CommitAndRecover(folder.FullName);
            PersonalMapping(folder.FullName);
        }
        finally { folder.Delete(recursive: true); }
        Console.WriteLine("Season review, verification, append, gap filling, rollback and personal mapping passed.");
    }

    private static void Check(bool ok, string name)
    {
        if (!ok) throw new Exception("Folder review · " + name);
    }

    private static async Task NumberingAndProbes(string folder)
    {
        string Touch(string name)
        {
            string file = Path.Combine(folder, name);
            File.WriteAllText(file, "");
            return file;
        }
        string first = Touch("夜航 S01E02.mkv");
        string second = Touch("夜航 S01E05.mkv");
        string extra = Touch("夜航 PV.mp4");
        string dup = Touch("夜航 S01E02 - alternate.mkv");
        string other = Touch("夜航 第二季 第06话.mkv");
        var items = MediaImport.Scan([folder]);
        Check(items.Count == 5 && items.Select(i => i.Number).Distinct().Count() == 5, "legacy Scan numbering");
        Check(MediaImport.SeasonFor("NightS03E04.mkv") == 3 && MediaImport.SeasonFor("节目 2x04.mkv") == 2
            && MediaImport.SeasonFor("夜航 1920x1080.mkv") == null, "season patterns and dimensions");
        Check(items.Count(i => i.OriginalNumber == 2) == 2 && items.Single(i => i.Path == extra).OriginalNumber == 0,
            "preserve original hints");
        var review = new FolderReview(items, null, null, true);
        Check(review.Plan().Issue?.Contains("季度") == true, "reject multiple seasons");
        review.Selected.Remove(other);
        Check(!review.Plan().Ready, "unknown episode needs review");
        review.Selected.Remove(extra);
        Check(review.Plan().Issue?.Contains("多个文件") == true, "reject duplicates");
        review.Selected.Remove(dup);
        Check(review.Plan().Ready && review.Plan().Gaps == 2, "excluded trailers and gap count");
        review.KeepNumbers = false;
        review.First = 99999;
        Check(!review.Plan().Ready, "reject overflow");
        review.First = 7;
        Check(review.Plan().Chosen.Select(r => r.Number).SequenceEqual([7, 8]), "shifted consecutive numbers");
        int probes = 0;
        var failed = await review.VerifyAsync((file, _) => Task.FromResult(file == first),
            (index, count, _) => Check(index == ++probes && count == 2, "progress"), default);
        Check(probes == 2 && failed.SequenceEqual([second]), "probe every selected file");
        using var cancel = new CancellationTokenSource();
        probes = 0;
        try
        {
            await review.VerifyAsync((_, _) => { probes++; cancel.Cancel(); return Task.FromResult(true); },
                (_, _, _) => { }, cancel.Token);
            throw new Exception("Expected probe cancellation");
        }
        catch (OperationCanceledException) when (cancel.IsCancellationRequested) { }
        Check(probes == 1, "cancellation before next probe");
    }

    private static void CommitAndRecover(string folder)
    {
        var library = new Library();
        var store = new LibraryStore(folder);
        var local = library.Create("夜航");
        var first = new Episode(1, "开篇", "夜航 S01E01.mp4") { ManualSubtitle = "remember.srt" };
        local.Bind([first, new Episode(3, "重逢", "夜航 S01E03.mp4")], "本地");
        local.Record(first, 3000, 40000, false);
        library.Store(local);
        var marker = library.Create("另一部");
        marker.Favorite = true;
        library.Store(marker);
        store.Save(library);

        var mixed = new FolderReview([new("夜航 S02E02.mp4", 2, "2") { Season = 2 }], local, null, true);
        Check(!mixed.Plan().Ready, "reject a different season on append");
        var review = new FolderReview([
            new("替代 E01.mp4", 1, "1"),
            new("补齐 E02.mkv", 2, "2", "补齐 E02.srt"),
            new("夜航 S01E03.mp4", 3, "3")
        ], null, null, true);
        review.Attach(local);
        Check(!review.Plan().Ready, "confirm existing episodes");
        review.SkipExisting();
        Check(review.Plan().Ready && review.Plan().Chosen.Single().Number == 2, "one-click gap filling");
        var before = JsonSerializer.Serialize(library);
        try
        {
            review.Commit(library, _ => throw new IOException("simulated storage failure"));
            throw new Exception("Expected rollback");
        }
        catch (IOException) { }
        Check(JsonSerializer.Serialize(library) == before && local.Find(1) == first, "restore entry references and order");
        review.Commit(library, store.Save);
        Check(local.Find(2)?.Subtitle == "补齐 E02.srt" && local.Find(1)?.Position == 3000, "fill gaps without losing progress");
        var append = new FolderReview([new("新文件.mkv", 1, "后记", "字幕.srt")], local, null, false);
        append.Append();
        Check(append.Plan().Chosen.Single().Number == 4, "append past last episode");
        append.Commit(library, store.Save);
        Check(local.Find(4) is { Subtitle: null }, "disable sibling import");
        var single = new FolderReview([new("其他.mp4", 6, "", "其他.srt")], local, 1, true);
        before = JsonSerializer.Serialize(library);
        try
        {
            single.Commit(library, _ => throw new IOException("failed source addition"));
            throw new Exception("Expected rollback");
        }
        catch (IOException) { }
        Check(library.Entries.Contains(local) && local.Find(1) == first && before == JsonSerializer.Serialize(library),
            "restore changed source order and subtitle on failure");
        single.Commit(library, store.Save);
        Check(first.Sources.Count == 2 && first.Source == "其他.mp4" && first.ManualSubtitle == "remember.srt",
            "explicit alternate retains original source and manual captions");
        var fresh = new FolderReview([new("试映.mp4", 1, "1")], null, null, false);
        before = JsonSerializer.Serialize(library);
        try { fresh.Commit(library, _ => throw new IOException("first import failed")); }
        catch (IOException) { }
        Check(JsonSerializer.Serialize(library) == before, "remove failed new entry");
    }

    private static void PersonalMapping(string folder)
    {
        var library = new Library();
        var store = new LibraryStore(folder);
        var show = new Show(7, "远航", Episodes: 12);
        var published = library.Resolve(show);
        published.Favorite = true;
        library.Store(published);
        var local = library.Create("影片");
        var original = local.Show;
        var file = new Episode(1, "本机标题", "one.mp4") { Position = 1200 };
        local.Bind([file, new Episode(5, "花絮", "five.mp4")], "本地");
        library.Store(local);
        Check(library.Match(local, show, 3) && !local.Favorite && published.Favorite && local.Private, "independent match");
        Check(library.Resolve(show) == published && library.Resolve(original) == local, "stable identity");
        var rows = CatalogEpisode.DirectoryFor(local, [new(1, "1", "第一集"), new(3, "15", "对应集")]);
        Check(rows.Count == 2 && rows[0] is { Number: 1, Ordinal: "15", Title: "对应集" } && rows[1].Title == "花絮",
            "map local first episode and retain extras");
        Check(library.AdjustMatch(local, 1) && local.Find(1) == file && file.Position == 1200, "preserve stable episode keys");
        Check(library.RenamePersonal(local, "自选标题") && local.ApplyCatalogMetadata(show with { Rating = 9.0 }) &&
            local.Show.Title == "自选标题" && local.Show.Rating == 9.0, "preserve alias across refresh");
        var saved = JsonSerializer.Serialize(library);
        try { library.SavePersonalEdit(local, () => library.Unmatch(local), _ => throw new IOException()); }
        catch (IOException) { }
        Check(JsonSerializer.Serialize(library) == saved, "metadata rollback");
        library.SavePersonalEdit(local, () => library.Match(local, new Show(8, "新资料"), 4), store.Save);
        var loaded = store.Load();
        var restored = loaded.Resolve(original);
        Check(restored.CatalogStart == 4 && restored.Show.Id == 8 && !restored.ApplyCatalogMetadata(show), "ignore stale result");
        Check(loaded.Unmatch(restored) && restored.Show == original && restored.CatalogStart == 1 &&
            restored.Find(1)?.Resume == 1200 && !restored.ApplyCatalogMetadata(new(8, "过期")), "unmatch and recover title");
    }
}
