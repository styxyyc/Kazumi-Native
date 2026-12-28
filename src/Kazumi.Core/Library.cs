using System.Text.Json;
using System.Text.Json.Serialization;

namespace Kazumi.Core;

public sealed record RuleBinding(string Name, string Host, string Key, string Line, int? Number,
    string Label, bool WebPage, int Offset = 0, bool Manual = false);

public sealed record PlaySource(string Address, string Label, RuleBinding? Rule = null)
{
    // Legacy bindings do not retain how a route was chosen. Keep them explicit by default.
    [JsonIgnore(Condition = JsonIgnoreCondition.WhenWritingDefault)]
    public bool AutoMatched { get; init; }
    [JsonIgnore] public bool CanProbe => AutoMatched && Online && Rule is { Manual: false, Number: > 0 };
    [JsonIgnore] public bool Online => Address.StartsWith("https://", StringComparison.OrdinalIgnoreCase);
    [JsonIgnore] public string Description => Rule != null ? $"{Rule.Name} · {Rule.Line}" :
        Online && Uri.TryCreate(Address, UriKind.Absolute, out var uri) ? uri.IdnHost : Path.GetFileName(Address);

    public bool SameAs(PlaySource other)
    {
        if (Rule is { } r && other.Rule is { } s)
            return r.Name == s.Name && r.Host == s.Host && r.Key == s.Key && r.Line == s.Line &&
                (r.Number.HasValue && !r.Manual ? r.Number == s.Number : Address == other.Address);
        return Rule == null && other.Rule == null &&
            string.Equals(Address, other.Address, Online ? StringComparison.Ordinal : StringComparison.OrdinalIgnoreCase);
    }
}

public sealed partial class Episode
{
    [JsonConstructor] public Episode() { }
    public Episode(int number, string name, string source, string? subtitle = null)
    {
        Number = number;
        Name = name;
        Subtitle = subtitle;
        if (!string.IsNullOrWhiteSpace(source)) Sources.Add(new(source, ""));
    }
    public int Number { get; set; }
    public string Name { get; set; } = "";
    public string? Subtitle { get; set; }
    public List<PlaySource> Sources { get; set; } = [];
    // Only deserialized from the unversioned 0.1 library. New writes carry a list of alternatives.
    [JsonPropertyName("Source"), JsonIgnore(Condition = JsonIgnoreCondition.WhenWritingNull)]
    public string? OldSource { get => null; set { if (!string.IsNullOrWhiteSpace(value)) Sources.Add(new(value, "")); } }
    [JsonIgnore] public PlaySource? Primary => Sources.FirstOrDefault();
    [JsonIgnore] public string Source => Primary?.Address ?? "";
    [JsonIgnore] public bool Online => Primary?.Online == true;
    [JsonIgnore] public bool HasSource => Sources.Count > 0;
    public long Position { get; set; }
    public long Duration { get; set; }
    public bool Finished { get; set; }
    public DateTimeOffset? Updated { get; set; }
    [JsonIgnore] public long Resume => Finished ? 0 : Position;

    public void Add(PlaySource source, bool prefer)
    {
        if (string.IsNullOrWhiteSpace(source.Address)) throw new InvalidDataException("缺少来源地址。");
        int index = Sources.FindIndex(source.SameAs);
        if (index >= 0)
        {
            if (!prefer && source.AutoMatched && !Sources[index].AutoMatched) return;
            if (!prefer) { Sources[index] = source; return; }
            Sources.RemoveAt(index);
        }
        if (prefer) Sources.Insert(0, source);
        else Sources.Add(source);
    }
}

public enum WatchStatus { None, Wish = 1, Finished = 2, Watching = 3, Paused = 4, Dropped = 5 }

public sealed partial class Entry(Show show)
{
    public Show Show { get; set; } = show;
    public Show? Personal { get; set; }
    [JsonIgnore] public int LibraryId => Personal?.Id ?? Show.Id;
    [JsonIgnore] public bool Private => LibraryId < 0;
    public bool Favorite { get; set; }
    public WatchStatus Status { get; set; }
    public DateTimeOffset Modified { get; set; } = DateTimeOffset.UtcNow;
    [JsonPropertyName("Following"), JsonIgnore(Condition = JsonIgnoreCondition.WhenWritingNull)]
    public bool? LegacyFollowing { get; set; }
    [JsonIgnore] public bool Following
    {
        get => Status != WatchStatus.None;
        set
        {
            if (!value) Status = WatchStatus.None;
            else if (Status == WatchStatus.None) Status = Watched == null ? WatchStatus.Wish : WatchStatus.Watching;
        }
    }
    public List<Episode> Items { get; set; } = [];
    public int LastNumber { get; set; }
    public DateTimeOffset? Watched { get; set; }
    public string SourceName { get; set; } = "";
    [JsonIgnore] public bool HasLocal => Items.Any(e => e.Sources.Any(s => !s.Online));
    [JsonIgnore] public bool HasSources => Items.Any(e => e.HasSource);
    [JsonIgnore] public Episode? Current => Find(LastNumber) ?? Items.FirstOrDefault();
    [JsonIgnore] public Episode? Next => Current is { } current ? Find(current.Number + 1) : null;
    [JsonIgnore] public Episode? Suggested
    {
        get
        {
            if (Current is not { Finished: true } current) return Current;
            return Items.FirstOrDefault(x => x.Number > current.Number && !x.Finished)
                ?? Items.FirstOrDefault(x => !x.Finished) ?? current;
        }
    }

    public Episode? Find(int number) => Items.FirstOrDefault(x => x.Number == number);

    // Merge by catalogue number. Never replace the object the player is recording into.
    public void Bind(IEnumerable<Episode> episodes, string name, bool prefer = true)
    {
        var incoming = episodes.ToList();
        if (incoming.Count == 0 || incoming.Any(x => x.Number is < 1 or > 100000 || !x.HasSource) ||
            incoming.DistinctBy(x => x.Number).Count() != incoming.Count)
            throw new InvalidDataException("请核对剧集和集号。");
        var index = Items.ToDictionary(x => x.Number);
        foreach (var ep in incoming)
        {
            if (!index.TryGetValue(ep.Number, out var target))
            {
                target = ep;
                Items.Add(target);
            }
            if (target.Name.Length == 0) target.Name = ep.Name;
            target.Subtitle ??= ep.Subtitle;
            foreach (var source in ep.Sources.ToArray().Reverse())
                target.Add(source.Label.Length == 0 ? source with { Label = name } : source, prefer);
        }
        Items.Sort((a, b) => a.Number.CompareTo(b.Number));
        if (Find(LastNumber) == null && Watched == null) LastNumber = Items[0].Number;
        Describe();
    }

    public void Unbind(Episode? episode = null, PlaySource? source = null)
    {
        foreach (var item in Items.Where(e => episode == null || e == episode))
        {
            if (source == null) item.Sources.Clear();
            else item.Sources.RemoveAll(source.SameAs);
        }
        Items.RemoveAll(x => !x.HasSource && x.Updated == null && !x.Finished && x.Position == 0 && x.Subtitle == null && x.ManualSubtitle == null && x.DanmakuCache == null);
        Describe();
    }

    public void Describe()
    {
        var names = Items.SelectMany(x => x.Sources).Select(x => x.Label).Distinct().Take(2).ToArray();
        SourceName = names.Length switch { 0 => "待绑定", 1 => names[0], _ => "多个来源" };
    }

    public void Record(Episode episode, long position, long duration, bool ended)
    {
        if (position < 0 || !Items.Contains(episode)) return;
        long length = Math.Max(0, duration);
        long point = length > 0 ? Math.Min(position, length) : position;
        bool finished = ended || length >= 10000 && point >= length - Math.Min(60000, length * .04);
        if (episode.Updated != null && episode.Duration == length && episode.Position == point && episode.Finished == finished)
            return;
        LastNumber = episode.Number;
        Watched = episode.Updated = Modified = DateTimeOffset.UtcNow;
        if (Status == WatchStatus.Wish && (position > 0 || ended)) Status = WatchStatus.Watching;
        episode.Duration = length;
        episode.Position = point;
        episode.Finished = finished;
    }

    public void ClearHistory()
    {
        LastNumber = 0;
        Watched = null;
        foreach (var item in Items) { item.Position = 0; item.Finished = false; item.Updated = null; }
        Items.RemoveAll(x => !x.HasSource && x.Subtitle == null && x.ManualSubtitle == null && x.DanmakuCache == null);
    }
}

public sealed partial class Library
{
    public const int CurrentSchema = 4;
    public int Schema { get; set; } = 3;

    // Old writers would silently drop the ownership receipts or requeue a live BITS
    // transfer. Keep ordinary libraries readable by those clients until the user opts in.
    internal int RequiredSchema => MediaCopies.Count != 0 ||
        Downloads?.Any(job => job is { UseWindows: true, State: not OfflineState.Ready } or { Transfer: not null }) == true
        ? CurrentSchema : 3;
    public List<Entry> Entries { get; init; } = [];
    public string Theme { get; set; } = "System";
    public string Accent { get; set; } = "Teal";
    public bool SystemMaterial { get; set; } = true;
    public bool RotateFeatured { get; set; } = true;
    public double SidebarWidth { get; set; } = 212;
    public bool TableView { get; set; }
    public bool SidebarCollapsed { get; set; }
    public bool CheckUpdatesOnStartup { get; set; }
    public bool IncludePreviews { get; set; } = true;
    public DateTimeOffset? LastUpdateCheck { get; set; }
    public bool AutoNext { get; set; } = true;
    public bool Resume { get; set; } = true;
    public bool Online { get; set; } = true;
    public int Volume { get; set; } = 75;
    [JsonIgnore(Condition = JsonIgnoreCondition.WhenWritingNull)] public string? Rule { get; set; }
    public RuleBook Rules { get; set; } = new();
    public bool AutoMatch { get; set; } = true;
    public bool FastStart { get; set; } = true;
    public bool ProbeSources { get; set; }
    public string? LastGoodRule { get; set; }
    [JsonIgnore] public IEnumerable<Entry> History =>
        Entries.Where(e => e.Watched.HasValue).OrderByDescending(e => e.Watched);

    public Entry Resolve(Show show) => Entries.FirstOrDefault(e => e.LibraryId == show.Id) ?? new Entry(show);
    internal int LowestLocalId => Entries.Select(e => e.LibraryId).Concat(Downloads.Select(j => j.LibraryId)).Append(0).Min();
    public Entry Create(string title)
    {
        int min = LowestLocalId;
        if (min == int.MinValue) throw new InvalidDataException("本地作品编号不足。");
        return new(new Show(min - 1, title)) { PortableId = NewPortableId() };
    }

    public bool Match(Entry local, Show subject, int first = 1)
    {
        if (!local.Private || subject.Id <= 0 || !Entries.Contains(local) || first is < 1 or > 100000) return false;
        // Only borrow the catalogue presentation. Library identity, files and history stay independent.
        local.Personal ??= local.Show;
        local.CatalogStart = first;
        local.MatchedTitle = null;
        local.Show = subject;
        Store(local);
        return true;
    }

    public void ClearPlaybackHistory()
    {
        var now = DateTimeOffset.UtcNow;
        Entries.RemoveAll(entry =>
        {
            if (entry.Watched == null && entry.LastNumber == 0 && !entry.Items.Any(ep =>
                ep.Updated != null || ep.Finished || ep.Position > 0 || ep.Duration > 0)) return false;
            entry.ClearHistory();
            entry.Modified = now;
            return !entry.KeepInLibrary;
        });
    }

    public void Store(Entry entry)
    {
        entry.Modified = DateTimeOffset.UtcNow;
        Entries.RemoveAll(e => e.LibraryId == entry.LibraryId);
        if (entry.KeepInLibrary) Entries.Insert(0, entry);
    }
}

public sealed partial class LibraryStore(string root)
{
    private readonly string path = Path.Combine(root, "library.json");
    public Library Load()
    {
        checkpointRevision = Guid.Empty;
        savedEpisode = null;
        if (!File.Exists(path))
        {
            if (File.Exists(path + ".bak")) return Read(path + ".bak");
            return new();
        }
        try { return RestorePlayback(Read(path)); }
        catch (JsonException)
        {
            // Only rotate after a successful read. The backup remains usable if the process exits now.
            var restored = Read(path + ".bak");
            File.Move(path, path + "." + DateTime.UtcNow.Ticks + ".corrupt");
            return restored;
        }
    }

    private static Library Read(string file)
    {
        var state = JsonSerializer.Deserialize<Library>(File.ReadAllBytes(file));
        if (state?.Schema > Library.CurrentSchema) throw new InvalidDataException("媒体库由更新的版本创建，请升级客户端。");
        if (state?.Entries == null || state.Rules?.Items == null ||
            state.MediaCopies == null || state.MediaCopies.Any(m => m?.Valid != true) ||
            state.MediaCopies.DistinctBy(m => m.Id).Count() != state.MediaCopies.Count ||
            state.Rules.Items.Any(x => string.IsNullOrWhiteSpace(x?.Name) || x.Json == null) ||
            state.Rules.Items.DistinctBy(x => x.Name, StringComparer.OrdinalIgnoreCase).Count() != state.Rules.Items.Count ||
            state.Entries.Any(e => e?.Show?.Title == null || e.Items == null ||
            e.Items.Any(x => x?.Sources == null || x.Number is < 1 or > 100000 || x.Name == null ||
                x.Sources.Any(s => string.IsNullOrWhiteSpace(s?.Address) || s.Label == null)) ||
            e.Items.DistinctBy(x => x.Number).Count() != e.Items.Count)) throw new JsonException("媒体库格式无效。");
        if (state.Rule is { } json)
        {
            try
            {
                var old = new RuleClient(json);
                if (state.Rules.Items.All(x => x.Name != old.Name))
                    state.Rules.Items.Add(new InstalledRule { Name = old.Name, Json = json, Enabled = false });
                state.Rule = null;
            }
            catch (InvalidDataException) { /* Preserve unrecognized legacy JSON for manual recovery. */ }
        }
        foreach (var e in state.Entries)
        {
            if (e.LegacyFollowing == true) e.Following = true;
            e.LegacyFollowing = null;
            e.Items.Sort((a,b) => a.Number.CompareTo(b.Number));
            foreach (var ep in e.Items)
            {
                if (ep.Position > 0 || ep.Finished || ep.Number == e.LastNumber) ep.Updated ??= e.Watched;
                if (ep.Primary is { Label.Length: 0 } old)
                    ep.Sources[0] = old with { Label = e.SourceName.Length > 0 ? e.SourceName : old.Online ? "网络链接" : "本地视频" };
            }
            e.Describe();
        }
        state.InitializePortableIds();
        state.NormalizeLayout();
        state.Schema = state.RequiredSchema;
        return state;
    }

    public void Save(Library state)
    {
        if (state.Schema > Library.CurrentSchema) throw new InvalidDataException("媒体库由更新的版本创建。");
        state.Schema = state.RequiredSchema;
        state.InitializePortableIds();
        Directory.CreateDirectory(root);
        string temp = path + "." + Guid.NewGuid().ToString("N") + ".tmp";
        Guid previous = state.SavedRevision;
        state.SavedRevision = Guid.NewGuid();
        try
        {
            long length;
            using (var output = new FileStream(temp,FileMode.CreateNew,FileAccess.Write,FileShare.None))
            {
                JsonSerializer.Serialize(output,state);
                output.Flush(true);
                length = output.Length;
            }
            if (File.Exists(path)) File.Replace(temp,path,path + ".bak");
            else File.Move(temp,path);
            checkpointRevision = length >= CheckpointThreshold ? state.SavedRevision : Guid.Empty;
            savedEpisode = null;
            DeleteIfPresent(ProgressPath);
        }
        catch
        {
            state.SavedRevision = previous;
            DeleteIfPresent(temp);
            throw;
        }
    }
}
