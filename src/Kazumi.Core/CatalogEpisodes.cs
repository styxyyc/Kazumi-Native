using System.Globalization;
using System.Net;
using System.Text.Json;

namespace Kazumi.Core;

/// <summary>Number is the season-relative key for progress and bindings. Ordinal is the published label.</summary>
public sealed record CatalogEpisode(int Number, string Ordinal, string Title = "", string Synopsis = "",
    string AirDate = "", int Seconds = 0, int Id = 0)
{
    public bool HasAlternateNumber => Ordinal != Number.ToString(CultureInfo.InvariantCulture);
    public bool LocalMapping { get; init; }
    public string Label => $"第 {Ordinal} 集";
    public string FullLabel => HasAlternateNumber ?
        $"{Label}  ·  {(LocalMapping ? "本地" : "本季")}第 {Number} 集" : Label;

    // A directory is a view. Browsing, refreshing or losing the network must not create library entries.
    public static List<CatalogEpisode> DirectoryFor(Entry entry, IReadOnlyList<CatalogEpisode> published)
    {
        var rows = new Dictionary<int, CatalogEpisode>();
        if (entry.Private && entry.Show.Id > 0)
        {
            var available = entry.Items.Select(ep => ep.Number).ToHashSet();
            foreach (var ep in published)
            {
                int number = ep.Number - entry.CatalogStart + 1;
                if (available.Contains(number)) rows.TryAdd(number, ep with { Number = number, LocalMapping = true });
            }
        }
        else if (entry.Show.Id > 0)
        {
            foreach (var ep in published) rows.TryAdd(ep.Number, ep);
            if (entry.Show.Episodes is > 0 and <= 5000)
                for (int n = 1; n <= entry.Show.Episodes; n++)
                    if (!rows.ContainsKey(n)) rows[n] = new(n, n.ToString(CultureInfo.InvariantCulture));
        }
        foreach (var item in entry.Items)
        {
            if (rows.TryGetValue(item.Number, out var ep))
            {
                if (ep.Title.Length == 0) rows[item.Number] = ep with { Title = item.Name };
            }
            else rows[item.Number] = new(item.Number, item.Number.ToString(CultureInfo.InvariantCulture), item.Name);
        }
        return rows.Values.OrderBy(row => row.Number).ToList();
    }
}

public sealed partial class Catalog
{
    private const int EpisodeLimit = 5000;
    private static readonly TimeSpan EpisodeLifetime = TimeSpan.FromHours(6);

    public async Task<List<CatalogEpisode>> EpisodesAsync(int subjectId, CancellationToken ct = default)
    {
        ArgumentOutOfRangeException.ThrowIfNegativeOrZero(subjectId);
        try
        {
            return await ReadEpisodesAsync((offset, token) =>
                ReadAsync($"episodes-{subjectId}-{offset}", EpisodeLifetime,
                    new(HttpMethod.Get, $"v0/episodes?subject_id={subjectId}&type=0&limit=100&offset={offset}"),
                    root => ParsePage(root, subjectId), token), ct).ConfigureAwait(false);
        }
        catch (HttpRequestException ex) when (ex.StatusCode is HttpStatusCode.BadGateway or
                   HttpStatusCode.ServiceUnavailable or HttpStatusCode.GatewayTimeout || ex.InnerException is OperationCanceledException)
        {
            ct.ThrowIfCancellationRequested();
            var page = await ReadAsync($"episodes-{subjectId}-legacy", EpisodeLifetime,
                new(HttpMethod.Get, $"subject/{subjectId}/ep"), root => ParsePage(root, subjectId, legacy: true), ct)
                .ConfigureAwait(false);
            return Numbered(page.Rows.DistinctBy(ep => ep.Id));
        }
    }

    internal sealed record EpisodePage(int Count, int Total, List<CatalogEpisode> Rows);

    internal static EpisodePage ParsePage(JsonElement root, int subjectId, bool legacy = false)
    {
        if (legacy && Number(root, "id") != subjectId) throw new JsonException();
        var array = Field(root, legacy ? "eps" : "data");
        if (array.ValueKind != JsonValueKind.Array) throw new JsonException();
        var rows = new List<CatalogEpisode>();
        foreach (var item in array.EnumerateArray().Take(EpisodeLimit))
        {
            int id = Number(item, "id");
            if (id <= 0 || Field(item, "type") is not { ValueKind: JsonValueKind.Number } type ||
                !type.TryGetInt32(out int kind) || kind != 0 ||
                Number(item, "subject_id") is > 0 and var owner && owner != subjectId) continue;
            var title = Text(item, "name_cn");
            if (title.Length == 0) title = Text(item, "name");
            var ordinal = SortValue(Field(item, "sort").ToString());
            var seconds = Number(item, "duration_seconds");
            if (seconds <= 0 && TimeSpan.TryParseExact(Text(item, "duration"), @"hh\:mm\:ss",
                CultureInfo.InvariantCulture, out var duration)) seconds = (int)duration.TotalSeconds;
            rows.Add(new(0, ordinal == decimal.MaxValue ? "" : ordinal.ToString("0.###", CultureInfo.InvariantCulture),
                title, Text(item, "desc") is { Length: > 0 } description ? description : Text(item, "description"), Text(item, "airdate"), Math.Max(0, seconds), id));
        }
        return new(array.GetArrayLength(), Number(root, "total"), rows);
    }

    private static decimal SortValue(string label) =>
        decimal.TryParse(label, NumberStyles.AllowDecimalPoint, CultureInfo.InvariantCulture, out decimal n)
            && n is >= 0 and < 1_000_000 ? n : decimal.MaxValue;

    private static List<CatalogEpisode> Numbered(IEnumerable<CatalogEpisode> rows) =>
        rows.OrderBy(ep => SortValue(ep.Ordinal)).Select((ep, index) => ep with
        {
            Number = index + 1,
            Ordinal = ep.Ordinal.Length > 0 ? ep.Ordinal : (index + 1).ToString(CultureInfo.InvariantCulture)
        }).ToList();

    internal static async Task<List<CatalogEpisode>> ReadEpisodesAsync(
        Func<int, CancellationToken, Task<EpisodePage>> fetch, CancellationToken ct)
    {
        var indexed = new Dictionary<int, CatalogEpisode>();
        int offset = 0;
        for (int page = 0; page < 50 && offset < EpisodeLimit; page++)
        {
            ct.ThrowIfCancellationRequested();
            EpisodePage batch;
            try { batch = await fetch(offset, ct).ConfigureAwait(false); }
            catch (HttpRequestException) when (indexed.Count > 0) { break; }
            ct.ThrowIfCancellationRequested();
            var before = indexed.Count;
            foreach (var ep in batch.Rows.Take(EpisodeLimit - indexed.Count)) indexed.TryAdd(ep.Id, ep);
            offset += batch.Count;
            if (batch.Count == 0 || indexed.Count == before || offset >= batch.Total) break;
        }
        ct.ThrowIfCancellationRequested();
        return Numbered(indexed.Values);
    }
}
