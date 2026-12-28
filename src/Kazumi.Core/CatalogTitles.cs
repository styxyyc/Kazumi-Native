using System.Globalization;
using System.Text;
using System.Text.Json;

namespace Kazumi.Core;

public sealed partial class Catalog
{
    public const string LocalTitlesKey = "public-titles";
    private readonly SemaphoreSlim titleRead = new(1, 1);
    private const int TitleLimit = 16 * 1024 * 1024;
    private static readonly HttpClient TitlesClient = NewTitlesClient(true), DirectTitles = NewTitlesClient(false);
    private static HttpClient NewTitlesClient(bool useProxy) => new(new SocketsHttpHandler
    {
        AllowAutoRedirect = false, UseCookies = false, UseProxy = useProxy,
        AutomaticDecompression = System.Net.DecompressionMethods.All,
        ConnectTimeout = TimeSpan.FromSeconds(4), PooledConnectionLifetime = TimeSpan.FromMinutes(5)
    }) { MaxResponseContentBufferSize = TitleLimit, Timeout = TimeSpan.FromSeconds(9) };

    // Never include search terms in a CDN URL. Only public titles, dates and validated
    // numeric Bangumi IDs survive parsing. Ignore external links and streaming sites.
    internal sealed record TitleInfo(int Id, string Title, string Original, string Date, string[] Aliases);

    internal static List<TitleInfo> ExtractTitles(byte[] input, CancellationToken ct)
    {
        using var doc = JsonDocument.Parse(input);
        var rows = Field(doc.RootElement, "items");
        if (rows.ValueKind != JsonValueKind.Array || rows.GetArrayLength() > 60000) throw new JsonException();
        var titles = new List<TitleInfo>();
        var seen = new HashSet<int>();
        foreach (var row in rows.EnumerateArray())
        {
            ct.ThrowIfCancellationRequested();
            var sites = Field(row, "sites");
            if (sites.ValueKind != JsonValueKind.Array || Field(row, "nsfw").ValueKind == JsonValueKind.True ||
                Text(row, "type") is not ("tv" or "web" or "movie" or "ova")) continue;
            string id = sites.EnumerateArray().Where(item => Text(item, "site") == "bangumi")
                .Select(item => Text(item,"id")).FirstOrDefault() ?? "";
            string original = Text(row, "title");
            if (!int.TryParse(id, NumberStyles.None, CultureInfo.InvariantCulture, out int number) ||
                number is < 1 or > 999999999 || original.Length is < 1 or > 300 || !seen.Add(number)) continue;
            var translation = Field(row, "titleTranslate");
            var aliases = new List<string>();
            foreach (string lang in new[] { "zh-Hans", "zh-Hant", "en" })
            {
                var values = Field(translation, lang);
                if (values.ValueKind == JsonValueKind.Array)
                    aliases.AddRange(values.EnumerateArray().Take(6).Where(x => x.ValueKind == JsonValueKind.String)
                        .Select(x => x.GetString()!.Trim()).Where(x => x.Length is > 0 and <= 300 && !x.Any(char.IsControl)));
            }
            string date = Text(row, "begin");
            titles.Add(new(number, aliases.FirstOrDefault() ?? original, original, date.Length >= 10 ? date[..10] : "", [..aliases]));
        }
        return titles;
    }

    private async Task<List<TitleInfo>> TitlesAsync(CancellationToken ct)
    {
        string path = Path.Combine(cacheRoot, "bangumi", LocalTitlesKey + ".json");
        await titleRead.WaitAsync(ct).ConfigureAwait(false);
        try
        {
            List<TitleInfo>? cached = null;
            try
            {
                if (File.Exists(path) && new FileInfo(path).Length is > 0 and <= TitleLimit)
                {
                    var bytes = await File.ReadAllBytesAsync(path, ct).ConfigureAwait(false);
                    var data = JsonSerializer.Deserialize<List<TitleInfo>>(bytes);
                    if (data is { Count: > 0 } && data.All(x => x is { Id: > 0, Title: not null,
                        Original: not null, Date: not null, Aliases: not null } && x.Aliases.All(a => a != null))) cached = data;
                    if (cached != null && DateTime.UtcNow - File.GetLastWriteTimeUtc(path) < TimeSpan.FromDays(7))
                        return cached;
                }
            }
            catch (Exception ex) when (ex is IOException or UnauthorizedAccessException or JsonException) { }
            foreach (var address in new[] {
                "https://cdn.jsdelivr.net/gh/bangumi-data/bangumi-data@master/dist/data.json",
                "https://raw.githubusercontent.com/bangumi-data/bangumi-data/master/dist/data.json" })
            {
                ct.ThrowIfCancellationRequested();
                if (!CatalogNetwork.Automatic) break;
                try
                {
                    using var request = new HttpRequestMessage(HttpMethod.Get, address);
                    request.Headers.UserAgent.ParseAdd(BuildInfo.UserAgent);
                    using var response = await CatalogNetwork.SendAsync(CatalogNetwork.DirectPublicHttp ? DirectTitles : TitlesClient, request, PublicRequest.Catalog, ct).ConfigureAwait(false);
                    response.EnsureSuccessStatusCode();
                    var data = await response.Content.ReadAsByteArrayAsync(ct).ConfigureAwait(false);
                    var titles = ExtractTitles(data, ct);
                    if (titles.Count < 1000) continue;
                    await SaveAsync(path, JsonSerializer.SerializeToUtf8Bytes(titles), ct).ConfigureAwait(false);
                    return titles;
                }
                catch (Exception e) when (e is IOException or HttpRequestException or JsonException or OperationCanceledException)
                { ct.ThrowIfCancellationRequested(); }
            }
            return cached ?? throw new HttpRequestException("暂时无法取得备用片名索引。");
        }
        finally { titleRead.Release(); }
    }

    private async Task<CatalogPage> TitleSearchAsync(string word, int? year, int offset, int limit, CancellationToken ct)
    {
        var titles = await TitlesAsync(ct).ConfigureAwait(false);
        return MatchTitles(titles, word, year, offset, limit, ct);
    }

    internal static CatalogPage MatchTitles(IEnumerable<TitleInfo> titles, string word, int? year, int offset,
        int limit, CancellationToken ct)
    {
        static string Normalize(string s) => string.Concat(s.Normalize(NormalizationForm.FormKC)
            .Where(char.IsLetterOrDigit)).ToUpperInvariant();
        var key = Normalize(word);
        if (key.Length == 0) return new([], Limited: true, CacheKey: LocalTitlesKey);
        int Match(string s)
        {
            var name = Normalize(s);
            return name == key ? 0 : name.StartsWith(key, StringComparison.Ordinal) ? 1 : name.Contains(key, StringComparison.Ordinal) ? 2 : 3;
        }
        var candidates = new List<(int Score,TitleInfo Title)>();
        foreach (var item in titles)
        {
            ct.ThrowIfCancellationRequested();
            if (year != null && !item.Date.StartsWith(year.Value.ToString(CultureInfo.InvariantCulture), StringComparison.Ordinal)) continue;
            int score = item.Aliases.Append(item.Original).Min(Match);
            if (score < 3) candidates.Add((score, item));
        }
        var page = candidates.OrderBy(x => x.Score).ThenByDescending(x => x.Title.Date)
            .Skip(offset).Take(limit).Select(x => x.Title)
            .Select(x => new Show(x.Id, x.Title, x.Original, $"https://api.bgm.tv/v0/subjects/{x.Id}/image?type=large", Date:x.Date))
            .ToList();
        return new(page, offset + page.Count < candidates.Count ? offset + page.Count : null, true, LocalTitlesKey);
    }
}
