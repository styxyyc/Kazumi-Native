using System.Globalization;
using System.Text.Json;
using System.Text.Json.Serialization;

namespace Kazumi.Core;

public sealed partial class Entry
{
    // Apple uses random, negative Int64 identifiers. Keep Windows' compact local key for all device data.
    [JsonIgnore(Condition = JsonIgnoreCondition.WhenWritingNull)] public long? PortableId { get; set; }
    [JsonIgnore] public long ExchangeId => Private ? PortableId ?? throw new InvalidDataException("缺少本地作品的备份编号。") : LibraryId;
    [JsonIgnore(Condition = JsonIgnoreCondition.WhenWritingNull)] public string? CatalogFormat { get; set; }
    [JsonIgnore(Condition = JsonIgnoreCondition.WhenWritingNull)] public int? CatalogWeekday { get; set; }
}

public sealed partial class Library
{
    internal static long NewPortableId() => -Random.Shared.NextInt64(1, 9_000_000_000_001);
    internal void InitializePortableIds()
    {
        HashSet<long> allocated = [];
        foreach (var entry in Entries)
        {
            if (!entry.Private) continue;
            if (entry.PortableId is < 0 && allocated.Add(entry.PortableId.Value)) continue;
            long id;
            do id = NewPortableId(); while (!allocated.Add(id));
            entry.PortableId = id;
        }
    }
}

/// <summary>Version 1 of Kazumi Native's MediaLibrary. No local domain object is serialized on the wire.</summary>
public static class LibraryExchange
{
    public const int MaxBytes = 32 << 20;
    private static readonly JsonSerializerOptions Options = new()
    {
        PropertyNamingPolicy = JsonNamingPolicy.CamelCase,
        DefaultIgnoreCondition = JsonIgnoreCondition.WhenWritingNull,
        AllowDuplicateProperties = false,
        MaxDepth = 32
    };

    private sealed record Document(int Version, Dictionary<string, Item> Entries, string[] Groups)
    {
        public string[] Searches => [];
    }
    private sealed record Item(Subject Show, WatchStatus? Shelf, [property: JsonRequired] bool Favorite, string[] Groups,
        Dictionary<string, Mark> Progress, [property: JsonRequired] decimal Updated, [property: JsonRequired] int Intro,
        [property: JsonRequired] int Outro, Association? Match = null)
    {
        // Only empty maps travel between devices. Incoming links, files and unknown fields are ignored.
        public object Links => new();
        public object Files => new();
    }
    private sealed record Subject(long Id, string Title, string Original, string Summary, string Date, string Format,
        string[] Tags, string? Image = null, string? Thumbnail = null, double? Score = null, int? Votes = null,
        int? Rank = null, int? EpisodeCount = null, string? Studio = null, int? Weekday = null);
    private sealed record Mark(int Episode, [property: JsonRequired] decimal Elapsed, [property: JsonRequired] decimal Duration,
        [property: JsonRequired] bool Completed, [property: JsonRequired] decimal Updated);
    private sealed record Association(int SubjectID, string OriginalTitle, int StartingEpisode);
    private static string Key(long number) => number.ToString(CultureInfo.InvariantCulture);
    private static string? Picture(string? value)
    {
        if (string.IsNullOrEmpty(value) || value.Length > 2048 || value.Contains('\\') ||
            !Uri.TryCreate(value, UriKind.Absolute, out var uri) || uri.Scheme != "https" || !uri.IsDefaultPort ||
            uri.UserInfo.Length != 0 || uri.Query.Length != 0 || uri.Fragment.Length != 0) return null;
        string host = uri.IdnHost.ToLowerInvariant();
        return (host == "bgm.tv" || host.EndsWith(".bgm.tv", StringComparison.Ordinal) ||
            host.EndsWith(".bangumi.tv", StringComparison.Ordinal)) && uri.AbsolutePath.StartsWith("/pic/", StringComparison.Ordinal)
            ? uri.AbsoluteUri : null;
    }
    private static decimal Millis(DateTimeOffset when) => (when.UtcTicks - DateTime.UnixEpoch.Ticks) / (decimal)TimeSpan.TicksPerMillisecond;
    private static DateTimeOffset Date(decimal value)
    {
        Require(value >= -62135596800000m && value <= Millis(DateTimeOffset.UtcNow.AddDays(7)));
        return DateTimeOffset.UnixEpoch.AddTicks((long)decimal.Round(value * TimeSpan.TicksPerMillisecond));
    }
    private static void Require(bool valid)
    {
        if (!valid) throw new InvalidDataException("备份中有无效的作品、片单、集号、时间或重复记录。");
    }
    private static string[] Groups(string[]? values)
    {
        if (values == null || values.Length > 10_000 || values.Any(name => !Library.ValidGroup(name))) throw new InvalidDataException("备份中的片单名称或数量无效。");
        return values.Select(n => n.Trim()).Distinct(StringComparer.Ordinal).ToArray();
    }

    public static byte[] Export(Library library, bool catalogOnly = false)
    {
        library.InitializePortableIds();
        var blocked = catalogOnly
            ? library.Entries.Where(e => e.Private).SelectMany(e => e.Groups).ToHashSet(StringComparer.Ordinal)
            : [];
        var items = new Dictionary<string, Item>();
        foreach (var e in library.Entries.Where(x => x.LibraryId != 0 && !(catalogOnly && x.Private)).OrderBy(e => e.ExchangeId))
        {
            var progress = new Dictionary<string, Mark>();
            foreach (var ep in e.Items.Where(x => x.Updated.HasValue).OrderBy(x => x.Number))
            {
                Require(ep.Number is >= 1 and <= 100_000 && ep.Position is >= 0 and < 1_000_000_000_000L &&
                    ep.Duration is >= 0 and < 1_000_000_000_000L);
                Require(progress.TryAdd(Key(ep.Number), new(ep.Number, ep.Position / 1000m, ep.Duration / 1000m,
                    ep.Finished, Millis(ep.Updated!.Value))));
            }
            if (e.Status == WatchStatus.None && !e.Favorite && e.Groups.Count == 0 && progress.Count == 0 &&
                e.IntroSeconds == 0 && e.OutroSeconds == 0) continue;
            var s = e.Show;
            var show = new Subject(e.ExchangeId, s.Title, s.Original, s.Summary, s.Date, e.CatalogFormat ?? "", s.Tags ?? [],
                Picture(s.Image), Picture(s.Banner), s.Rating == 0 ? null : s.Rating, s.Votes == 0 ? null : s.Votes,
                s.Rank == 0 ? null : s.Rank, s.Episodes == 0 ? null : s.Episodes, s.Studio, e.CatalogWeekday);
            var match = e.Personal is { } original ? new Association(s.Id, original.Title, e.CatalogStart) : null;
            var item = new Item(show, e.Status == WatchStatus.None ? null : e.Status, e.Favorite, Groups([.. e.Groups]),
                progress, Millis(e.Modified), e.IntroSeconds, e.OutroSeconds, match);
            Require(items.TryAdd(Key(show.Id), item));
            blocked.ExceptWith(item.Groups);
        }
        var groups = Groups([.. library.Groups.Where(g => !blocked.Contains(g)).Concat(items.Values.SelectMany(x => x.Groups)).Distinct()]);
        var doc = new Document(1, items, groups);
        Validate(doc, catalogOnly);
        using var output = new BoundedBuffer();
        JsonSerializer.Serialize(output, doc, Options);
        return output.ToArray();
    }

    private sealed class BoundedBuffer : MemoryStream
    {
        public override void Write(byte[] buffer, int offset, int count)
        {
            CheckSize(Length + count);
            base.Write(buffer, offset, count);
        }
        public override void Write(ReadOnlySpan<byte> buffer)
        {
            CheckSize(Length + buffer.Length);
            base.Write(buffer);
        }
    }
    private static void CheckSize(long length)
    {
        if (length is <= 0 or > MaxBytes) throw new InvalidDataException("请选择非空、大小不超过 32 MiB 的 Kazumi 备份。");
    }

    public static async Task<byte[]> ReadFileAsync(string path, CancellationToken ct)
    {
        await using var input = new FileStream(path, FileMode.Open, FileAccess.Read, FileShare.Read, 65536, FileOptions.Asynchronous);
        CheckSize(input.Length);
        byte[] data = new byte[(int)input.Length];
        await input.ReadExactlyAsync(data, ct);
        return data;
    }

    public static Library Import(byte[] data, bool catalogOnly = false)
    {
        CheckSize(data.Length);
        try
        {
            var doc = JsonSerializer.Deserialize<Document>(data, Options) ?? throw new JsonException();
            Validate(doc, catalogOnly);
            Library result = new() { Groups = [.. Groups(doc.Groups)] };
            int privateKey = 0;
            foreach (var item in doc.Entries.Values)
            {
                var s = item.Show;
                int key = s.Id < 0 ? --privateKey : (int)s.Id;
                var show = new Show(item.Match?.SubjectID ?? key, s.Title, s.Original, Picture(s.Image) ?? "", s.Summary,
                    s.Score ?? 0, s.EpisodeCount ?? 0, s.Date, Picture(s.Thumbnail) ?? "", s.Tags, s.Rank ?? 0, s.Votes ?? 0, s.Studio ?? "");
                var e = new Entry(show)
                {
                    PortableId = s.Id < 0 ? s.Id : null, CatalogFormat = s.Format, CatalogWeekday = s.Weekday,
                    Personal = item.Match is { } match ? new Show(key, match.OriginalTitle) : null,
                    CatalogStart = item.Match?.StartingEpisode ?? 1, Groups = [.. Groups(item.Groups)],
                    Status = item.Shelf ?? WatchStatus.None, Favorite = item.Favorite,
                    IntroSeconds = item.Intro, OutroSeconds = item.Outro, Modified = Date(item.Updated)
                };
                foreach (var mark in item.Progress.Values.OrderBy(x => x.Episode))
                {
                    var ep = new Episode(mark.Episode, $"第 {mark.Episode} 集", "")
                    {
                        Position = (long)decimal.Round(mark.Elapsed * 1000),
                        Duration = (long)decimal.Round(mark.Duration * 1000),
                        Finished = mark.Completed, Updated = Date(mark.Updated)
                    };
                    if (ep.Duration != 0) ep.Position = Math.Min(ep.Position, ep.Duration);
                    e.Items.Add(ep);
                }
                UpdateLast(e);
                e.Describe();
                if (e.KeepInLibrary) result.Entries.Add(e);
            }
            result.NormalizeLayout();
            Require(result.Groups.Count <= 10_000);
            return result;
        }
        catch (Exception ex) when (ex is JsonException or ArgumentException or OverflowException or FormatException)
        { throw new InvalidDataException("无法读取备份，请选择从 Kazumi 导出的 JSON 文件。", ex); }
    }

    internal static void UpdateLast(Entry e)
    {
        var last = e.Items.Where(ep => ep.Updated.HasValue).MaxBy(ep => ep.Updated);
        if (last == null) return;
        e.LastNumber = last.Number;
        e.Watched = last.Updated;
    }

    private static void Validate(Document doc, bool catalogOnly)
    {
        if (doc.Version != 1) throw new InvalidDataException("备份版本不兼容。仅支持 Kazumi 媒体库 v1。");
        Groups(doc.Groups);
        if (doc.Entries == null || doc.Entries.Count > 50_000) throw new InvalidDataException("备份缺少作品记录或条目过多。");
        foreach (var (key, item) in doc.Entries)
        {
            if (item?.Show is not { } s || item.Progress == null) throw new InvalidDataException("作品资料或观看进度缺失。");
            if (catalogOnly && s.Id < 0) throw new InvalidDataException("远端备份含有个人作品。请改用文件导入，WebDAV 只同步公开条目。");
            Require(s.Id is not 0 and <= int.MaxValue && key == Key(s.Id) &&
                !string.IsNullOrWhiteSpace(s.Title) && s.Title.Length <= 1000 && !s.Title.Any(char.IsControl) &&
                s.Original is { Length: <= 4096 } && s.Summary is { Length: <= 262144 } &&
                s.Date is { Length: <= 256 } && s.Format is { Length: <= 1024 } &&
                s.Tags is { Length: <= 10000 } && s.Tags.All(x => x is { Length: <= 2048 }) &&
                s.EpisodeCount is null or >= 0 and <= 100_000 && s.Score is null or >= 0 and <= 10 &&
                s.Votes is not < 0 && s.Rank is not < 0 &&
                item.Shelf is null or >= WatchStatus.Wish and <= WatchStatus.Dropped &&
                item.Intro is >= 0 and <= 3600 && item.Outro is >= 0 and <= 3600);
            if (item.Match is { } match)
                Require(s.Id < 0 && match.SubjectID > 0 && match.StartingEpisode is >= 1 and <= 100_000 &&
                    !string.IsNullOrWhiteSpace(match.OriginalTitle) && match.OriginalTitle.Length <= 1000 &&
                    !match.OriginalTitle.Any(char.IsControl));
            Date(item.Updated);
            Groups(item.Groups);
            foreach (var (text, mark) in item.Progress)
            {
                if (mark == null) throw new InvalidDataException("备份中的播放进度不完整。");
                Require(mark.Episode is >= 1 and <= 100_000 && text == Key(mark.Episode) &&
                    mark.Elapsed is >= 0 and < 1_000_000_000 && mark.Duration is >= 0 and < 1_000_000_000);
                Date(mark.Updated);
            }
        }
    }
}
