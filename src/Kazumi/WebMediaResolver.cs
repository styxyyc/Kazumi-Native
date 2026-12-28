using System.Net;
using System.Runtime.InteropServices;
using System.Text;
using System.Windows.Interop;
using System.Windows.Threading;
using Microsoft.Web.WebView2.Core;

namespace Kazumi;

/// <summary>Finds publicly playable media in static pages and isolated, network-filtered WebView2 embeds.</summary>
public static partial class WebMediaResolver
{
    private const int MaxHtmlBytes = 2 * 1024 * 1024;
    private static readonly Lazy<HttpClient> PublicClient = new(RuleClient.CreatePlaybackClient);

    public static async Task<string> ResolveAsync(string pageUrl, string root, CancellationToken ct = default)
    {
        var response = await ResolveCoreAsync(pageUrl, root, PublicClient.Value, default, 0, ct);
        return response.Playlist == null ? response.Url : throw new InvalidDataException("此播放清单仅支持在内置播放器中打开。");
    }

    internal static Task<ResolvedMedia> ResolveAsync(string pageUrl, string root, PlaybackHeaders headers, int height,
        CancellationToken ct) => ResolveCoreAsync(pageUrl, root, PublicClient.Value, headers, height, ct);

    private static bool TransportInterrupted(Exception ex) =>
        ex is TaskCanceledException or TimeoutException or
            HttpRequestException { HttpRequestError: HttpRequestError.ConnectionError, StatusCode: null };

    // Retry only a transient public GET. Never repeat a form submission, a
    // challenge, a rate limit, or a response with a server-specified wait.
    private static async Task<HttpResponseMessage> SendForHeaders(HttpClient http, HttpRequestMessage request, bool retry,
        CancellationToken ct)
    {
        bool mayRetry = retry && request.Method == HttpMethod.Get && request.Content == null;
        try
        {
            var response = await http.SendAsync(request, HttpCompletionOption.ResponseHeadersRead, ct);
            if (!mayRetry || (int)response.StatusCode is not (502 or 503 or 504) ||
                response.Headers.Contains("Retry-After") || response.Headers.Contains("cf-mitigated")) return response;
            response.Dispose();
        }
        // The transport's connect timer can expire before the page budget.
        // The original cancellation token remains in charge of both attempts.
        catch (Exception ex) when (mayRetry && !ct.IsCancellationRequested && TransportInterrupted(ex)) { }
        await Task.Delay(240, ct);
        using var again = new HttpRequestMessage(HttpMethod.Get, request.RequestUri);
        foreach (var header in request.Headers) again.Headers.TryAddWithoutValidation(header.Key, header.Value);
        return await http.SendAsync(again, HttpCompletionOption.ResponseHeadersRead, ct);
    }

    // Every redirect is checked before issuing the next request. Keep the final origin for relative URLs.
    private static async Task<HttpResponseMessage> OpenAsync(string address, HttpClient http, PlaybackHeaders headers,
        CancellationToken ct)
    {
        for (int hop = 0; hop <= 3; hop++)
        {
            ct.ThrowIfCancellationRequested();
            if (!RuleClient.PlaybackHttps(address, out var target))
                throw new InvalidDataException("线路不是公开 HTTPS 地址。");
            using var request = headers.Get(target);
            var response = await SendForHeaders(http, request, true, ct);
            response.RequestMessage ??= request;
            if ((int)response.StatusCode is 301 or 302 or 303 or 307 or 308 &&
                response.Headers.Location is { } location && Uri.TryCreate(target, location, out var redirected))
            {
                address = redirected.AbsoluteUri;
                response.Dispose();
                continue;
            }
            try { return response.EnsureSuccessStatusCode(); }
            catch { response.Dispose(); throw; }
        }
        throw new InvalidDataException("线路跳转次数过多。");
    }

    internal static async Task<string> DirectAsync(string address, CancellationToken ct, HttpClient? transport = null,
        PlaybackHeaders headers = default)
    {
        using var response = await OpenAsync(address, transport ?? PublicClient.Value, headers, ct);
        var target = response.RequestMessage!.RequestUri!;
        if (!await ConfirmMediaAsync(response, target, ct))
            throw new InvalidDataException("线路没有返回视频或清单。");
        return target.AbsoluteUri;
    }

    // Trust neither a filename nor a successful HTTP status on its own.
    // Some embedded players serve extensionless playlists as plain text or binary files.
    private static async Task<bool> ConfirmMediaAsync(HttpResponseMessage response, Uri url, CancellationToken ct)
    {
        var type = response.Content.Headers.ContentType?.MediaType?.ToLowerInvariant();
        bool playlist = url.AbsolutePath.EndsWith(".m3u8", StringComparison.OrdinalIgnoreCase) ||
            type?.Contains("mpegurl", StringComparison.OrdinalIgnoreCase) == true;
        bool generic = type is null or "application/octet-stream" or "binary/octet-stream" or "text/plain";
        if (!generic && !playlist && !IsAttachment(response)) return IsMedia(response, url);
        if (type is "application/dash+xml" || generic && url.AbsolutePath.EndsWith(".mpd", StringComparison.OrdinalIgnoreCase))
            return !IsAttachment(response);
        var header = await SignatureAsync(response.Content, ct);
        return header == Signature.Hls || !playlist && header == Signature.Video;
    }

    public static async Task<string> SelfTestAsync(string root, CancellationToken ct = default)
    {
        using var client = new HttpClient(new OfflineSource());
        return (await ResolveCoreAsync(OfflineSource.Page, root, client, default, 0, ct)).Url;
    }

    internal static async Task<ResolvedMedia> ResolveCoreAsync(string pageUrl, string root, HttpClient http,
        PlaybackHeaders headers, int height, CancellationToken ct)
    {
        ct.ThrowIfCancellationRequested();
        if (!RuleClient.PublicHttps(pageUrl, out _))
            throw new InvalidDataException("播放页必须使用公网 HTTPS 地址。");
        if (SynchronizationContext.Current is not DispatcherSynchronizationContext)
            throw new InvalidOperationException("请在窗口线程打开播放页。");

        using var deadline = CancellationTokenSource.CreateLinkedTokenSource(ct);
        deadline.CancelAfter(TimeSpan.FromSeconds(18));
        var token = deadline.Token;
        try
        {
            byte[] html;
            string pagePolicy;
            Uri page;
            using (var response = await OpenAsync(pageUrl, http, headers, token))
            {
                page = response.RequestMessage!.RequestUri!;
                pagePolicy = PolicyHeaders(response);
                if (response.Content.Headers.ContentType?.MediaType?.ToLowerInvariant() is not ("text/html" or "application/xhtml+xml") &&
                    await ConfirmMediaAsync(response, page, token))
                    return new(page.AbsoluteUri);
                if (IsAttachment(response) ||
                    response.Content.Headers.ContentType?.MediaType?.ToLowerInvariant() is not ("text/html" or "application/xhtml+xml"))
                    throw new InvalidDataException("此地址没有返回公开播放页或可识别的视频。");
                await response.Content.LoadIntoBufferAsync(MaxHtmlBytes, token);
                html = await response.Content.ReadAsByteArrayAsync(token);
            }

            var links = await Task.Run(() => StaticLinks(html, page, height), token);
            foreach (var link in links)
            {
                try { return new(await DirectAsync(link, token, http, headers), MultipleFiles: links.Length > 1); }
                catch (Exception ex) when (!token.IsCancellationRequested &&
                    (ex is HttpRequestException or InvalidDataException || TransportInterrupted(ex))) { }
            }
            // A dynamic player may create an iframe or use MSE without any video[src].
            return await InspectAsync(page, html, pagePolicy, root, http, headers, token).WaitAsync(token);
        }
        catch (OperationCanceledException ex) when (!ct.IsCancellationRequested)
        {
            throw new TimeoutException("播放页未发出可用的视频请求，请换一个来源。", ex);
        }
        catch (Exception ex) when (ex is WebView2RuntimeNotFoundException or DllNotFoundException or NotImplementedException or COMException)
        {
            throw new InvalidDataException("无法打开隔离播放页，请检查 Microsoft Edge WebView2 运行时。", ex);
        }
    }

    private static string[] StaticLinks(byte[] html, Uri page, int limit)
    {
        var doc = new HtmlAgilityPack.HtmlDocument { OptionReadEncoding = false, OptionMaxNestedChildNodes = 160 };
        try { doc.LoadHtml(Encoding.UTF8.GetString(html)); }
        catch (Exception ex) when (ex.GetType() == typeof(Exception) || ex is ApplicationException or System.Xml.XmlException)
        { throw new InvalidDataException("无法读取播放页。", ex); }

        static string Attr(HtmlAgilityPack.HtmlNode tag, string name) =>
            WebUtility.HtmlDecode(tag.GetAttributeValue(name, "")).Trim();
        if (doc.DocumentNode.SelectSingleNode("//base[@href]") is { } tag)
        {
            if (!Uri.TryCreate(page, Attr(tag, "href"), out var declared) || !RuleClient.PlaybackHttps(declared.AbsoluteUri, out _))
                throw new InvalidDataException("播放页指定了不支持的基础地址。");
            page = declared;
        }
        var nodes = doc.DocumentNode.SelectNodes("//video[@src] | //video//source[@src]");
        if (nodes == null) return [];
        var choices = new List<(string Url, int Rank)>();
        foreach (var node in nodes.Take(24))
        {
            string raw = Attr(node, "src");
            if (raw.Length is 0 or > 16384 || raw.Contains('\\') || raw.Any(char.IsControl) ||
                !Uri.TryCreate(page, raw, out var url) || !RuleClient.PlaybackHttps(url.AbsoluteUri, out _)) continue;
            int size = 0;
            foreach (var key in new[] { "size", "res", "data-height", "label" })
                if (int.TryParse(Attr(node, key).TrimEnd('p', 'P'), out size) && size is > 0 and <= 8640) break;
            if (size is < 0 or > 8640) size = 0;
            int rank = limit > 0 && size > limit ? -size : size;
            if (size == 0 && Path.GetExtension(url.AbsolutePath).ToLowerInvariant() is ".m3u8" or ".mpd") rank = 10000;
            choices.Add((url.AbsoluteUri, rank));
        }
        return choices.OrderByDescending(x => x.Rank).Select(x => x.Url).Distinct().Take(8).ToArray();
    }

    private enum Signature { Unknown, Hls, Video }

    internal static async Task<bool> IsVideoContainerAsync(HttpContent content, CancellationToken ct) =>
        await SignatureAsync(content, ct) == Signature.Video;

    private static async Task<Signature> SignatureAsync(HttpContent content, CancellationToken ct)
    {
        var input = await content.ReadAsStreamAsync(ct);
        byte[] bytes = new byte[32];
        int n = await input.ReadAtLeastAsync(bytes, 16, throwOnEndOfStream: false, ct);
        if (PlaylistPrefix(bytes, n)) return Signature.Hls;
        if (n >= 12 && (bytes.AsSpan(4, 4).SequenceEqual("ftyp"u8) ||
            bytes.AsSpan(0, 4).SequenceEqual(new byte[] { 0x1a, 0x45, 0xdf, 0xa3 }) ||
            bytes.AsSpan(0, 4).SequenceEqual("RIFF"u8) && bytes.AsSpan(8, 4).SequenceEqual("AVI "u8)))
            return Signature.Video;
        return Signature.Unknown;
    }

    private static bool PlaylistPrefix(byte[] bytes, int count) =>
        Encoding.UTF8.GetString(bytes, 0, Math.Min(count, 32)).TrimStart('\uFEFF', ' ', '\r', '\n', '\t')
            .StartsWith("#EXTM3U", StringComparison.Ordinal);

    private static bool IsAttachment(HttpResponseMessage response) =>
        string.Equals(response.Content.Headers.ContentDisposition?.DispositionType, "attachment",
                      StringComparison.OrdinalIgnoreCase);

    private static bool IsMedia(HttpResponseMessage response, Uri url)
    {
        if (IsAttachment(response)) return false;
        var type = response.Content.Headers.ContentType?.MediaType?.ToLowerInvariant();
        return type is "video/mp4" or "video/webm" or "video/x-matroska" or "video/quicktime" or
            "video/mpeg" or "video/x-m4v" or "video/x-msvideo" or "application/vnd.apple.mpegurl" or "application/x-mpegurl" or
            "application/dash+xml" or "application/mpegurl" or "video/mp2t" or "audio/mpegurl" or "audio/x-mpegurl" ||
            (type is "application/octet-stream" or "binary/octet-stream" or "text/plain" or null &&
                Path.GetExtension(url.AbsolutePath).ToLowerInvariant() is
                ".mp4" or ".m4v" or ".mkv" or ".webm" or ".mov" or ".m3u8" or ".mpd");
    }

    public static async Task ClearSessionAsync(string root)
    {
        string path = Path.GetFullPath(Path.Combine(root, "WebMedia"));
        if (!Directory.Exists(path)) return;
        if ((File.GetAttributes(path) & FileAttributes.ReparsePoint) != 0) throw new IOException("不能清理链接。");
        var environment = await EnvironmentFor(path);
        var options = environment.CreateCoreWebView2ControllerOptions();
        options.ProfileName = "KazumiMedia";
        options.IsInPrivateModeEnabled = true;
        using var host = new HwndSource(new HwndSourceParameters("Kazumi.ClearMedia") { WindowStyle = 0, Width = 16, Height = 16 });
        var controller = await environment.CreateCoreWebView2ControllerAsync(host.Handle, options);
        try
        {
            controller.IsVisible = false;
            var profile = controller.CoreWebView2.Profile;
            if (!profile.IsInPrivateModeEnabled) throw new InvalidDataException("未打开专用会话。");
            await profile.ClearBrowsingDataAsync();
        }
        finally { controller.Close(); }
    }

    private static Task<CoreWebView2Environment> EnvironmentFor(string path)
    {
        // Every permitted request is supplied by our DNS-pinned client. Fail closed for traffic
        // outside the WebResourceRequested surface (including browser prediction and WebRTC).
        var options = new CoreWebView2EnvironmentOptions(
            "--disable-background-networking --disable-quic --force-webrtc-ip-handling-policy=disable_non_proxied_udp " +
            "--proxy-server=http://blocked.invalid:1 --proxy-bypass-list=<-loopback> --host-resolver-rules=\"MAP * ~NOTFOUND\"");
        return CoreWebView2Environment.CreateAsync(userDataFolder: path, options: options);
    }

    private static void ConfigureWebsite(CoreWebView2 web, string? userAgent)
    {
        if (!web.Profile.IsInPrivateModeEnabled)
            throw new InvalidDataException("无法创建 InPrivate 播放会话。");
        web.IsMuted = true;
        var settings = web.Settings;
        settings.IsWebMessageEnabled = false;
        settings.AreHostObjectsAllowed = false;
        settings.AreDefaultScriptDialogsEnabled = false;
        settings.AreDefaultContextMenusEnabled = false;
        settings.AreDevToolsEnabled = false;
        settings.IsBuiltInErrorPageEnabled = false;
        settings.IsPasswordAutosaveEnabled = false;
        settings.IsGeneralAutofillEnabled = false;
        if (userAgent is { } agent && agent != BuildInfo.UserAgent) settings.UserAgent = agent;
        web.NewWindowRequested += (_, e) => e.Handled = true;
        web.LaunchingExternalUriScheme += (_, e) => e.Cancel = true;
        web.DownloadStarting += (_, e) => e.Cancel = true;
        web.BasicAuthenticationRequested += (_, e) => e.Cancel = true;
        web.ClientCertificateRequested += (_, e) => { e.Cancel = true; e.Handled = true; };
        web.PermissionRequested += (_, e) => e.State = CoreWebView2PermissionState.Deny;
    }

    private static async Task<ResolvedMedia> InspectAsync(Uri page, byte[] html, string pagePolicy, string root, HttpClient http,
        PlaybackHeaders headers, CancellationToken ct)
    {
        var environment = await EnvironmentFor(Path.GetFullPath(Path.Combine(root, "WebMedia")));
        ct.ThrowIfCancellationRequested();
        var options = environment.CreateCoreWebView2ControllerOptions();
        options.ProfileName = "KazumiMedia";
        options.IsInPrivateModeEnabled = true;
        // Do not let the user's display scale shrink a responsive desktop player
        // into a phone-sized viewport before it chooses its video stream.
        const int width = 1280, height = 720;
        using var host = new HwndSource(new HwndSourceParameters("Kazumi.Media")
        {
            WindowStyle = 0, Width = width, Height = height
        });
        var controller = await environment.CreateCoreWebView2ControllerAsync(host.Handle, options);
        using var session = CancellationTokenSource.CreateLinkedTokenSource(ct);
        try
        {
            ct.ThrowIfCancellationRequested();
            controller.ShouldDetectMonitorScaleChanges = false;
            controller.RasterizationScale = 1;
            controller.Bounds = new System.Drawing.Rectangle(0, 0, width, height);
            var web = controller.CoreWebView2;
            ConfigureWebsite(web, headers.UserAgent);
            controller.IsVisible = true;

            var requests = new PageRequests(http, page, html, pagePolicy, headers, environment, session.Token);
            bool first = true;
            web.NavigationStarting += (_, e) =>
            {
                if (!first || !Uri.TryCreate(e.Uri, UriKind.Absolute, out var actual) || actual != page) e.Cancel = true;
                first = false;
            };
            web.FrameNavigationStarting += (sender, e) =>
                e.Cancel = e.Uri != "about:blank" && !RuleClient.PlaybackHttps(e.Uri, out _);
            web.NavigationCompleted += (_, e) =>
            {
                if (!e.IsSuccess) requests.Failed();
            };
            web.ProcessFailed += (_, _) => requests.Failed();
            web.AddWebResourceRequestedFilter("*", CoreWebView2WebResourceContext.All,
                CoreWebView2WebResourceRequestSourceKinds.All);
            web.WebResourceRequested += requests.Handle;
            await web.AddScriptToExecuteOnDocumentCreatedAsync("""
                document.addEventListener('DOMContentLoaded', () => {
                    const prepare = () => {
                        for (const movie of document.querySelectorAll('video')) {
                            movie.muted = true;
                            movie.preload = 'metadata';
                        }
                    };
                    prepare();
                    const observer = new MutationObserver(prepare);
                    observer.observe(document, {childList: true, subtree: true});
                    setTimeout(() => observer.disconnect(), 10000);
                }, {once: true});
                """);
            web.Navigate(page.AbsoluteUri);
            return await requests.Media.WaitAsync(ct);
        }
        finally
        {
            session.Cancel();
            controller.Close();
        }
    }

    private sealed class OfflineSource : HttpMessageHandler
    {
        internal const string Page = "https://media.invalid/show/index.html";
        protected override Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken ct)
        {
            ct.ThrowIfCancellationRequested();
            HttpContent content = request.RequestUri?.AbsoluteUri switch
            {
                Page => new StringContent("""
                    <!doctype html><iframe src="/embed"></iframe>
                    """, Encoding.UTF8, "text/html"),
                "https://media.invalid/embed" => new StringContent("""
                    <!doctype html><script>
                        fetch('https://127.0.0.1/private').catch(() => {});
                        fetch('/show/denied.mp4').finally(() => fetch('/stream?part=2&q=hd'));
                    </script>
                    """, Encoding.UTF8, "text/html"),
                "https://media.invalid/show/denied.mp4" => new StringContent("Not media", Encoding.UTF8, "text/html"),
                "https://media.invalid/stream?part=2&q=hd" => new StringContent("", Encoding.UTF8, "video/mp4"),
                _ => throw new InvalidDataException("网页解析自测出现了未预期的请求。")
            };
            return Task.FromResult(new HttpResponseMessage(HttpStatusCode.OK) { Content = content });
        }
    }
}
