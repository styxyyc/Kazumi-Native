namespace Kazumi.Core;

public sealed record ImportPlacement(ImportItem Item, int Number, bool Selected, bool ExistingFile, bool Occupied);
public sealed record ImportPlan(List<ImportPlacement> Rows, string? Issue, int Gaps)
{
    public IEnumerable<ImportPlacement> Chosen => Rows.Where(r => r.Selected);
    public bool Ready => Issue == null;
}

public sealed class FolderReview
{
    private readonly int? explicitNumber;
    public IReadOnlyList<ImportItem> Items { get; }
    public Entry? Target { get; private set; }
    public HashSet<string> Selected { get; } = new(StringComparer.OrdinalIgnoreCase);
    public Dictionary<string, string?> Subtitles { get; } = new(StringComparer.OrdinalIgnoreCase);
    public bool IncludeSubtitles { get; set; }
    public bool KeepNumbers { get; set; }
    public int First { get; set; }
    public bool AddAlternatives { get; set; }
    public string Title { get; set; }
    public int AppendNumber => (Target?.Items.Select(ep => ep.Number).DefaultIfEmpty().Max() ?? 0) + 1;

    public FolderReview(IReadOnlyList<ImportItem> items, Entry? target, int? targetNumber, bool subtitles)
    {
        Items = items.OrderBy(i => i.FileOrder).ToList();
        Title = MediaImport.SuggestTitle(items);
        IncludeSubtitles = subtitles;
        explicitNumber = items.Count == 1 ? targetNumber : null;
        foreach (var item in Items)
        {
            Selected.Add(item.Path);
            Subtitles[item.Path] = item.Subtitle;
        }
        Attach(target);
    }

    public void Attach(Entry? target)
    {
        Target = target;
        KeepNumbers = explicitNumber == null && Items.Any(x => x.OriginalNumber > 0);
        First = explicitNumber ?? AppendNumber;
        AddAlternatives = explicitNumber.HasValue;
    }

    public void Append()
    {
        First = AppendNumber;
        KeepNumbers = false;
        AddAlternatives = false;
    }

    public ImportPlan Plan()
    {
        var episodes = Target?.Items ?? [];
        var files = episodes.SelectMany(e => e.Sources).Where(s => !s.Online).Select(s => s.Address)
            .ToHashSet(StringComparer.OrdinalIgnoreCase);
        var occupied = episodes.Where(e => e.Sources.Any(s => !s.Online)).Select(e => e.Number).ToHashSet();
        var rows = new List<ImportPlacement>(Items.Count);
        int next = First;
        foreach (var item in Items)
        {
            bool selected = Selected.Contains(item.Path);
            int number = KeepNumbers ? item.OriginalNumber : selected ? next++ : 0;
            rows.Add(new(item, number, selected, files.Contains(item.Path), occupied.Contains(number)));
        }
        var chosen = rows.Where(r => r.Selected).ToArray();
        var seasons = chosen.Select(r => r.Item.Season).Where(x => x.HasValue).Distinct().ToList();
        string? issue = null;
        if (chosen.Length == 0) issue = "请至少选择一个视频。";
        else if (seasons.Count > 1) issue = "所选文件包含多个季度，请每次只选一季。";
        else if (chosen.Any(r => r.ExistingFile)) issue = "部分文件已在此作品中，请跳过已有文件。";
        else if (chosen.Any(r => r.Number is < 1 or > 99999)) issue = KeepNumbers
            ? "部分文件无法识别集号，请取消选择或改用连续编号。" : "请把集号设在 1 到 99999 之间。";
        else if (chosen.GroupBy(r => r.Number).FirstOrDefault(g => g.Count() > 1) is { } duplicate)
            issue = $"第 {duplicate.Key} 集有多个文件，请只选一份或改用连续编号。";
        else if (!AddAlternatives && chosen.Any(r => r.Occupied))
            issue = "部分集号已有本地文件，请跳过已有集数或选择追加。";
        else if (seasons.Count == 1 && files.Select(MediaImport.SeasonFor).Where(s => s.HasValue)
            .Distinct().Take(2).ToArray() is [var season] && seasons[0] != season)
            issue = $"所选文件是第 {seasons[0]} 季，目标作品已有第 {season} 季文件，请分开导入。";

        var numbers = chosen.Select(r => r.Number).Concat(episodes.Where(e => e.HasSource).Select(e => e.Number))
            .Distinct().Order().ToArray();
        int gaps = numbers.Length > 0 && issue == null ? numbers[^1] - numbers[0] + 1 - numbers.Length : 0;
        return new(rows, issue, gaps);
    }

    public void SkipExisting()
    {
        var plan = Plan();
        foreach (var row in plan.Chosen)
            if (row.ExistingFile || KeepNumbers && row.Occupied) Selected.Remove(row.Item.Path);
    }

    public async Task<List<string>> VerifyAsync(Func<string, CancellationToken, Task<bool>> probe,
        Action<int, int, string> progress, CancellationToken ct)
    {
        var plan = Plan();
        if (!plan.Ready) throw new InvalidDataException(plan.Issue);
        var files = plan.Chosen.ToArray();
        var failures = new List<string>();
        for (int i = 0; i < files.Length; ++i)
        {
            ct.ThrowIfCancellationRequested();
            string path = files[i].Item.Path;
            progress(i + 1, files.Length, path);
            if (!await probe(path, ct)) failures.Add(path);
        }
        ct.ThrowIfCancellationRequested();
        return failures;
    }

    // Commit synchronously on the library's owning thread, after the asynchronous probes finish.
    // A playing window can retain references to both the entry and its episodes, so roll back in place.
    public (Entry Entry, List<Episode> Episodes) Commit(Library library, Action<Library> persist, MediaStore.Batch? copies = null)
    {
        var plan = Plan();
        if (!plan.Ready) throw new InvalidDataException(plan.Issue);
        if (Target == null && string.IsNullOrWhiteSpace(Title)) throw new InvalidDataException("请填写作品名称。");
        var target = Target ?? library.Create(Title.Trim());
        if (library.Entries.Any(item => item != target && item.LibraryId == target.LibraryId))
            throw new InvalidDataException("目标作品已更改，请重新选择。");
        var rows = plan.Chosen.OrderBy(r => r.Number).Select(r => new Episode(r.Number, r.Item.Name,
            r.Item.Path, IncludeSubtitles ? Subtitles[r.Item.Path] : null)).ToList();
        if (copies != null)
        {
            if (copies.Copies.Count() != rows.Count) throw new InvalidDataException("所选文件已变化，请重新核对。");
            foreach (var row in rows) copies.Bind(row);
        }
        int previousCopies = library.MediaCopies.Count;
        var order = library.Entries.ToArray();
        var episodes = target.Items.ToArray();
        var before = (target.LastNumber, target.SourceName, target.Modified);
        var numbers = rows.Select(row => row.Number).ToHashSet();
        var edits = episodes.Where(ep => numbers.Contains(ep.Number))
            .Select(ep => (Item: ep, ep.Name, ep.Subtitle, Sources: ep.Sources.ToArray())).ToArray();
        try
        {
            target.Bind(rows, "本地视频");
            library.Store(target);
            if (copies != null) library.MediaCopies.AddRange(copies.Copies);
            persist(library);
            copies?.Committed();
            return (target, rows);
        }
        catch
        {
            library.MediaCopies.RemoveRange(previousCopies, library.MediaCopies.Count - previousCopies);
            foreach (var snapshot in edits)
            {
                snapshot.Item.Name = snapshot.Name;
                snapshot.Item.Subtitle = snapshot.Subtitle;
                snapshot.Item.Sources.Clear();
                snapshot.Item.Sources.AddRange(snapshot.Sources);
            }
            target.Items.Clear();
            target.Items.AddRange(episodes);
            (target.LastNumber, target.SourceName, target.Modified) = before;
            library.Entries.Clear();
            library.Entries.AddRange(order);
            throw;
        }
    }
}
