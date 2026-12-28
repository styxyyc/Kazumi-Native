using System.Net;
using System.Net.Sockets;
using System.Text;
using System.Text.Json;
using System.Xml.XPath;

namespace Kazumi.Core;

public sealed record MatchResult(string Title, string Key);
public sealed record SourceEpisode(string Title, string Url, bool Inferred = false);
public sealed record SourceLine(string Title, List<SourceEpisode> Episodes);

/// <summary>Declarative Kazumi API 1–10. Parsing a saved sample never starts a request or a browser.</summary>
public sealed partial class RuleClient
{
    private const int MaxResponse = 2 * 1024 * 1024;
    private const int MaxResults = 500, MaxRoads = 50, MaxEpisodes = 3000;
    private readonly HttpClient http;
    private readonly Uri origin;
    private readonly JsonElement rule, search, chapter;
    private readonly bool apiSearch, apiChapter;
    private readonly HashSet<string> targets = new(StringComparer.OrdinalIgnoreCase);
    private readonly Dictionary<string, JsonPath> paths = [];
    private readonly Dictionary<string, XPathExpression> selectors = [];

    public string Name { get; }
    public string Host => origin.IdnHost;
    public string Version { get; }
    public string UserAgent { get; }
    public string Referer { get; }
    public string[] Targets => targets.Order(StringComparer.OrdinalIgnoreCase).ToArray();
    public bool UseWebView { get; }
    public bool CanExecute { get; private set; } = true;

    public RuleClient(string ruleJson) : this(ruleJson, SharedClient) { }

    internal RuleClient(string ruleJson, HttpClient client)
    {
        http = client;
        if (string.IsNullOrWhiteSpace(ruleJson) || Encoding.UTF8.GetByteCount(ruleJson) > 65536)
            throw new InvalidDataException("规则为空或超过 64 KiB。");
        try
        {
            using var doc = JsonDocument.Parse(ruleJson, new JsonDocumentOptions { MaxDepth = 20, AllowDuplicateProperties = false });
            rule = doc.RootElement.Clone();
            Name = SafeText(rule, "name", 100);
            Version = SafeText(rule, "version", 80, "1");
            if (Name.Length == 0 || !int.TryParse(Text(rule, "api", "1"), out var level) || level is < 1 or > 10)
                throw new InvalidDataException("规则需要名称，支持的 API 版本是 1 至 10。");
            apiSearch = ApiMode("searchMode");
            apiChapter = ApiMode("chapterMode");
            UseWebView = Flag(rule, "useWebview", true);
            UserAgent = HeaderValue(Scalar(Field(rule, "userAgent")));
            Referer = HeaderValue(Scalar(Field(rule, "referer")));
            CanExecute = !Flag(rule, "deprecated");
            search = Field(rule, "searchApiConfig");
            chapter = Field(rule, "chapterApiConfig");
            // The complete document can be shared, including unused modes. Keep embedded credentials out.
            foreach (var address in new[]
            {
                Text(rule, "searchURL"), Text(search, "sourceTemplate"),
                Text(Field(search, "request"), "url"), Text(Field(chapter, "request"), "url"),
                Text(Field(chapter, "episodePage"), "url")
            })
            {
                if (Uri.TryCreate(address, UriKind.Absolute, out var endpoint) && endpoint.UserInfo.Length > 0)
                    throw new InvalidDataException("请移除规则网址中的登录信息。");
            }
            var baseUrl = Text(rule, "baseURL");
            // Some v0.1 direct API imports omitted the optional base. Use only the validated search origin.
            if (baseUrl.Length == 0 && apiSearch && apiChapter &&
                PublicHttps(Text(Field(search, "request"), "url"), out var fallback))
                baseUrl = fallback.GetLeftPart(UriPartial.Authority);
            origin = RegisterEndpoint(baseUrl);
            if (Referer.Length > 0) RegisterEndpoint(Referer, isHeader: true);
            foreach (var config in new[] { search, chapter })
                CheckHeaders(Field(Field(config, "request"), "headers"));

            if (apiSearch)
            {
                RegisterRequest(search, "keyword");
                RegisterPath(search, "listPath", "$.data[*]");
                RegisterPath(search, "namePath", "$.name");
                RegisterPath(search, "sourcePath", "$.url");
                if (Text(search, "sourceTemplate") is { Length: > 0 } template)
                {
                    RequireVariable(template, "source");
                    RegisterEndpoint(template, relative: true);
                }
            }
            else
            {
                var url = Text(rule, "searchURL");
                RequireVariable(url, "keyword");
                RegisterEndpoint(url);
                RegisterXPath("searchList");
                RegisterXPath("searchName", relative: true);
                RegisterXPath("searchResult", relative: true);
                var captcha = Field(rule, "antiCrawlerConfig");
                if (Flag(captcha, "enabled") && Text(captcha, "captchaDetectType") is not ("2" or "3")
                    && Detection(captcha).Length > 0)
                    RegisterXPath("captcha", expression: Detection(captcha));
            }
            if (apiChapter)
            {
                RegisterRequest(chapter, "source");
                RegisterChapter();
            }
            else
            {
                RegisterXPath("chapterRoads");
                RegisterXPath("chapterResult", relative: true);
            }
        }
        catch (Exception ex) when (ex is JsonException or InvalidOperationException or FormatException or ArgumentException or XPathException)
        {
            throw new InvalidDataException("规则 JSON、选择器或请求配置无效。", ex);
        }
    }

    private bool ApiMode(string key) => Text(rule, key).ToLowerInvariant() switch
    {
        "api" => true,
        "" or "xpath" => false,
        _ => throw new InvalidDataException($"不支持的规则模式 {key}。")
    };

    private static JsonElement Field(JsonElement node, string name) =>
        node.ValueKind == JsonValueKind.Object && node.TryGetProperty(name, out var value) ? value : default;

    private static string Scalar(JsonElement value) => value.ValueKind switch
    {
        JsonValueKind.String or JsonValueKind.Number => value.ToString(),
        JsonValueKind.True => "true",
        JsonValueKind.False => "false",
        _ => ""
    };

    private static string Text(JsonElement node, string name, string fallback = "") =>
        Field(node, name) is { ValueKind: not (JsonValueKind.Null or JsonValueKind.Undefined) } value
            ? Scalar(value).Trim() : fallback;

    private static string SafeText(JsonElement node, string name, int length, string fallback = "")
    {
        var value = Scalar(Field(node, name));
        if (value.Length > length || value.Any(char.IsControl))
            throw new InvalidDataException($"无效的规则字段 {name}。");
        return string.IsNullOrWhiteSpace(value) ? fallback : value.Trim();
    }

    private static bool Flag(JsonElement obj, string key, bool fallback = false) =>
        Text(obj, key).ToLowerInvariant() switch
        {
            "" => fallback,
            "true" or "1" => true,
            "false" or "0" => false,
            _ => throw new InvalidDataException($"无效的开关 {key}。")
        };

    private static IEnumerable<JsonProperty> Properties(JsonElement node)
    {
        if (node.ValueKind is JsonValueKind.Undefined or JsonValueKind.Null) yield break;
        int count = 0;
        foreach (var property in node.EnumerateObject())
        {
            if (++count > 64) throw new InvalidDataException("规则的参数太多。");
            yield return property;
        }
    }

    public bool IsTrustedMatch(string key)
    {
        if (!CanExecute || string.IsNullOrWhiteSpace(key) || key.Length > 8192) return false;
        try
        {
            using var message = Request(false, key);
            return targets.Contains(message.RequestUri!.IdnHost);
        }
        catch (Exception ex) when (ex is InvalidDataException or ArgumentException or FormatException)
        { return false; }
    }

    public async Task<List<MatchResult>> SearchAsync(string keyword, CancellationToken ct = default)
    {
        var response = await FetchAsync(true, keyword, ct).ConfigureAwait(false);
        return ParseSearch(response, ct);
    }

    public async Task<List<SourceLine>> EpisodesAsync(string key, CancellationToken ct = default)
    {
        var response = await FetchAsync(false, key, ct).ConfigureAwait(false);
        return ParseEpisodes(response, key, ct);
    }

    public List<MatchResult> ParseSearch(string response) => ParseSearch(response, default);
    public List<SourceLine> ParseEpisodes(string response, string key) => ParseEpisodes(response, key, default);

    private List<MatchResult> ParseSearch(string response, CancellationToken ct) => Parse(response, ct, () =>
    {
        var rows = apiSearch ? JsonSearch(response, ct) : HtmlSearch(response, ct);
        return rows.Where(hit => hit.Title.Length > 0 && hit.Key.Length is > 0 and <= 8192 && !hit.Key.Any(char.IsControl))
            .DistinctBy(hit => hit.Key, StringComparer.Ordinal).Take(MaxResults).ToList();
    });

    private List<SourceLine> ParseEpisodes(string response, string key, CancellationToken ct) => Parse(response, ct, () =>
    {
        if (key.Length > 8192) throw new InvalidDataException("来源标识过长。");
        var roads = apiChapter ? JsonRoads(response, key, ct) : HtmlRoads(response, key, ct);
        return roads.Where(r => r.Episodes.Count > 0).Take(MaxRoads).ToList();
    });

    private static T Parse<T>(string response, CancellationToken ct, Func<T> parse)
    {
        ct.ThrowIfCancellationRequested();
        if (string.IsNullOrWhiteSpace(response) || Encoding.UTF8.GetByteCount(response) > MaxResponse)
            throw new InvalidDataException("来源响应为空或超过 2 MiB。");
        try { return parse(); }
        catch (Exception ex) when (ex is JsonException or InvalidOperationException or FormatException or ArgumentException or XPathException)
        { throw new InvalidDataException("无法解析来源响应，请核对规则和示例格式。", ex); }
    }

    private static string Short(string value, int size = 300) =>
        value.Length <= size ? value : value[..(char.IsHighSurrogate(value[size - 1]) ? size - 1 : size)];

    private static SourceEpisode Episode(string title, string url, int index) =>
        new(title.Length == 0 ? $"第 {index + 1} 集" : Short(title, 240), url, title.Length == 0);

    private static readonly HttpClient SharedClient = CreateClient(false, routePlayback: true);

    public static HttpClient CreatePublicClient() => CreateClient(false);
    public static HttpClient CreatePlaybackClient() => CreateClient(true, routePlayback: true);

    // A user can explicitly open a challenge for a declared HTML search. Never
    // synthesize a POST, run rule-supplied verification code or change origin.
    public Uri? VerificationPage(string query)
    {
        var guard = Field(rule, "antiCrawlerConfig");
        if (!CanExecute || apiSearch || !Flag(guard, "enabled") || Flag(rule, "usePost") ||
            Text(guard, "captchaType") is not ("1" or "2") || Detection(guard).Length == 0) return null;
        using var request = Request(true, query);
        return request.RequestUri is { } uri && uri.IdnHost == Host ? uri : null;
    }

    // The cookie container lives only as long as the visible verification sheet.
    // It cannot be shared with another origin, the video player or the normal client.
    public HttpClient CreateVerificationClient() => CreateClient(false, Host);

    private static HttpClient CreateClient(bool player, string? verificationHost = null, bool routePlayback = false) => new(new PublicTransport(new SocketsHttpHandler
    {
        AllowAutoRedirect = false,
        UseCookies = verificationHost != null,
        UseProxy = false,
        ConnectTimeout = TimeSpan.FromSeconds(6),
        PooledConnectionLifetime = TimeSpan.FromMinutes(5),
        AutomaticDecompression = DecompressionMethods.All,
        ConnectCallback = (context, ct) => ConnectPublicAsync(context, player, ct)
    }, player, verificationHost, routePlayback))
    { Timeout = TimeSpan.FromSeconds(15), MaxResponseContentBufferSize = MaxResponse };

    private sealed class PublicTransport(HttpMessageHandler handler, bool player, string? verificationHost, bool routePlayback) : DelegatingHandler(handler)
    {
        private void Validate(HttpRequestMessage request)
        {
            if (!ValidTarget(request.RequestUri?.AbsoluteUri ?? "", player, out var uri) ||
                verificationHost != null && uri.IdnHost != verificationHost ||
                uri.IdnHost.TrimEnd('.').EndsWith(".invalid", StringComparison.OrdinalIgnoreCase))
                throw new HttpRequestException("仅允许公网 HTTPS 请求。");
        }

        protected override HttpResponseMessage Send(HttpRequestMessage request, CancellationToken ct)
        {
            Validate(request);
            return base.Send(request, ct);
        }

        protected override Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken ct)
        {
            Validate(request);
            if (routePlayback && PlaybackNetwork.Endpoint is { } proxy) return PlaybackNetwork.SendAsync(proxy, request, ct);
            return base.SendAsync(request, ct);
        }
    }

    // Resolve once and connect to the checked address, never to a second DNS lookup.
    private static async ValueTask<Stream> ConnectPublicAsync(SocketsHttpConnectionContext context, bool player, CancellationToken ct)
    {
        var endpoint = context.DnsEndPoint;
        if (endpoint.Port != 443 && !(player && endpoint.Port == 8443) || endpoint.Host.TrimEnd('.').EndsWith(".invalid", StringComparison.OrdinalIgnoreCase))
            throw new HttpRequestException("规则只允许公网 HTTPS 地址。");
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

    /// <summary>Checks an address before DNS. CreatePublicClient also checks every resolved IP at connect time.</summary>
    public static bool PublicHttps(string value, [System.Diagnostics.CodeAnalysis.NotNullWhen(true)] out Uri? uri) =>
        ValidTarget(value, false, out uri);

    // Some embedded media players have a separate TLS listener. This exception does
    // not apply to rule imports, public catalogues, library links or downloads.
    public static bool PlaybackHttps(string value, [System.Diagnostics.CodeAnalysis.NotNullWhen(true)] out Uri? uri) =>
        ValidTarget(value, true, out uri);

    private static bool ValidTarget(string value, bool player, [System.Diagnostics.CodeAnalysis.NotNullWhen(true)] out Uri? uri)
    {
        uri = null;
        if (string.IsNullOrWhiteSpace(value) || value.Length > 16384 || !Uri.TryCreate(value, UriKind.Absolute, out uri) ||
            uri.Scheme != Uri.UriSchemeHttps || !uri.IsDefaultPort && !(player && uri.Port == 8443) || uri.UserInfo.Length != 0 ||
            uri.Fragment.Length != 0 || uri.IsLoopback || value.Contains('\\') || value.Any(char.IsControl))
            return false;
        string host;
        try { host = uri.IdnHost.TrimEnd('.').ToLowerInvariant(); }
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

    public static bool PublicAddress(IPAddress address)
    {
        if (address.IsIPv4MappedToIPv6) address = address.MapToIPv4();
        if (address.AddressFamily == AddressFamily.InterNetworkV6 && !GlobalV6.Contains(address)) return false;
        return !Reserved.Any(range => range.Contains(address));
    }
}
