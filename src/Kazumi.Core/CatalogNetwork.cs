using System.Globalization;
using System.Net;
using System.Net.Sockets;
using System.Text.Json;
using System.Text.RegularExpressions;

namespace Kazumi.Core;

public enum ProxyKind { Http, Https, Socks5 }
public enum ImageRoute { Direct, Automatic, RelayFirst }

public sealed partial class Library
{
    public CatalogProxy? PublicProxy { get; set; }
    public ImageRoute Images { get; set; } = ImageRoute.Automatic;
    public bool DirectPublicHttp { get; set; }
    public bool? PublicFallback { get; set; }

    public void ApplyNetwork()
    {
        // 1.0.2 persisted Direct even when no choice had ever been made. Migrate
        // once on default connections. Explicit selections in this version stick.
        if (PublicFallback == null)
        {
            PublicFallback = true;
            if (PublicProxy == null && Images == ImageRoute.Direct) Images = ImageRoute.Automatic;
        }
        CatalogNetwork.Configure(PublicProxy, Images, PublicFallback == true, DirectPublicHttp);
        PlaybackNetwork.Configure(FollowLocalPlaybackProxy);
    }
}

/// <summary>A user-supplied, unauthenticated proxy. Never a PAC file, a URI with credentials or a fallback list.</summary>
public sealed record CatalogProxy(ProxyKind Kind, string Host, int Port)
{
    [System.Text.Json.Serialization.JsonIgnore] public string Label => Kind switch { ProxyKind.Http => "HTTP CONNECT", ProxyKind.Https => "HTTPS CONNECT", _ => "SOCKS5" };

    public Uri Endpoint()
    {
        string host = (Host ?? "").Trim();
        if (!Enum.IsDefined(Kind) || Port is < 1 or > 65535) throw new InvalidDataException("请检查代理协议与端口（1 到 65535）。");
        if (host.StartsWith('[') && host.EndsWith(']')) host = host[1..^1];
        if (host.Length is 0 or > 253 || host.Any(c => char.IsControl(c) || char.IsWhiteSpace(c) || "/\\?#@%".Contains(c)))
            throw new InvalidDataException("请单独填写主机名或 IP 地址，勿附带协议、账号或路径。");
        string scheme = Kind.ToString().ToLowerInvariant();
        if (IPAddress.TryParse(host, out var ip))
        {
            if (ip.Equals(IPAddress.Any) || ip.Equals(IPAddress.IPv6Any) || ip.Equals(IPAddress.Broadcast) ||
                ip.IsIPv6Multicast || ip.AddressFamily == AddressFamily.InterNetwork && ip.ToString() != host)
                throw new InvalidDataException("请输入完整有效的代理 IP 地址。");
            return new UriBuilder(scheme, ip.ToString(), Port).Uri;
        }
        try { host = new IdnMapping().GetAscii(host); }
        catch (ArgumentException) { throw new InvalidDataException("代理主机名无效。"); }
        if (Uri.CheckHostName(host) != UriHostNameType.Dns ||
            host.Split('.').Any(label => label.Length is 0 or > 63 || label.StartsWith('-') || label.EndsWith('-') ||
                label.Any(c => !char.IsAsciiLetterOrDigit(c) && c != '-')))
            throw new InvalidDataException("请检查代理主机名，端口请单独填写。");
        return new UriBuilder(scheme, host, Port).Uri;
    }
}

public enum PublicRequest { Catalog, Artwork, Rule }

/// <summary>Shared only by public catalogue, cover art and rule lookups. The account, DAV and media clients are independent.</summary>
public static partial class CatalogNetwork
{
    private static readonly object Gate = new();
    private static Route? current;
    private static bool blocked;
    public static ImageRoute Images { get; private set; }
    private static long preferRelayUntil;
    private static bool autoFallback;
    public static bool DirectPublicHttp { get; private set; }
    public static void ResetRoutePreferences()
    {
        DirectoryRoutes.Reset();
        RuleRoutes.Reset();
        Interlocked.Exchange(ref preferRelayUntil, 0);
    }

    public static bool Automatic { get { lock (Gate) return autoFallback && current == null && !blocked; } }
    internal static readonly RoutePreference DirectoryRoutes = new(), RuleRoutes = new();

    private sealed class Route(Uri endpoint) : IDisposable
    {
        public int Active;
        public bool Retired;
        public readonly HttpClient Catalog = Create(endpoint, 8, 12);
        public readonly HttpClient Art = Create(endpoint, 12, 15);
        public readonly HttpClient Rules = Create(endpoint, 2, 15);

        public void Dispose() { Catalog.Dispose(); Art.Dispose(); Rules.Dispose(); }
    }

    private static HttpClient Create(Uri endpoint, int maxMiB, int seconds)
    {
        var handler = new SocketsHttpHandler
        {
            Proxy = new WebProxy(endpoint, false), UseProxy = true, UseCookies = false, AllowAutoRedirect = false,
            AutomaticDecompression = DecompressionMethods.All, ConnectTimeout = TimeSpan.FromSeconds(7),
            PooledConnectionLifetime = TimeSpan.FromMinutes(5), MaxConnectionsPerServer = 8
        };
        var client = new HttpClient(handler)
        {
            BaseAddress = new Uri("https://api.bgm.tv/"), Timeout = TimeSpan.FromSeconds(seconds),
            MaxResponseContentBufferSize = maxMiB * 1024 * 1024
        };
        client.DefaultRequestHeaders.UserAgent.ParseAdd(BuildInfo.UserAgent);
        return client;
    }

    public static void Configure(CatalogProxy? proxy, ImageRoute images, bool fallback = true, bool directPublicHttp = false)
    {
        Route? replacement = null;
        bool invalid = false;
        try { if (proxy != null) replacement = new(proxy.Endpoint()); }
        catch (Exception e) when (e is InvalidDataException or ArgumentException or UriFormatException) { invalid = true; }
        lock (Gate)
        {
            var old = current;
            current = replacement;
            blocked = invalid;
            autoFallback = fallback;
            DirectPublicHttp = directPublicHttp && proxy == null;
            ResetRoutePreferences();
            Images = Enum.IsDefined(images) ? images : ImageRoute.Direct;
            if (old != null)
            {
                old.Retired = true;
                if (old.Active == 0) old.Dispose();
            }
        }
    }

    public static async Task<HttpResponseMessage> SendAsync(HttpClient normal, HttpRequestMessage request, PublicRequest kind,
        CancellationToken ct)
    {
        Route? route;
        lock (Gate)
        {
            if (blocked) throw new HttpRequestException("代理设置无效，请在网络设置中重新保存。");
            route = current;
            if (route != null) route.Active++;
        }
        if (route == null) return await normal.SendAsync(request, ct).ConfigureAwait(false);
        var original = request.RequestUri;
        var originalHost = request.Headers.Host;
        try
        {
            if (original == null || request.Headers.Authorization != null || request.Headers.ProxyAuthorization != null ||
                request.Headers.Contains("Cookie")) throw new HttpRequestException("公开代理不接收账号请求。");
            var client = kind switch
            {
                PublicRequest.Catalog => route.Catalog,
                PublicRequest.Artwork => route.Art,
                PublicRequest.Rule => route.Rules,
                _ => throw new ArgumentOutOfRangeException(nameof(kind))
            };
            var absolute = new Uri(client.BaseAddress!, original);
            if (!RuleClient.PublicHttps(absolute.AbsoluteUri, out var uri) || uri.IdnHost.EndsWith(".invalid", StringComparison.OrdinalIgnoreCase))
                throw new HttpRequestException("仅允许公网 HTTPS 请求。");
            if (kind == PublicRequest.Rule)
            {
                var ips = await Dns.GetHostAddressesAsync(uri.IdnHost, ct).ConfigureAwait(false);
                PinRule(request, uri, ips);
            }
            return await client.SendAsync(request, ct).ConfigureAwait(false);
        }
        finally
        {
            if (kind == PublicRequest.Rule) { request.RequestUri = original; request.Headers.Host = originalHost; }
            lock (Gate) { if (--route.Active == 0 && route.Retired) route.Dispose(); }
        }
    }

    internal static void PinRule(HttpRequestMessage request, Uri uri, IPAddress[] ips)
    {
        if (ips.Length == 0 || ips.Any(ip => !RuleClient.PublicAddress(ip)))
            throw new HttpRequestException("规则地址未解析到有效的公网地址。");
        // CONNECT to the checked address. HttpClient uses Host for SNI and certificate verification.
        var target = ips.FirstOrDefault(ip => ip.AddressFamily == AddressFamily.InterNetwork) ?? ips[0];
        request.Headers.Host = uri.Authority;
        request.RequestUri = new UriBuilder(uri) { Host = target.ToString() }.Uri;
    }

    public static async Task ProbeAsync(CatalogProxy endpoint, CancellationToken ct)
    {
        using var client = Create(endpoint.Endpoint(), 4, 12);
        using var response = await client.GetAsync("calendar", ct).ConfigureAwait(false);
        response.EnsureSuccessStatusCode();
        using var doc = JsonDocument.Parse(await response.Content.ReadAsByteArrayAsync(ct).ConfigureAwait(false));
        if (doc.RootElement.ValueKind != JsonValueKind.Array || !doc.RootElement.EnumerateArray().Any(x =>
            x.ValueKind == JsonValueKind.Object && x.TryGetProperty("weekday", out _) && x.TryGetProperty("items", out _)))
            throw new InvalidDataException("已连接，但收到的不是 Bangumi 公开时间表。");
    }

    [GeneratedRegex(@"^/(?:r/[0-9]{1,4}(?:x[0-9]{1,4})?/)?pic/(?:cover|crt|mono|person|chara|subject)/[A-Za-z0-9_/-]+\.(?:png|jpg|jpeg|webp)$",
        RegexOptions.CultureInvariant | RegexOptions.IgnoreCase)]
    private static partial Regex PublicPicture();

    [GeneratedRegex(@"^/v0/(?:subjects|characters|persons)/[1-9][0-9]{0,8}/image\?type=(?:large|medium|small|grid|common)$", RegexOptions.CultureInvariant)]
    private static partial Regex ApiPicture();

    internal static bool IsPublicPicture(Uri uri)
    {
        if (!uri.IsAbsoluteUri || uri.Scheme != "https" || !uri.IsDefaultPort ||
            uri.UserInfo.Length + uri.Fragment.Length != 0 || uri.OriginalString.Contains("..") ||
            uri.OriginalString.Contains('\\') || uri.OriginalString.Contains('%')) return false;
        if (uri.IdnHost == "api.bgm.tv") return ApiPicture().IsMatch(uri.PathAndQuery);
        return uri.IdnHost is "lain.bgm.tv" or "lain.bangumi.tv" && PublicPicture().IsMatch(uri.AbsolutePath) &&
            (uri.Query.Length == 0 || uri.Query.StartsWith("?r=", StringComparison.Ordinal) &&
             uri.Query.Length is > 3 and <= 16 && uri.Query[3..].All(char.IsAsciiDigit));
    }

    public static Uri? CoverThumbnail(Uri url)
    {
        if (!IsPublicPicture(url)) return null;
        if (url.IdnHost == "api.bgm.tv")
            return url.AbsolutePath.StartsWith("/v0/subjects/", StringComparison.Ordinal) && url.Query == "?type=large"
                ? new UriBuilder(url) { Query = "type=common" }.Uri : null;
        return url.AbsolutePath.StartsWith("/pic/cover/l/", StringComparison.Ordinal)
            ? new UriBuilder(url) { Path = "/r/400" + url.AbsolutePath }.Uri : null;
    }

    public static Uri[] ArtCandidates(Uri url, ImageRoute mode)
    {
        if (mode is not (ImageRoute.Automatic or ImageRoute.RelayFirst) || !IsPublicPicture(url)) return [url];
        // Only the named public size parameter can leave the API. Drop cache busters.
        string path = url.IdnHost == "api.bgm.tv" ? url.PathAndQuery : url.AbsolutePath;
        var relay = new Uri("https://wsrv.nl/?url=" + Uri.EscapeDataString(url.IdnHost + path));
        return mode == ImageRoute.RelayFirst || Environment.TickCount64 < Interlocked.Read(ref preferRelayUntil)
            ? [relay, url] : [url, relay];
    }

    public static void ArtworkSucceeded(bool relay) =>
        Interlocked.Exchange(ref preferRelayUntil, relay ? Environment.TickCount64 + 5 * 60 * 1000 : 0);
}

// Prefer a working fallback for a few minutes, then give the original host another chance.
internal sealed class RoutePreference
{
    private sealed record Selection(int Index, long Until);
    private volatile Selection? recent;
    internal int Preferred => recent is { } choice && Environment.TickCount64 < choice.Until ? choice.Index : 0;
    internal bool AlternateFirst => Preferred != 0;
    internal void Reset() => recent = null;
    internal void Recovered(bool alternate) => Remember(alternate ? 1 : 0);
    internal void Remember(int index) =>
        recent = index == 0 ? null : new(index, Environment.TickCount64 + 5 * 60 * 1000);
}
