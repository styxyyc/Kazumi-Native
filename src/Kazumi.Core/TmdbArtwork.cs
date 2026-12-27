using System.Globalization;
using System.Net;
using System.Net.Http.Headers;
using System.Text;
using System.Text.Json;

namespace Kazumi.Core;

public sealed partial class Library
{
    public bool TmdbEnabled { get; set; }
    // Public Bangumi ID => manual series link. No tokens or image URLs in portable data.
    public Dictionary<int, TmdbSeason> TmdbLinks { get; set => field = value ?? []; } = [];
}

public sealed record TmdbSeason(int Series, int Season = 1, int Offset = 0)
{
    public bool IsValid() => Series is >= 1 and <= 999999999 && Season is >= 0 and <= 9999 &&
        Offset is >= -5000 and <= 5000;
}

public sealed record SeasonStills(TmdbSeason Source, IReadOnlyDictionary<int, string> Images);

/// <summary>Only public catalogue titles, years and numeric IDs are sent to TMDB.</summary>
public sealed class TmdbArtwork
{
    // A matched local work may have a private display name. Only its original public title is eligible.
    public static Show PublicTitle(Entry entry) => entry.Private
        ? entry.Show with { Title = entry.Show.Original } : entry.Show;

    private static readonly HttpClient Client = new(new SocketsHttpHandler
    {
        AutomaticDecompression = DecompressionMethods.All, AllowAutoRedirect = false,
        PooledConnectionLifetime = TimeSpan.FromMinutes(10), UseCookies = false
    }) { Timeout = TimeSpan.FromSeconds(8), MaxResponseContentBufferSize = 5 * 1024 * 1024 };

    private readonly HttpClient http;
    private readonly string token;

    public TmdbArtwork(string token) : this(token, Client) { }

    internal TmdbArtwork(string token, HttpClient http)
    {
        if (string.IsNullOrEmpty(token) || token.Length > 1280 ||
            token.Any(c => !char.IsAsciiLetterOrDigit(c) && c is not ('.' or '_' or '-')))
            throw new ArgumentException("请输入有效的 TMDB API 读取令牌。", nameof(token));
        this.token = token;
        this.http = http;
    }

    private async Task<JsonElement> GetAsync(string path, CancellationToken ct)
    {
        ct.ThrowIfCancellationRequested();
        using var request = new HttpRequestMessage(HttpMethod.Get, "https://api.themoviedb.org/3/" + path);
        request.Headers.Authorization = new AuthenticationHeaderValue("Bearer", token);
        request.Headers.Accept.ParseAdd("application/json");
        request.Headers.UserAgent.ParseAdd(BuildInfo.UserAgent);
        using var response = await http.SendAsync(request, ct).ConfigureAwait(false);
        response.EnsureSuccessStatusCode();
        var bytes = await response.Content.ReadAsByteArrayAsync(ct).ConfigureAwait(false);
        using var result = JsonDocument.Parse(bytes);
        if (result.RootElement.ValueKind != JsonValueKind.Object) throw new JsonException();
        return result.RootElement.Clone();
    }

    public async Task VerifyAsync(CancellationToken ct = default)
    {
        var body = await GetAsync("authentication", ct).ConfigureAwait(false);
        if (Field(body, "success").ValueKind != JsonValueKind.True)
            throw new InvalidDataException("读取令牌验证失败。");
    }

    private static JsonElement Field(JsonElement item, string key) =>
        item.ValueKind == JsonValueKind.Object && item.TryGetProperty(key, out var value) ? value : default;

    private static string Text(JsonElement item, string key) =>
        Field(item, key) is { ValueKind: JsonValueKind.String } text ? text.GetString()!.Trim() : "";

    private static int Number(JsonElement value) =>
        value.ValueKind == JsonValueKind.Number && value.TryGetInt32(out int n) ? n : -1;

    private static string Normalize(string title) =>
        new(title.Normalize(NormalizationForm.FormKC).ToUpperInvariant()
            .Where(c => !char.IsWhiteSpace(c) && !char.IsPunctuation(c)).ToArray());

    private static string Year(Show show) => show.Date is { Length: >= 4 } &&
        int.TryParse(show.Date.AsSpan(0, 4), NumberStyles.None, CultureInfo.InvariantCulture, out int year) &&
        year >= 1000 ? show.Date[..4] : "";

    internal static TmdbSeason? Match(Show show, JsonElement results)
    {
        var year = Year(show);
        if (show.Id <= 0 || year.Length == 0 || results.ValueKind != JsonValueKind.Array) return null;
        var titles = new HashSet<string> { Normalize(show.Title), Normalize(show.Original) };
        titles.Remove("");
        var ids = new HashSet<int>();
        foreach (var row in results.EnumerateArray())
        {
            int id = Number(Field(row, "id"));
            if (id is < 1 or > 999999999 || Field(row, "adult").ValueKind == JsonValueKind.True ||
                !Text(row, "first_air_date").StartsWith(year + "-", StringComparison.Ordinal) ||
                Field(row, "genre_ids") is not { ValueKind: JsonValueKind.Array } genres ||
                !genres.EnumerateArray().Any(x => Number(x) == 16)) continue;
            if (titles.Contains(Normalize(Text(row, "name"))) || titles.Contains(Normalize(Text(row, "original_name"))))
                ids.Add(id);
        }
        return ids.Count == 1 ? new(ids.Single()) : null;
    }

    private static string? Still(string path)
    {
        if (path.Length is < 6 or >= 150 || path[0] != '/') return null;
        int dot = path.IndexOf('.');
        if (dot < 2 || path[dot..] is not (".jpg" or ".png" or ".webp") ||
            path[1..dot].Any(c => !char.IsAsciiLetterOrDigit(c) && c is not ('_' or '-'))) return null;
        return "https://image.tmdb.org/t/p/w300" + path;
    }

    public async Task<SeasonStills?> StillsAsync(Show show, TmdbSeason? link = null, CancellationToken ct = default)
    {
        ct.ThrowIfCancellationRequested();
        if (show.Id <= 0) return null;
        if (link == null)
        {
            string title = string.IsNullOrWhiteSpace(show.Original) ? show.Title : show.Original;
            string year = Year(show);
            if (year.Length == 0 || title.Length is 0 or > 180 || show.Tags?.Any(
                    x => x is "剧场版" or "电影" or "Movie") == true) return null;
            var response = await GetAsync($"search/tv?query={Uri.EscapeDataString(title)}&language=zh-CN" +
                $"&include_adult=false&first_air_date_year={year}", ct).ConfigureAwait(false);
            if (Field(response, "results") is not { ValueKind: JsonValueKind.Array } rows) throw new JsonException();
            link = Match(show, rows);
            if (link == null) return null;
        }

        if (!link.IsValid()) throw new InvalidDataException("请核对剧集 ID、季号和集数偏移。");
        var season = await GetAsync($"tv/{link.Series}/season/{link.Season}?language=zh-CN", ct).ConfigureAwait(false);
        if (Number(Field(season, "season_number")) != link.Season ||
            Field(season, "episodes") is not { ValueKind: JsonValueKind.Array } episodes) throw new JsonException();
        var images = new Dictionary<int, string>();
        foreach (var item in episodes.EnumerateArray())
        {
            int n = Number(Field(item, "episode_number"));
            if (n is < 1 or > 100000 || n <= link.Offset || Still(Text(item, "still_path")) is not { } url) continue;
            images.TryAdd(n - link.Offset, url);
        }
        ct.ThrowIfCancellationRequested();
        return new(link, images);
    }
}
