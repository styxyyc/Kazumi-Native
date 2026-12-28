using System.Text.Json;
using System.Text.RegularExpressions;

namespace Kazumi.Core;

public sealed partial class Catalog
{
    private const string Mirror = "https://api.kazumi.fyi";

    // Construct the public fallback from known routes only. Never forward an original
    // request (particularly POST bodies, search terms or authorization headers).
    internal static Uri? PublicMirror(string key, HttpRequestMessage request)
    {
        if (request.Headers.Authorization != null || request.Headers.ProxyAuthorization != null ||
            request.Headers.Contains("Cookie") || request.RequestUri is not { IsAbsoluteUri: false } relative)
            return null;
        string path = relative.OriginalString;
        if (request.Method == HttpMethod.Post && path.StartsWith("v0/search/subjects?", StringComparison.Ordinal))
        {
            if (key == "popular") return new Uri(Mirror + "/kazumi/v1/popular/subjects");
            if (key.StartsWith("season-", StringComparison.Ordinal) && key.Split('-') is [_, var y, var q] &&
                int.TryParse(y, out int year) && year is >= 1900 and <= 9998 &&
                int.TryParse(q, out int quarter) && quarter is >= 1 and <= 4)
            {
                var start = new DateOnly(year, (quarter - 1) * 3 + 1, 1);
                return new Uri($"{Mirror}/kazumi/v1/calendar/season?start={Iso(start)}&end={Iso(start.AddMonths(3))}");
            }
            return null;
        }
        if (request.Method != HttpMethod.Get || request.Content != null) return null;
        if (path == "calendar") return new Uri(Mirror + "/p1/calendar");
        if (Regex.IsMatch(path, @"\Av0/subjects/[1-9][0-9]{0,8}\z"))
            return new Uri(Mirror + "/p1/" + path[3..]);
        if (Regex.IsMatch(path, @"\Av0/(subjects/[1-9][0-9]{0,8}/(characters|persons|subjects)|episodes\?subject_id=[1-9][0-9]{0,8}&type=0&limit=100&offset=[0-9]{1,5})\z"))
            return new Uri(Mirror + "/" + path);
        return null;
    }

    private async Task<(byte[], T)> ReadNetworkAsync<T>(string key, HttpRequestMessage request,
        Func<JsonElement,T> parse, CancellationToken ct)
    {
        var auto = transport == null && CatalogNetwork.Automatic;
        var alternate = auto ? PublicMirror(key, request) : null;
        var routes = CatalogNetwork.DirectoryRoutes;
        bool otherFirst = alternate != null && routes.AlternateFirst;
        var result = await PublicRead.FirstValidAsync(alternate == null ? 1 : 2, 800,
            alternate != null ? 8000 : !auto ? 12000 : routes.AlternateFirst ? 1800 : 5000, Fetch, ct)
            .ConfigureAwait(false);
        if (result.Index == 1 && CatalogNetwork.Automatic) routes.Recovered(!otherFirst);
        return result.Value;

        async Task<(byte[], T)> Fetch(int index, CancellationToken token)
        {
            bool other = index == 0 ? otherFirst : !otherFirst;
            if (other && !CatalogNetwork.Automatic) throw new OperationCanceledException(token);
            using var mirror = other ? new HttpRequestMessage(HttpMethod.Get, alternate!) : null;
            if (mirror != null) mirror.Headers.CacheControl = request.Headers.CacheControl;
            using var response = transport != null
                ? await transport.SendAsync(request, token).ConfigureAwait(false)
                : await CatalogNetwork.SendAsync(CatalogNetwork.DirectPublicHttp ? DirectClient : Client, mirror ?? request, PublicRequest.Catalog, token).ConfigureAwait(false);
            response.EnsureSuccessStatusCode();
            var bytes = await response.Content.ReadAsByteArrayAsync(token).ConfigureAwait(false);
            token.ThrowIfCancellationRequested();
            return (bytes, Decode(bytes, parse));
        }
    }
}
