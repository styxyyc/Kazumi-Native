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
        for (int attempt = 0; ; attempt++)
        {
            ct.ThrowIfCancellationRequested();
            bool other = attempt == 0 ? otherFirst : !otherFirst;
            using var mirror = other ? new HttpRequestMessage(HttpMethod.Get, alternate!) : null;
            using var time = CancellationTokenSource.CreateLinkedTokenSource(ct);
            if (auto)
                time.CancelAfter(TimeSpan.FromSeconds(other ? 7 : alternate != null ? 2.5 : routes.AlternateFirst ? 1.8 : 5));
            try
            {
                using var response = transport != null
                    ? await transport.SendAsync(request, time.Token).ConfigureAwait(false)
                    : await CatalogNetwork.SendAsync(Client, mirror ?? request, PublicRequest.Catalog, time.Token).ConfigureAwait(false);
                response.EnsureSuccessStatusCode();
                var bytes = await response.Content.ReadAsByteArrayAsync(time.Token).ConfigureAwait(false);
                var value = Decode(bytes, parse);
                ct.ThrowIfCancellationRequested();
                if (attempt == 1) routes.Recovered(other);
                return (bytes, value);
            }
            catch (Exception e) when (attempt == 0 && alternate != null && !ct.IsCancellationRequested &&
                CatalogNetwork.Automatic && e is HttpRequestException or IOException or JsonException or OperationCanceledException)
            {
                // The second transport must also return well-formed catalogue data.
            }
        }
    }
}
