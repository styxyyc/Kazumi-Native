using System.Collections.Concurrent;
using System.Net;
using System.Net.Http.Json;
using System.Security.Cryptography;
using System.Text;
using System.Text.Json;

namespace Kazumi.Core;

/// <summary>Public Bangumi metadata only. No file names or playback state are sent.</summary>
public sealed partial class Catalog(string cacheRoot)
{
    private static readonly HttpClient Client = CreateCatalogClient(true), DirectClient = CreateCatalogClient(false);
    private static HttpClient CreateCatalogClient(bool useProxy) => new(new SocketsHttpHandler
    {
        AutomaticDecompression = DecompressionMethods.All, AllowAutoRedirect = false,
        PooledConnectionLifetime = TimeSpan.FromMinutes(10),
        UseCookies = false, UseProxy = useProxy
    })
    {
        BaseAddress = new Uri("https://api.bgm.tv/"),
        Timeout = TimeSpan.FromSeconds(10),
        MaxResponseContentBufferSize = 8 * 1024 * 1024
    };

    static Catalog()
    {
        Client.DefaultRequestHeaders.UserAgent.ParseAdd(BuildInfo.UserAgent);
        DirectClient.DefaultRequestHeaders.UserAgent.ParseAdd(BuildInfo.UserAgent);
    }

    private readonly AsyncLocal<int> forceDepth = new();
    private readonly ConcurrentDictionary<string, byte> staleKeys = new();
    private readonly HttpClient? transport;
    internal Catalog(string cacheRoot, HttpClient transport) : this(cacheRoot) { this.transport = transport; }
    public bool IsStale(string key) => staleKeys.ContainsKey(key);

    // Scope only the requests started by the refresh action, including their asynchronous continuations.
    public IDisposable RefreshScope()
    {
        forceDepth.Value++;
        return new Scope(forceDepth);
    }

    private sealed class Scope(AsyncLocal<int> depth) : IDisposable
    {
        private bool disposed;
        public void Dispose()
        {
            if (!disposed) depth.Value = Math.Max(0, depth.Value - 1);
            disposed = true;
        }
    }

    public Task<List<Show>> RankingAsync(CancellationToken ct = default) =>
        ReadAsync("ranking", TimeSpan.FromHours(12), SearchRequest("", "rank"),
            root => ReadShows(root.GetProperty("data")), ct);

    public async Task<List<Show>> SearchAsync(string keyword, CancellationToken ct = default)
    {
        ct.ThrowIfCancellationRequested();
        keyword = keyword.Trim();
        if (keyword.Length == 0) return [];
        var key = Convert.ToHexString(SHA256.HashData(Encoding.UTF8.GetBytes(keyword)));
        try
        {
            return await ReadAsync($"search-{key}", TimeSpan.FromHours(1), SearchRequest(keyword, "match"),
                root => ReadShows(root.GetProperty("data")), ct).ConfigureAwait(false);
        }
        catch (HttpRequestException) when (transport == null && CatalogNetwork.Automatic)
        {
            return (await TitleSearchAsync(keyword, null, 0, 20, ct).ConfigureAwait(false)).Items;
        }
    }

    public Task<List<Show>> PopularAsync(CancellationToken ct = default) =>
        ReadAsync("popular", TimeSpan.FromHours(12), SearchRequest("", "heat"),
            root => ReadShows(root.GetProperty("data")), ct);

    public Task<Dictionary<int, List<Show>>> CalendarAsync(CancellationToken ct = default) =>
        ReadAsync("calendar", TimeSpan.FromHours(3), new(HttpMethod.Get, "calendar"), ReadCalendar, ct);

    public Task<Show> DetailAsync(int subjectId, CancellationToken ct = default)
    {
        ArgumentOutOfRangeException.ThrowIfNegativeOrZero(subjectId);
        return ReadAsync($"subject-{subjectId}", TimeSpan.FromHours(6),
            new(HttpMethod.Get, $"v0/subjects/{subjectId}"),
            root => ReadShow(root) is { } show && show.Id == subjectId ? show : throw new JsonException(), ct);
    }

    private static HttpRequestMessage SearchRequest(string keyword, string sort) =>
        new(HttpMethod.Post, "v0/search/subjects?limit=20")
        {
            Content = JsonContent.Create(new { keyword, sort, filter = new { type = new[] { 2 }, nsfw = false } })
        };

    private static Dictionary<int, List<Show>> ReadCalendar(JsonElement root)
    {
        var days = new Dictionary<int, List<Show>>();
        if (root.ValueKind == JsonValueKind.Object)
        {
            for (int day = 1; day <= 7; day++)
            {
                var rows = root.GetProperty(day.ToString(System.Globalization.CultureInfo.InvariantCulture));
                days[day] = rows.EnumerateArray().Select(row => ReadShow(Field(row, "subject")))
                    .OfType<Show>().DistinctBy(s => s.Id).ToList();
            }
            if (!days.Values.Any(v => v.Count > 0)) throw new JsonException("Empty public calendar.");
            return days;
        }
        foreach (var entry in root.EnumerateArray())
        {
            int day = entry.GetProperty("weekday").GetProperty("id").GetInt32();
            if (day is >= 1 and <= 7) days[day] = ReadShows(entry.GetProperty("items"), sortByFollowing: true);
        }
        if (days.Count != 7) throw new JsonException("Incomplete calendar.");
        return days;
    }

    private static List<Show> ReadShows(JsonElement items, bool sortByFollowing = false)
    {
        IEnumerable<JsonElement> rows = items.EnumerateArray();
        if (sortByFollowing) rows = rows.OrderByDescending(x => Number(Field(x, "collection"), "doing"));
        return rows.Select(ReadShow).OfType<Show>().DistinctBy(s => s.Id).ToList();
    }

    private static Show? ReadShow(JsonElement item)
    {
        int id = Number(item, "id");
        if (id <= 0 || Number(item, "type") != 2 || Field(item, "nsfw").ValueKind == JsonValueKind.True)
            return null;

        string name = Text(item, "name"), title = Text(item, "name_cn");
        if (title.Length == 0) title = Text(item, "nameCN");
        if (title.Length == 0) title = name;
        if (title.Length == 0) return null;

        var images = Field(item, "images");
        string url = Text(images, "large");
        if (url.Length == 0) url = Text(images, "medium");
        if (url.Length == 0) url = Text(item, "image");
        if (url.StartsWith("http://", StringComparison.OrdinalIgnoreCase)) url = "https://" + url[7..];
        if (!Uri.TryCreate(url, UriKind.Absolute, out var uri) || !CatalogNetwork.IsPublicPicture(uri)) url = "";

        var rating = Field(Field(item, "rating"), "score");
        double score = rating.ValueKind == JsonValueKind.Number && rating.TryGetDouble(out double value) && value is > 0 and <= 10
            ? value : 0;
        // The detail endpoint's total_episodes can include specials and trailers.
        int episodes = Number(item, "eps");
        if (episodes <= 0) episodes = Math.Max(0, Number(item, "total_episodes"));
        string date = Text(item, "date");
        if (date.Length == 0) date = Text(item, "air_date");
        var tags = Field(item, "tags");
        string[] names = tags.ValueKind == JsonValueKind.Array
            ? tags.EnumerateArray().Select(tag => Text(tag, "name")).Where(s => s.Length > 0).Distinct().Take(10).ToArray()
            : [];
        if (names.Length == 0 && Field(item, "metaTags") is { ValueKind: JsonValueKind.Array } meta)
            names = meta.EnumerateArray().Where(tag => tag.ValueKind == JsonValueKind.String)
                .Select(tag => tag.GetString()!.Trim()).Where(s => s.Length is > 0 and <= 60).Distinct().Take(10).ToArray();
        return new Show(id, title, name, url, Text(item, "summary"), score, episodes, date, Tags: names,
            Rank: Math.Max(0, Number(Field(item, "rating"), "rank")),
            Votes: Math.Max(0, Number(Field(item, "rating"), "total")), Studio: ReadStudio(item));
    }

    private static JsonElement Field(JsonElement item, string name) =>
        item.ValueKind == JsonValueKind.Object && item.TryGetProperty(name, out var field) ? field : default;

    private static string Text(JsonElement item, string name) =>
        Field(item, name) is { ValueKind: JsonValueKind.String } value ? value.GetString()!.Trim() : "";

    private static int Number(JsonElement item, string name) =>
        Field(item, name) is { ValueKind: JsonValueKind.Number } value && value.TryGetInt32(out var number) ? number : 0;

    // Cache the response, not a second copy of the model schema. Both paths validate the same fields.
    private async Task<T> ReadAsync<T>(string key, TimeSpan lifetime, HttpRequestMessage request,
        Func<JsonElement, T> parse, CancellationToken ct) where T : class
    {
        using var message = request;
        bool force = forceDepth.Value > 0;
        if (force) request.Headers.CacheControl = new() { NoCache = true };
        ct.ThrowIfCancellationRequested();
        string path = Path.Combine(cacheRoot, "bangumi", $"{key}.json");
        T? stale = null;
        try
        {
            if (File.Exists(path) && new FileInfo(path).Length <= 8 * 1024 * 1024)
            {
                var saved = File.GetLastWriteTimeUtc(path);
                var age = DateTime.UtcNow - saved;
                var bytes = await File.ReadAllBytesAsync(path, ct).ConfigureAwait(false);
                stale = Decode(bytes, parse);
                ct.ThrowIfCancellationRequested();
                if (!force && age >= TimeSpan.Zero && age < lifetime && saved.ToLocalTime().Date == DateTime.Today)
                {
                    staleKeys.TryRemove(key, out _);
                    return stale;
                }
            }
        }
        catch (Exception ex) when (ex is IOException or UnauthorizedAccessException or JsonException)
        {
            // Unreadable or malformed entries are cache misses.
        }

        try
        {
            var (bytes, value) = await ReadNetworkAsync(key, message, parse, ct).ConfigureAwait(false);
            await SaveAsync(path, bytes, ct).ConfigureAwait(false);
            ct.ThrowIfCancellationRequested();
            staleKeys.TryRemove(key, out _);
            return value;
        }
        catch (Exception ex) when (ex is HttpRequestException or OperationCanceledException or IOException or JsonException)
        {
            ct.ThrowIfCancellationRequested();
            if (stale != null) { staleKeys[key] = 1; return stale; }
            throw new HttpRequestException("暂时无法获取 Bangumi 资料，请稍后重试。", ex,
                (ex as HttpRequestException)?.StatusCode);
        }
    }

    private static T Decode<T>(byte[] bytes, Func<JsonElement, T> parse)
    {
        using var document = JsonDocument.Parse(bytes);
        try { return parse(document.RootElement); }
        catch (Exception ex) when (ex is InvalidOperationException or KeyNotFoundException or FormatException)
        {
            throw new JsonException("Unexpected Bangumi response.", ex);
        }
    }

    private static async Task SaveAsync(string path, byte[] bytes, CancellationToken ct)
    {
        var temp = $"{path}.{Guid.NewGuid():N}.tmp";
        try
        {
            Directory.CreateDirectory(Path.GetDirectoryName(path)!);
            try
            {
                await File.WriteAllBytesAsync(temp, bytes, ct).ConfigureAwait(false);
                File.Move(temp, path, overwrite: true);
            }
            finally { File.Delete(temp); }
        }
        catch (Exception ex) when (ex is IOException or UnauthorizedAccessException)
        {
            // A read-only or full disk must not prevent browsing.
        }
    }
}
