using System.Text.Json;
using System.Text.Json.Serialization;

namespace Kazumi.Core;

public sealed record Episode(int Number, string Name, string Source, string? Subtitle = null)
{
    [JsonIgnore] public bool Online => Source.StartsWith("https://", StringComparison.OrdinalIgnoreCase);
    public long Position { get; set; }
    public long Duration { get; set; }
    public bool Finished { get; set; }
    [JsonIgnore] public long Resume => Finished ? 0 : Position;
}

public sealed class Entry(Show show)
{
    public Show Show { get; set; } = show;
    public bool Following { get; set; }
    public List<Episode> Items { get; set; } = [];
    public int LastNumber { get; set; }
    public DateTimeOffset? Watched { get; set; }
    public string SourceName { get; set; } = "";
    [JsonIgnore] public Episode? Current =>
        Items.FirstOrDefault(x => x.Number == LastNumber) ?? Items.FirstOrDefault();
    [JsonIgnore] public Episode? Next => Current is { } current
        ? Items.FirstOrDefault(x => x.Number == current.Number + 1) : null;
    [JsonIgnore] public Episode? Suggested => Current?.Finished == true ? Next ?? Current : Current;

    public void Bind(IEnumerable<Episode> episodes, string name)
    {
        var old = Items.ToDictionary(x => x.Number);
        var replacement = episodes.OrderBy(x => x.Number).ToList();
        if (replacement.Count == 0 || replacement.DistinctBy(x => x.Number).Count() != replacement.Count)
            throw new InvalidDataException("请核对剧集和集号。");
        foreach (var ep in replacement)
        {
            if (!old.TryGetValue(ep.Number, out var previous)) continue;
            ep.Position = previous.Position;
            ep.Duration = previous.Duration;
            ep.Finished = previous.Finished;
        }
        Items = replacement;
        SourceName = name;
        if (!Items.Any(x => x.Number == LastNumber)) LastNumber = Items[0].Number;
    }

    public void Record(Episode episode, long position, long duration, bool ended)
    {
        if (position < 0 || !Items.Contains(episode)) return;
        LastNumber = episode.Number;
        Watched = DateTimeOffset.UtcNow;
        episode.Duration = Math.Max(0, duration);
        episode.Position = duration > 0 ? Math.Min(position, duration) : position;
        episode.Finished = ended || (duration >= 10000 && episode.Position >= duration - Math.Min(60000, duration * .04));
    }

    public void ClearHistory()
    {
        LastNumber = 0;
        Watched = null;
        foreach (var item in Items) { item.Position = 0; item.Finished = false; }
    }
}

public sealed class Library
{
    public List<Entry> Entries { get; init; } = [];
    public bool AutoNext { get; set; } = true;
    public bool Resume { get; set; } = true;
    public bool Online { get; set; } = true;
    public int Volume { get; set; } = 75;
    public string? Rule { get; set; }
    [JsonIgnore] public IEnumerable<Entry> History =>
        Entries.Where(e => e.Watched.HasValue).OrderByDescending(e => e.Watched);

    public Entry Resolve(Show show) => Entries.FirstOrDefault(e => e.Show.Id == show.Id) ?? new Entry(show);
    public Entry Create(string title) => new(new Show(Entries.Select(e => e.Show.Id).Append(0).Min() - 1, title));

    public bool Match(Entry local, Show subject)
    {
        if (local.Show.Id >= 0 || subject.Id <= 0 || !Entries.Contains(local)) return false;
        var other = Entries.FirstOrDefault(x => x.Show.Id == subject.Id);
        if (other?.Items.Count > 0) return false;
        if (other != null) local.Following |= other.Following;
        Entries.Remove(local);
        local.Show = subject;
        Store(local);
        return true;
    }

    public void Store(Entry entry)
    {
        Entries.RemoveAll(e => e.Show.Id == entry.Show.Id);
        if (entry.Following || entry.Items.Count != 0) Entries.Insert(0, entry);
    }
}

public sealed class LibraryStore(string root)
{
    private readonly string path = Path.Combine(root, "library.json");
    public Library Load()
    {
        if (!File.Exists(path)) return new();
        try { return Read(path); }
        catch (JsonException)
        {
            // Keep the damaged file for recovery, never silently initialize a blank library.
            var restored = Read(path + ".bak");
            File.Move(path, path + "." + DateTime.UtcNow.Ticks + ".corrupt");
            return restored;
        }
    }

    private static Library Read(string file)
    {
        var state = JsonSerializer.Deserialize<Library>(File.ReadAllBytes(file));
        if (state?.Entries is null || state.Entries.Any(e => e?.Show?.Title == null || e.Items == null ||
            e.Items.Any(x => x?.Source == null))) throw new JsonException("媒体库格式无效。");
        return state;
    }

    public void Save(Library state)
    {
        Directory.CreateDirectory(root);
        string temp = path + ".tmp";
        using (var output = File.Create(temp)) JsonSerializer.Serialize(output, state);
        if (File.Exists(path)) File.Replace(temp, path, path + ".bak");
        else File.Move(temp, path);
    }
}
