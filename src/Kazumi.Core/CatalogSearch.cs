using System.Globalization;
using System.Net.Http.Json;
using System.Security.Cryptography;
using System.Text;
using System.Text.Json;

namespace Kazumi.Core;

public sealed record CatalogPage(List<Show> Items, int? Next = null, bool Limited = false, string CacheKey = "");

public sealed partial class Catalog
{
    public async Task<CatalogPage> SearchPageAsync(SearchFilters query, int offset = 0, int limit = 24,
        CancellationToken ct = default)
    {
        ct.ThrowIfCancellationRequested();
        if (offset is < 0 or > 1_000_000 || limit is < 1 or > 100)
            throw new ArgumentOutOfRangeException(nameof(offset));
        var word = query.Keyword.Trim();
        if (word.Length > 180 || word.Any(char.IsControl) || query.Year is < 1900 or > 9998)
            throw new ArgumentException("请输入有效的片名和年份。");
        var start = query.Year is int year ? new DateOnly(year, 1, 1) : (DateOnly?)null;
        var key = "search-" + QueryHash(word) + "-" + Convert.ToHexString(SHA256.HashData(Encoding.UTF8.GetBytes(
            JsonSerializer.Serialize(new { word, query.Tag, query.Year, query.Order, offset, limit }))));
        var request = FilteredRequest(word, query.Tag, query.Order, start, start?.AddYears(1), offset, limit);
        try
        {
            return await ReadAsync(key, TimeSpan.FromHours(1), request,
                root => ParseSearchPage(root, offset, limit, key), ct).ConfigureAwait(false);
        }
        catch (HttpRequestException) when (transport == null && CatalogNetwork.Automatic && word.Length > 0 &&
             query.Order == SearchOrder.Match && query.Tag == null)
        {
            ct.ThrowIfCancellationRequested();
            return await TitleSearchAsync(word, query.Year, offset, limit, ct).ConfigureAwait(false);
        }
        catch (HttpRequestException ex) when (word.Length > 0 && word is not ("." or "..")
            && query.Order == SearchOrder.Match && query.Tag == null && query.Year == null
            && Temporary(ex))
        {
            ct.ThrowIfCancellationRequested();
            limit = Math.Min(limit, 25);
            var fallback = new HttpRequestMessage(HttpMethod.Get,
                $"search/subject/{Uri.EscapeDataString(word)}?type=2&responseGroup=large&start={offset}&max_results={limit}");
            fallback.Headers.CacheControl = new() { NoStore = true };
            return await ReadAsync(key + "-legacy", TimeSpan.FromHours(1), fallback,
                root => ParseSearchPage(root, offset, limit, key + "-legacy", legacy: true), ct).ConfigureAwait(false);
        }
    }

    private static string QueryHash(string keyword) =>
        Convert.ToHexString(SHA256.HashData(Encoding.UTF8.GetBytes(keyword.Trim())));

    /// <summary>Remove the query's pages across filters, including the single-page v0.3 cache.
    /// A null query selects all search caches, never unrelated Bangumi responses.</summary>
    public int ClearSearchCache(string? keyword = null)
    {
        var root = Path.GetFullPath(Path.Combine(cacheRoot, "bangumi"));
        if (!Directory.Exists(root)) return 0;
        if (File.GetAttributes(root).HasFlag(FileAttributes.ReparsePoint))
            throw new IOException("无法安全清理已重定向的缓存目录。");
        var expected = keyword == null ? null : QueryHash(keyword);
        int removed = 0;
        foreach (var file in Directory.EnumerateFiles(root, "search-*.json", SearchOption.TopDirectoryOnly))
        {
            string[] parts = Path.GetFileNameWithoutExtension(file).Split('-');
            if (parts.Length is < 2 or > 4 || parts[0] != "search" ||
                parts[1].Length != 64 || !parts[1].All(char.IsAsciiHexDigit) ||
                expected != null && parts[1] != expected ||
                parts.Length > 2 && (parts[2].Length != 64 || !parts[2].All(char.IsAsciiHexDigit)) ||
                parts.Length == 4 && parts[3] != "legacy" ||
                File.GetAttributes(file).HasFlag(FileAttributes.ReparsePoint)) continue;
            File.Delete(file);
            removed++;
        }
        return removed;
    }

    internal static HttpRequestMessage FilteredRequest(string keyword, string? tag, SearchOrder order,
        DateOnly? begin, DateOnly? end, int offset, int limit)
    {
        var filter = new Dictionary<string, object> { ["type"] = new[] { 2 }, ["nsfw"] = false };
        if (!string.IsNullOrWhiteSpace(tag)) filter["tag"] = new[] { tag.Trim() };
        if (begin.HasValue && end.HasValue)
            filter["air_date"] = new[] { ">=" + Iso(begin.Value), "<" + Iso(end.Value) };
        return new(HttpMethod.Post, $"v0/search/subjects?offset={offset}&limit={limit}")
        {
            Content = JsonContent.Create(new { keyword, sort = order.ToString().ToLowerInvariant(), filter })
        };
    }

    internal static CatalogPage ParseSearchPage(JsonElement root, int offset, int limit, string key, bool legacy = false)
    {
        var data = Field(root, legacy ? "list" : "data");
        var total = Field(root, legacy ? "results" : "total");
        var count = total.ValueKind == JsonValueKind.Number && total.TryGetInt32(out var n) ? n : -1;
        if (legacy && count == 0 && data.ValueKind != JsonValueKind.Array) return new([], CacheKey: key);
        if (data.ValueKind != JsonValueKind.Array) throw new JsonException("缺少搜索结果列表。");
        var raw = data.GetArrayLength();
        int next = offset + raw;
        bool more = raw > 0 && next <= 1_000_000 && (count >= 0 ? next < count : raw == limit);
        // API offsets count all entries, including duplicates and titles hidden by the local filter.
        var shows = data.EnumerateArray().Take(limit).Select(ReadShow).OfType<Show>().DistinctBy(s => s.Id).ToList();
        return new(shows, more ? next : null, CacheKey: key);
    }

    private static bool Temporary(HttpRequestException error) =>
        (int?)error.StatusCode is 502 or 503 or 504 || error.InnerException is OperationCanceledException;

    private static string Iso(DateOnly date) => date.ToString("yyyy-MM-dd", CultureInfo.InvariantCulture);

    public async Task<CatalogPage> SeasonAsync(int year, int quarter, CancellationToken ct = default)
    {
        if (quarter is < 1 or > 4 || year is < 1900 or > 9998)
            throw new ArgumentOutOfRangeException(nameof(quarter));
        var start = new DateOnly(year, (quarter - 1) * 3 + 1, 1);
        var key = $"season-{year}-{quarter}";
        try
        {
            var page = await ReadAsync(key, TimeSpan.FromHours(4),
                FilteredRequest("", null, SearchOrder.Heat, start, start.AddMonths(3), 0, 100),
                root => Field(root, "1").ValueKind == JsonValueKind.Array
                    ? new CatalogPage(SeasonMatches(ReadCalendar(root).Values.SelectMany(x => x), start), CacheKey: key)
                    : ParseSearchPage(root, 0, 100, key), ct).ConfigureAwait(false);
            if (page.Items.Count != 0) return page;
        }
        catch (HttpRequestException) { ct.ThrowIfCancellationRequested(); }

        async Task<List<Show>> Month(int month)
        {
            try
            {
                return await ReadAsync($"season-month-{year}-{month}", TimeSpan.FromHours(6),
                    new(HttpMethod.Get, $"v0/subjects?type=2&sort=rank&year={year}&month={month}&limit=50"),
                    root => ReadShows(root.GetProperty("data")), ct).ConfigureAwait(false);
            }
            catch (HttpRequestException) { ct.ThrowIfCancellationRequested(); return []; }
        }

        var months = await Task.WhenAll(Enumerable.Range(start.Month, 3).Select(Month)).ConfigureAwait(false);
        ct.ThrowIfCancellationRequested();
        var fallback = SeasonMatches(months.SelectMany(x => x), start);
        var today = DateOnly.FromDateTime(DateTime.Today);
        if (fallback.Count == 0 && today >= start && today < start.AddMonths(3))
        {
            var week = await CalendarAsync(ct).ConfigureAwait(false);
            fallback = SeasonMatches(week.Values.SelectMany(x => x), start);
        }
        if (fallback.Count == 0) throw new HttpRequestException("暂时无法获取这一季度的作品。");
        return new(fallback, Limited: true, CacheKey: key);
    }

    internal static List<Show> SeasonMatches(IEnumerable<Show> items, DateOnly start)
    {
        string lower = Iso(start), upper = Iso(start.AddMonths(3));
        return items.Where(s => string.CompareOrdinal(s.Date, lower) >= 0 && string.CompareOrdinal(s.Date, upper) < 0)
            .DistinctBy(s => s.Id).OrderByDescending(s => s.Votes).ThenByDescending(s => s.Id).Take(100).ToList();
    }
}
