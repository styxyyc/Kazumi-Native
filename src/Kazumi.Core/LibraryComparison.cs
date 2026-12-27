namespace Kazumi.Core;

/// <summary>Compares the portable projection. A download or a subtitle change never replaces an episode object.</summary>
public sealed class LibraryComparison
{
    public sealed record Options(WatchStatus Status, bool Favorite, int Intro, int Outro)
    {
        internal static Options From(Entry e) => new(e.Status, e.Favorite, e.IntroSeconds, e.OutroSeconds);
        internal void Apply(Entry e) => (e.Status, e.Favorite, e.IntroSeconds, e.OutroSeconds) = (Status, Favorite, Intro, Outro);
    }
    public sealed record Conflict(long Id, string Title, Options Local, Options Incoming);
    private readonly byte[] before;
    private readonly byte[] incoming;
    private readonly bool catalogOnly;
    public bool HasLocalData { get; }
    public int LocalOnly { get; }
    public int IncomingOnly { get; }
    public int IncomingPersonal { get; }
    public int LocalProgress { get; }
    public int IncomingProgress { get; }
    public int NewGroups { get; }
    public IReadOnlyList<Conflict> Conflicts { get; }

    public LibraryComparison(byte[] local, byte[]? other, bool catalogOnly)
    {
        this.catalogOnly = catalogOnly;
        before = local.ToArray();
        var a = LibraryExchange.Import(before, catalogOnly);
        var b = other == null ? new Library() : LibraryExchange.Import(other, catalogOnly);
        incoming = LibraryExchange.Export(b, catalogOnly);
        HasLocalData = a.Entries.Count > 0 || a.Groups.Count > 0;
        NewGroups = b.Groups.Except(a.Groups).Count();
        IncomingPersonal = b.Entries.Count(e => e.Private);
        var left = a.Entries.ToDictionary(e => e.ExchangeId);
        var right = b.Entries.ToDictionary(e => e.ExchangeId);
        IncomingOnly = right.Keys.Except(left.Keys).Count();
        LocalOnly = left.Keys.Except(right.Keys).Count();
        List<Conflict> conflicts = [];
        foreach (var id in left.Keys.Union(right.Keys))
        {
            var ours = left.GetValueOrDefault(id);
            var theirs = right.GetValueOrDefault(id);
            if (ours != null && theirs != null && Options.From(ours) != Options.From(theirs))
                conflicts.Add(new(id, ours.Show.Title, Options.From(ours), Options.From(theirs)));
            var lm = ours?.Items.ToDictionary(ep => ep.Number, ep => ep.Updated) ?? [];
            var rm = theirs?.Items.ToDictionary(ep => ep.Number, ep => ep.Updated) ?? [];
            LocalProgress += lm.Count(p => !rm.TryGetValue(p.Key, out var time) || p.Value > time);
            IncomingProgress += rm.Count(p => !lm.TryGetValue(p.Key, out var time) || p.Value > time);
        }
        Conflicts = conflicts.OrderBy(x => x.Title, StringComparer.CurrentCultureIgnoreCase).ToArray();
    }

    public void CheckCurrent(Library current)
    {
        if (!before.AsSpan().SequenceEqual(LibraryExchange.Export(current, catalogOnly)))
            throw new InvalidDataException("对照后本机媒体库已变化，请重新读取再合并。");
    }

    // Resolve on independent, whitelisted data. A canceled or failed upload never touches the live library.
    public Resolution Resolve(IReadOnlySet<long> preferIncoming)
    {
        var output = LibraryExchange.Import(before, catalogOnly);
        var other = LibraryExchange.Import(incoming, catalogOnly);
        var differences = Conflicts.ToDictionary(c => c.Id);
        var local = output.Entries.ToDictionary(e => e.ExchangeId);
        foreach (var item in other.Entries)
        {
            if (!local.TryGetValue(item.ExchangeId, out var e)) { output.Entries.Add(item); continue; }
            MergeProgress(e, item);
            e.Groups = [.. e.Groups.Union(item.Groups)];
            e.Modified = e.Modified > item.Modified ? e.Modified : item.Modified;
            if (differences.TryGetValue(item.ExchangeId, out var conflict))
            {
                (preferIncoming.Contains(item.ExchangeId) ? conflict.Incoming : conflict.Local).Apply(e);
                e.Modified = DateTimeOffset.UtcNow;
            }
        }
        output.Groups = [.. output.Groups.Union(other.Groups)];
        return new(this, LibraryExchange.Export(output, catalogOnly));
    }

    private static void MergeProgress(Entry e, Entry other, Stack<Action>? undo = null)
    {
        var index = e.Items.ToDictionary(x => x.Number);
        bool changed = false;
        foreach (var mark in other.Items)
        {
            if (!index.TryGetValue(mark.Number, out var ep))
            {
                e.Items.Add(mark);
                undo?.Push(() => e.Items.Remove(mark));
            }
            else
            {
                if (ep.Updated >= mark.Updated) continue;
                var old = (ep.Position, ep.Duration, ep.Finished, ep.Updated);
                undo?.Push(() => (ep.Position, ep.Duration, ep.Finished, ep.Updated) = old);
                (ep.Position, ep.Duration, ep.Finished, ep.Updated) = (mark.Position, mark.Duration, mark.Finished, mark.Updated);
            }
            changed = true;
        }
        if (!changed) return;
        e.Items.Sort((a,b) => a.Number.CompareTo(b.Number));
        LibraryExchange.UpdateLast(e);
    }

    public sealed class Resolution
    {
        private readonly LibraryComparison plan;
        private readonly byte[] bytes;
        internal Resolution(LibraryComparison plan, byte[] bytes) { this.plan = plan; this.bytes = bytes; }
        public byte[] Export() => bytes.ToArray();

        public void Commit(Library current, Action<Library> save)
        {
            plan.CheckCurrent(current);
            var result = LibraryExchange.Import(bytes, plan.catalogOnly);
            var known = current.Entries.ToDictionary(e => e.ExchangeId);
            var privateId = current.LowestLocalId;
            Stack<Action> undo = new();
            try
            {
                var oldGroups = current.Groups;
                undo.Push(() => current.Groups = oldGroups);
                current.Groups = [.. current.Groups.Union(result.Groups)];
                foreach (var other in result.Entries)
                {
                    if (!known.TryGetValue(other.ExchangeId, out var e))
                    {
                        if (other.Private)
                        {
                            if (privateId == int.MinValue) throw new InvalidDataException("本地作品编号不足。");
                            if (other.Personal != null) other.Personal = other.Personal with { Id = --privateId };
                            else other.Show = other.Show with { Id = --privateId };
                        }
                        current.Entries.Add(other);
                        undo.Push(() => current.Entries.Remove(other));
                        continue;
                    }
                    var original = Options.From(e);
                    var old = (e.Modified, e.Groups, e.LastNumber, e.Watched);
                    undo.Push(() => { original.Apply(e); (e.Modified, e.Groups, e.LastNumber, e.Watched) = old; });
                    Options.From(other).Apply(e);
                    e.Modified = other.Modified;
                    e.Groups = [.. e.Groups.Union(other.Groups)];
                    MergeProgress(e, other, undo);
                }
                save(current);
            }
            catch
            {
                while (undo.TryPop(out var restore)) restore();
                throw;
            }
        }
    }
}
