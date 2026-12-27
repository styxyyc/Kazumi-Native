namespace Kazumi.Core;

public sealed record CollectedShow(Show Show, WatchStatus Status);
public sealed record BangumiCollection(BangumiProfile Profile, IReadOnlyList<CollectedShow> Items, int Skipped);
public sealed record CollectionChange(CollectedShow Remote, WatchStatus Before)
{
    public int Id => Remote.Show.Id;
}

/// <summary>Preview and commit only the selected local watch statuses. Never replace a player-owned entry.</summary>
public sealed class CollectionImport
{
    private readonly Dictionary<int, Entry> existing;
    public IReadOnlyList<CollectionChange> Additions { get; }
    public IReadOnlyList<CollectionChange> Conflicts { get; }
    public int Unchanged { get; }

    public CollectionImport(Library library, IEnumerable<CollectedShow> items)
    {
        existing = Index(library);
        var additions = new List<CollectionChange>();
        var conflicts = new List<CollectionChange>();
        foreach (var item in items.DistinctBy(x => x.Show.Id))
        {
            if (item.Show.Id <= 0 || item.Status is < WatchStatus.Wish or > WatchStatus.Dropped) continue;
            var before = existing.GetValueOrDefault(item.Show.Id)?.Status ?? WatchStatus.None;
            if (item.Status == before) Unchanged++;
            else if (before == WatchStatus.None) additions.Add(new(item, before));
            else conflicts.Add(new(item, before));
        }
        Additions = additions;
        Conflicts = conflicts;
    }

    private static Dictionary<int, Entry> Index(Library library)
    {
        Dictionary<int, Entry> entries = [];
        foreach (var entry in library.Entries.Where(e => !e.Private && e.LibraryId > 0))
            if (!entries.TryAdd(entry.LibraryId, entry))
                throw new InvalidDataException("媒体库有重复作品，请先核对本机资料。");
        return entries;
    }

    public int Apply(Library library, IReadOnlySet<int> selected, Action<Library> persist, Entry? displayed = null)
    {
        var current = Index(library);
        var chosen = Additions.Concat(Conflicts).Where(change => selected.Contains(change.Id)).ToList();
        if (chosen.Count == 0) return 0;
        var edits = new List<(Entry Entry, WatchStatus Next)>();
        foreach (var change in chosen)
        {
            var target = current.GetValueOrDefault(change.Id);
            if (target != existing.GetValueOrDefault(change.Id) || (target?.Status ?? WatchStatus.None) != change.Before)
                throw new BangumiConflict("本机追番状态已变化，请重新核对导入项。");
            if (target == null && displayed is { Private: false } && displayed.LibraryId == change.Id)
            {
                if (displayed.Status != change.Before) throw new BangumiConflict("作品状态已变化，请重新核对。");
                target = displayed;
            }
            edits.Add((target ?? new Entry(change.Remote.Show), change.Remote.Status));
        }
        Commit(library, edits, persist);
        return edits.Count;
    }

    public static void SyncLocal(Library library, Entry entry, WatchStatus before, WatchStatus next, Action<Library> persist)
    {
        if (entry.Private || entry.Show.Id <= 0 || entry.Status != before ||
            next is < WatchStatus.Wish or > WatchStatus.Dropped ||
            Index(library).GetValueOrDefault(entry.LibraryId) is { } other && other != entry)
            throw new BangumiConflict("本机状态已变化，已保留原记录。");
        if (entry.Status != next) Commit(library, [(entry, next)], persist);
    }

    private static void Commit(Library library, List<(Entry Entry, WatchStatus Next)> edits, Action<Library> persist)
    {
        var original = library.Entries.ToList();
        var saved = edits.Select(e => (e.Entry, e.Entry.Status, e.Entry.Modified)).ToList();
        var ids = edits.Select(e => e.Entry.LibraryId).ToHashSet();
        try
        {
            var now = DateTimeOffset.UtcNow;
            foreach (var (entry, status) in edits)
            {
                entry.Status = status;
                entry.Modified = now;
            }
            library.Entries.RemoveAll(entry => ids.Contains(entry.LibraryId));
            library.Entries.InsertRange(0, edits.Select(x => x.Entry));
            persist(library);
        }
        catch
        {
            foreach (var (entry, status, modified) in saved)
                (entry.Status, entry.Modified) = (status, modified);
            library.Entries.Clear();
            library.Entries.AddRange(original);
            throw;
        }
    }
}
