using System.Net;
using System.Net.Sockets;
using System.Text.Json;
using System.Text.RegularExpressions;

namespace Kazumi.Core;

public sealed record MatchResult(string Title, string Key);
public sealed record SourceEpisode(string Title, string Url);
public sealed record SourceLine(string Title, List<SourceEpisode> Episodes);

/// <summary>Kazumi API 10 direct streams. Only declarative GET and delimited JSON rules are supported.</summary>
public sealed class RuleClient
{
    private readonly HttpClient http;
    private readonly Request search, chapter;
    private readonly string listPath, namePath, keyPath, roadsPath, episodesPath;
    private readonly string roadSeparator, episodeSeparator, fieldSeparator;

    public string Name { get; }

    public RuleClient(string ruleJson) : this(ruleJson, SharedClient) { }

    internal RuleClient(string ruleJson, HttpClient client)
    {
        http = client;
        if (string.IsNullOrWhiteSpace(ruleJson) || ruleJson.Length > 65536)
            throw new InvalidDataException("规则为空或超过 65536 个字符。");

        try
        {
            using var document = JsonDocument.Parse(ruleJson, new JsonDocumentOptions { MaxDepth = 16 });
            var rule = document.RootElement;
            if (rule.GetProperty("api").ToString() != "10" ||
                rule.GetProperty("useWebview").ValueKind != JsonValueKind.False ||
                rule.GetProperty("searchMode").GetString() != "api" ||
                rule.GetProperty("chapterMode").GetString() != "api" ||
                rule.TryGetProperty("useNativePlayer", out var native) && !native.GetBoolean() ||
                rule.TryGetProperty("deprecated", out var old) && old.GetBoolean())
                throw new InvalidDataException("请导入支持直接播放的 API 10 规则，不支持网页解析或已停用的规则。");

            Name = Required(rule, "name", 80).Trim();
            var find = rule.GetProperty("searchApiConfig");
            var detail = rule.GetProperty("chapterApiConfig");
            if (Required(detail, "format") != "delimited" ||
                detail.TryGetProperty("episodePage", out _) ||
                find.TryGetProperty("sourceTemplate", out var template) && !string.IsNullOrEmpty(template.GetString()))
                throw new InvalidDataException("仅支持 delimited 格式的直链，不支持页面模板。");

            search = ReadRequest(find, "@keyword");
            chapter = ReadRequest(detail, "@source");
            listPath = PathOf(find, "listPath", list: true);
            namePath = PathOf(find, "namePath");
            keyPath = PathOf(find, "sourcePath");
            roadsPath = PathOf(detail, "roadNamesPath");
            episodesPath = PathOf(detail, "roadEpisodesPath");
            roadSeparator = Required(detail, "roadSeparator", 16);
            episodeSeparator = Required(detail, "episodeSeparator", 16);
            fieldSeparator = Required(detail, "fieldSeparator", 16);
            if (roadSeparator == episodeSeparator || roadSeparator == fieldSeparator || episodeSeparator == fieldSeparator)
                throw new InvalidDataException("线路、剧集和字段的分隔符不能相同。");
        }
        catch (Exception e) when (e is JsonException or KeyNotFoundException or InvalidOperationException or FormatException)
        {
            throw new InvalidDataException("规则 JSON 无效或缺少必需字段。", e);
        }
    }

    public async Task<List<MatchResult>> SearchAsync(string keyword, CancellationToken ct = default)
    {
        using var response = await FetchAsync(search, keyword, ct).ConfigureAwait(false);
        var list = ReadPath(response.RootElement, listPath);
        if (list.ValueKind != JsonValueKind.Array)
            throw new InvalidDataException("搜索响应中找不到规则指定的列表。");

        List<MatchResult> matches = [];
        HashSet<string> keys = new(StringComparer.Ordinal);
        foreach (var item in list.EnumerateArray())
        {
            var name = Scalar(item, namePath);
            var key = Scalar(item, keyPath);
            if (name.Length is > 0 and <= 512 && key.Length is > 0 and <= 2048 && keys.Add(key))
                matches.Add(new(name, key));
            if (matches.Count == 200) break;
        }
        return matches;
    }

    public async Task<List<SourceLine>> EpisodesAsync(string key, CancellationToken ct = default)
    {
        using var response = await FetchAsync(chapter, key, ct).ConfigureAwait(false);
        var root = response.RootElement;
        var names = Scalar(root, roadsPath).Split(roadSeparator, 65);
        var roads = Scalar(root, episodesPath).Split(roadSeparator, 65);
        List<SourceLine> lines = [];
        for (int i = 0; i < Math.Min(roads.Length, 64); i++)
        {
            var entries = roads[i].Split(episodeSeparator, 5001);
            List<SourceEpisode> episodes = [];
            for (int j = 0; j < Math.Min(entries.Length, 5000); j++)
            {
                var entry = entries[j];
                var at = entry.IndexOf(fieldSeparator, StringComparison.Ordinal);
                if (at < 0) continue;
                var title = entry[..at].Trim();
                var url = entry[(at + fieldSeparator.Length)..].Trim();
                if (title.Length > 512 || !PublicHttps(url, out var uri)) continue;
                episodes.Add(new(title.Length == 0 ? $"第 {j + 1} 集" : title, uri.AbsoluteUri));
            }
            if (episodes.Count == 0) continue;
            var name = i < names.Length ? names[i].Trim() : "";
            lines.Add(new(name.Length is 0 or > 128 ? $"线路 {i + 1}" : name, episodes));
        }
        return lines;
    }

    private static string Required(JsonElement node, string property, int maxLength = 256)
    {
        var value = node.GetProperty(property).GetString();
        if (string.IsNullOrWhiteSpace(value) || value.Length > maxLength || value.Any(char.IsControl))
            throw new InvalidDataException($"无效的规则字段 {property}。");
        return value;
    }

    private static string PathOf(JsonElement node, string property, bool list = false)
    {
        var path = Required(node, property);
        if (list && path.EndsWith("[*]", StringComparison.Ordinal)) path = path[..^3];
        if (!Regex.IsMatch(path, @"\A\$(?:\.[a-zA-Z0-9_$-]+|\[[0-9]{1,6}\])*\z", RegexOptions.NonBacktracking))
            throw new InvalidDataException($"暂不支持 {property} 中的 JSONPath 表达式。");
        return path;
    }

    // Only member access and numeric indices. A final [*] is handled by SearchAsync.
    private static JsonElement ReadPath(JsonElement value, string path)
    {
        var remaining = path.AsSpan(1);
        while (!remaining.IsEmpty)
        {
            if (remaining[0] == '.')
            {
                remaining = remaining[1..];
                var end = remaining.IndexOfAny('.', '[');
                if (end < 0) end = remaining.Length;
                if (value.ValueKind != JsonValueKind.Object || !value.TryGetProperty(remaining[..end], out value))
                    return default;
                remaining = remaining[end..];
            }
            else
            {
                var end = remaining.IndexOf(']');
                var index = int.Parse(remaining[1..end], System.Globalization.CultureInfo.InvariantCulture);
                if (value.ValueKind != JsonValueKind.Array || value.GetArrayLength() <= index) return default;
                value = value[index];
                remaining = remaining[(end + 1)..];
            }
        }
        return value;
    }

    private static string Scalar(JsonElement node, string path)
    {
        var value = ReadPath(node, path);
        try
        {
            return value.ValueKind is JsonValueKind.String or JsonValueKind.Number ? value.ToString().Trim() : "";
        }
        catch (InvalidOperationException e)
        {
            throw new InvalidDataException("来源返回了无效的 JSON 字符串。", e);
        }
    }

    private sealed record Request(Uri Endpoint, string Token, Dictionary<string, string> Query, Uri? Referer);

    private static Request ReadRequest(JsonElement config, string token)
    {
        var request = config.GetProperty("request");
        if (Required(request, "method") != "GET" || !PublicHttps(Required(request, "url", 2048), out var url))
            throw new InvalidDataException("规则必须使用公网 HTTPS 的 GET 请求。");
        Dictionary<string, string> query = [];
        foreach (var item in request.GetProperty("query").EnumerateObject())
            query[item.Name] = item.Value.GetString() ?? "";
        if (query.Count > 32 || query.Values.Sum(value => value.AsSpan().Count(token)) != 1)
            throw new InvalidDataException($"请求的 query 参数必须包含一个 {token}，最多 32 项。");

        Uri? referer = null;
        if (request.TryGetProperty("headers", out var headers))
        {
            foreach (var header in headers.EnumerateObject())
            {
                if (header.Name.Equals("Accept", StringComparison.OrdinalIgnoreCase)) continue;
                if (!header.Name.Equals("Referer", StringComparison.OrdinalIgnoreCase) ||
                    !PublicHttps(header.Value.GetString() ?? "", out referer))
                    throw new InvalidDataException("仅支持 Accept 和公网 HTTPS Referer 请求头。");
            }
        }
        return new(url, token, query, referer);
    }

    private async Task<JsonDocument> FetchAsync(Request request, string input, CancellationToken ct)
    {
        ct.ThrowIfCancellationRequested();
        if (string.IsNullOrWhiteSpace(input) || input.Length > 2048)
            throw new ArgumentException("搜索词或来源标识为空或过长。", nameof(input));

        var parts = request.Query.Select(pair =>
            Uri.EscapeDataString(pair.Key) + "=" + Uri.EscapeDataString(pair.Value.Replace(request.Token, input)));
        var endpoint = request.Endpoint.AbsoluteUri + (request.Endpoint.Query.Length == 0 ? "?" : "&") + string.Join("&", parts);
        if (endpoint.Length > 16384) throw new InvalidDataException("请求地址过长。");
        using var message = new HttpRequestMessage(HttpMethod.Get, endpoint);
        message.Headers.Referrer = request.Referer;
        message.Headers.Accept.ParseAdd("application/json");
        try
        {
            using var response = await http.SendAsync(message, ct).ConfigureAwait(false);
            response.EnsureSuccessStatusCode();
            return JsonDocument.Parse(await response.Content.ReadAsByteArrayAsync(ct).ConfigureAwait(false));
        }
        catch (OperationCanceledException e) when (!ct.IsCancellationRequested)
        {
            throw new TimeoutException("规则请求超时，请稍后重试。", e);
        }
        catch (JsonException e)
        {
            throw new InvalidDataException("来源返回了无效的 JSON。", e);
        }
    }

    private static readonly HttpClient SharedClient = new(new SocketsHttpHandler
    {
        AllowAutoRedirect = false,
        UseCookies = false,
        UseProxy = false,
        ConnectTimeout = TimeSpan.FromSeconds(6),
        PooledConnectionLifetime = TimeSpan.FromMinutes(5),
        AutomaticDecompression = DecompressionMethods.All,
        ConnectCallback = ConnectPublicAsync
    }) { Timeout = TimeSpan.FromSeconds(15), MaxResponseContentBufferSize = 2 * 1024 * 1024 };

    // Resolve once and connect to the checked address, never to a second DNS lookup.
    private static async ValueTask<Stream> ConnectPublicAsync(SocketsHttpConnectionContext context, CancellationToken ct)
    {
        var endpoint = context.DnsEndPoint;
        var addresses = await Dns.GetHostAddressesAsync(endpoint.Host, ct).ConfigureAwait(false);
        if (addresses.Length == 0 || addresses.Any(address => !PublicAddress(address)))
            throw new HttpRequestException("规则地址未解析到有效的公网地址。");
        var socket = new Socket(SocketType.Stream, ProtocolType.Tcp) { NoDelay = true };
        try
        {
            await socket.ConnectAsync(addresses, endpoint.Port, ct).ConfigureAwait(false);
            return new NetworkStream(socket, ownsSocket: true);
        }
        catch
        {
            socket.Dispose();
            throw;
        }
    }

    private static bool PublicHttps(string value, [System.Diagnostics.CodeAnalysis.NotNullWhen(true)] out Uri? uri)
    {
        uri = null;
        if (value.Length > 16384 || !Uri.TryCreate(value, UriKind.Absolute, out uri) ||
            uri.Scheme != Uri.UriSchemeHttps || !uri.IsDefaultPort || uri.UserInfo.Length != 0 ||
            uri.Fragment.Length != 0 || uri.IsLoopback || value.Contains('\\') || value.Any(char.IsControl))
            return false;
        string host;
        try { host = uri.IdnHost.TrimEnd('.'); }
        catch (UriFormatException) { return false; }
        if (IPAddress.TryParse(host, out var ip)) return PublicAddress(ip);
        return uri.HostNameType == UriHostNameType.Dns && host.Contains('.') &&
               host.Split('.')[^1] is not ("local" or "localhost" or "internal" or "lan" or "home" or "arpa");
    }

    private static readonly IPNetwork[] Reserved = Array.ConvertAll(new[]
    {
        "0.0.0.0/8", "10.0.0.0/8", "100.64.0.0/10", "127.0.0.0/8", "169.254.0.0/16",
        "172.16.0.0/12", "192.0.0.0/24", "192.0.2.0/24", "192.88.99.0/24", "192.168.0.0/16",
        "198.18.0.0/15", "198.51.100.0/24", "203.0.113.0/24", "224.0.0.0/3",
        "2001::/23", "2001:db8::/32", "2002::/16", "3fff::/20"
    }, IPNetwork.Parse);

    private static readonly IPNetwork GlobalV6 = IPNetwork.Parse("2000::/3");

    private static bool PublicAddress(IPAddress address)
    {
        if (address.IsIPv4MappedToIPv6) address = address.MapToIPv4();
        if (address.AddressFamily == AddressFamily.InterNetworkV6 && !GlobalV6.Contains(address)) return false;
        return !Reserved.Any(range => range.Contains(address));
    }
}
