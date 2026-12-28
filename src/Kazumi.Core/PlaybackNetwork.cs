using System.Net;

namespace Kazumi.Core;

public sealed partial class Library
{
    public bool FollowLocalPlaybackProxy { get; set; } = true;
}

// Keep playback separate from account traffic and the public catalogue proxy.
public static class PlaybackNetwork
{
    private static volatile Uri? endpoint;
    public static Uri? Endpoint => endpoint;

    internal static void Configure(bool follow)
    {
        Uri? local = null;
        if (follow && OperatingSystem.IsWindows())
        {
            var target = new Uri("https://api.bgm.tv/");
            var proxy = HttpClient.DefaultProxy;
            try
            {
                if (!proxy.IsBypassed(target) && proxy.GetProxy(target) is { IsLoopback: true, Scheme: "http",
                    UserInfo.Length: 0, AbsolutePath: "/", Query.Length: 0, Fragment.Length: 0, Port: > 0 } uri)
                    local = uri;
            }
            catch (Exception ex) when (ex is WebException or InvalidOperationException or System.Net.Sockets.SocketException)
            { /* No usable system proxy. */ }
        }
        if (endpoint != local) endpoint = local;
    }

    public static string[] VlcOptions(bool rule) => rule && endpoint is { } proxy
        ? ["--http-proxy=" + proxy.GetLeftPart(UriPartial.Authority)] : [];

    private static readonly System.Runtime.CompilerServices.ConditionalWeakTable<Uri, HttpMessageInvoker> Routes = new();
    private static HttpMessageInvoker Create(Uri proxy) => new(new SocketsHttpHandler
    {
        Proxy = new WebProxy(proxy, false), UseProxy = true, AllowAutoRedirect = false, UseCookies = false,
        ConnectTimeout = TimeSpan.FromSeconds(6), PooledConnectionLifetime = TimeSpan.FromMinutes(2),
        AutomaticDecompression = DecompressionMethods.All
    });

    internal static async Task<HttpResponseMessage> SendAsync(Uri proxy, HttpRequestMessage request, CancellationToken ct)
    {
        var original = request.RequestUri!;
        string? host = request.Headers.Host;
        var ips = await Dns.GetHostAddressesAsync(original.IdnHost, ct).ConfigureAwait(false);
        try
        {
            CatalogNetwork.PinRule(request, original, ips);
            return await Routes.GetValue(proxy, Create).SendAsync(request, ct).ConfigureAwait(false);
        }
        finally { request.RequestUri = original; request.Headers.Host = host; }
    }
}
