using System.Net;
using System.Runtime.InteropServices;
using System.Text;
using System.Text.Json;
using System.Windows.Interop;
using System.Windows.Threading;
using Microsoft.Web.WebView2.Core;

namespace Kazumi;

/// <summary>
/// Reads ordinary, unauthenticated HTML video elements. Only the app's public-address
/// HTTP client may fetch pages and inspect response headers. The browser sees a local
/// copy under an inert origin, with all external requests and page scripts disabled.
/// </summary>
public static class WebMediaResolver
{
    private const string DocumentUrl = "https://resolver.invalid/document";
    private const int MaxHtmlBytes = 2 * 1024 * 1024;
    private static readonly Lazy<HttpClient> PublicClient = new(RuleClient.CreatePublicClient);

    public static Task<string> ResolveAsync(string pageUrl, string root, CancellationToken ct = default) =>
        ResolveCoreAsync(pageUrl, root, PublicClient.Value, ct);

    // A rule may include both HTML and HLS lines. Check only headers before
    // passing an automatic candidate to VLC. Revalidate every redirect.
    internal static async Task<string> DirectAsync(string address, CancellationToken ct, HttpClient? transport = null)
    {
        for (int hop = 0; hop <= 2; hop++)
        {
            ct.ThrowIfCancellationRequested();
            if (!RuleClient.PublicHttps(address, out var target))
                throw new InvalidDataException("线路不是公开 HTTPS 地址。");
            using var request = new HttpRequestMessage(HttpMethod.Get, target);
            request.Headers.UserAgent.ParseAdd(BuildInfo.UserAgent);
            using var response = await (transport ?? PublicClient.Value).SendAsync(request, HttpCompletionOption.ResponseHeadersRead, ct);
            if ((int)response.StatusCode is 301 or 302 or 303 or 307 or 308 &&
                response.Headers.Location is { } location && Uri.TryCreate(target, location, out var redirected))
            {
                address = redirected.AbsoluteUri;
                continue;
            }
            response.EnsureSuccessStatusCode();
            if (IsMedia(response, target)) return target.AbsoluteUri;
            throw new InvalidDataException("此线路没有返回可播放的音视频或清单。");
        }
        throw new InvalidDataException("线路跳转次数过多。");
    }

    /// <summary>Exercises the production parser with synthetic responses, without requesting any site.</summary>
    public static async Task<string> SelfTestAsync(string root, CancellationToken ct = default)
    {
        using var client = new HttpClient(new OfflineSource());
        return await ResolveCoreAsync(OfflineSource.Page, root, client, ct);
    }

    private static async Task<string> ResolveCoreAsync(string pageUrl, string root, HttpClient http, CancellationToken ct)
    {
        ct.ThrowIfCancellationRequested();
        if (string.IsNullOrWhiteSpace(pageUrl) || !RuleClient.PublicHttps(pageUrl, out var page) || page == null)
            throw new InvalidDataException("播放页必须使用公网 HTTPS 地址。");
        if (SynchronizationContext.Current is not DispatcherSynchronizationContext)
            throw new InvalidOperationException("请在窗口线程打开播放页。");

        using var deadline = CancellationTokenSource.CreateLinkedTokenSource(ct);
        deadline.CancelAfter(TimeSpan.FromSeconds(20));
        var token = deadline.Token;
        try
        {
            byte[] html;
            using (var response = await http.GetAsync(page, HttpCompletionOption.ResponseHeadersRead, token))
            {
                response.EnsureSuccessStatusCode();
                if (IsMedia(response, page)) return page.AbsoluteUri;
                if (IsAttachment(response) ||
                    response.Content.Headers.ContentType?.MediaType?.ToLowerInvariant() is not ("text/html" or "application/xhtml+xml"))
                    throw new InvalidDataException("此地址没有返回公开播放页或可识别的视频。");
                await response.Content.LoadIntoBufferAsync(MaxHtmlBytes, token);
                html = await response.Content.ReadAsByteArrayAsync(token);
            }

            // Controller initialization has no cancellation overload. If the caller leaves
            // first, InspectAsync still owns and closes the controller as soon as it arrives.
            var links = await InspectAsync(html, root, token).WaitAsync(token);
            if (links.Length < 2) throw new InvalidDataException("未找到公开的 video 或 source 地址。");
            if (links[0].Length > 0)
            {
                if (!Uri.TryCreate(page, links[0], out var declaredBase) ||
                    !RuleClient.PublicHttps(declaredBase.AbsoluteUri, out _))
                    throw new InvalidDataException("播放页指定了不支持的基础地址。");
                page = declaredBase;
            }

            HashSet<string> requested = new(StringComparer.Ordinal);
            foreach (var link in links.Skip(1))
            {
                token.ThrowIfCancellationRequested();
                if (link.Contains('\\') || link.Any(char.IsControl) ||
                    !Uri.TryCreate(page, link, out var candidate) ||
                    !RuleClient.PublicHttps(candidate.AbsoluteUri, out _) ||
                    !requested.Add(candidate.AbsoluteUri)) continue;
                try
                {
                    // Inspect headers only. Do not transfer browser cookies, auth or arbitrary headers.
                    using var media = await http.GetAsync(candidate, HttpCompletionOption.ResponseHeadersRead, token);
                    if (media.IsSuccessStatusCode && IsMedia(media, candidate))
                        return candidate.AbsoluteUri;
                }
                catch (HttpRequestException) { /* An alternate <source> may still be usable. */ }
            }
            throw new InvalidDataException("未找到可直接播放的公开 HTTPS 视频，请尝试其他线路。");
        }
        catch (OperationCanceledException ex) when (!ct.IsCancellationRequested)
        {
            throw new TimeoutException("播放页解析超时，请重试或换一条线路。", ex);
        }
        catch (Exception ex) when (ex is WebView2RuntimeNotFoundException or DllNotFoundException or NotImplementedException or COMException)
        {
            throw new InvalidDataException("无法打开隔离播放页，请检查 Microsoft Edge WebView2 运行时。", ex);
        }
    }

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
        var environment = await CoreWebView2Environment.CreateAsync(userDataFolder: path);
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

    private static async Task<string[]> InspectAsync(byte[] html, string root, CancellationToken ct)
    {
        var environment = await CoreWebView2Environment.CreateAsync(
            userDataFolder: Path.GetFullPath(Path.Combine(root, "WebMedia")));
        ct.ThrowIfCancellationRequested();
        var options = environment.CreateCoreWebView2ControllerOptions();
        options.ProfileName = "KazumiMedia";
        options.IsInPrivateModeEnabled = true;
        using var host = new HwndSource(new HwndSourceParameters("Kazumi.Media")
        {
            WindowStyle = 0, Width = 16, Height = 16
        });
        var controller = await environment.CreateCoreWebView2ControllerAsync(host.Handle, options);
        try
        {
            ct.ThrowIfCancellationRequested();
            controller.IsVisible = false;
            var web = controller.CoreWebView2;
            if (!web.Profile.IsInPrivateModeEnabled)
                throw new InvalidDataException("无法创建 InPrivate 播放会话。");
            web.IsMuted = true;
            var settings = web.Settings;
            settings.IsScriptEnabled = false;
            settings.IsWebMessageEnabled = false;
            settings.AreHostObjectsAllowed = false;
            settings.AreDefaultScriptDialogsEnabled = false;
            settings.AreDefaultContextMenusEnabled = false;
            settings.AreDevToolsEnabled = false;
            settings.IsBuiltInErrorPageEnabled = false;
            settings.IsPasswordAutosaveEnabled = false;
            settings.IsGeneralAutofillEnabled = false;

            web.NewWindowRequested += (_, e) => e.Handled = true;
            web.LaunchingExternalUriScheme += (_, e) => e.Cancel = true;
            web.DownloadStarting += (_, e) => e.Cancel = true;
            web.BasicAuthenticationRequested += (_, e) => e.Cancel = true;
            web.ClientCertificateRequested += (_, e) => { e.Cancel = true; e.Handled = true; };
            web.PermissionRequested += (_, e) => e.State = CoreWebView2PermissionState.Deny;
            web.FrameNavigationStarting += (_, e) => e.Cancel = true;

            var loaded = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
            ulong? navigation = null;
            web.NavigationStarting += (_, e) =>
            {
                if (navigation != null || e.Uri != DocumentUrl) e.Cancel = true;
                else navigation = e.NavigationId;
            };
            web.NavigationCompleted += (_, e) =>
            {
                if (navigation != e.NavigationId) return;
                if (e.IsSuccess) loaded.TrySetResult();
                else loaded.TrySetException(new InvalidDataException("播放页载入失败。"));
            };
            web.ProcessFailed += (_, _) => loaded.TrySetException(new InvalidDataException("网页解析进程已退出。"));
            web.AddWebResourceRequestedFilter("*", CoreWebView2WebResourceContext.All,
                CoreWebView2WebResourceRequestSourceKinds.All);
            web.WebResourceRequested += (_, e) =>
            {
                e.Response = e.ResourceContext == CoreWebView2WebResourceContext.Document &&
                             e.Request.Method == "GET" && e.Request.Uri == DocumentUrl
                    ? environment.CreateWebResourceResponse(new MemoryStream(html, writable: false), 200, "OK",
                        "Content-Type: text/html; charset=utf-8\r\nCache-Control: no-store\r\n" +
                        "X-DNS-Prefetch-Control: off\r\nContent-Security-Policy: default-src 'none'; " +
                        "base-uri 'none'; form-action 'none'; frame-ancestors 'none'; sandbox")
                    : environment.CreateWebResourceResponse(null, 403, "Forbidden", "Cache-Control: no-store");
            };

            web.Navigate(DocumentUrl);
            await loaded.Task.WaitAsync(ct);
            if (web.Source != DocumentUrl) throw new InvalidDataException("已阻止播放页跳转。");
            // Only this fixed host-side DOM query runs. No page or rule code is evaluated.
            string json = await web.ExecuteScriptAsync("""
                (() => {
                    const base = document.querySelector('base[href]')?.getAttribute('href') || '';
                    const links = [base.length <= 16384 ? base : ''];
                    for (const tag of document.querySelectorAll('video[src], video source[src]')) {
                        const src = tag.getAttribute('src')?.trim();
                        if (src && src.length <= 16384) links.push(src);
                        if (links.length >= 9) break;
                    }
                    return links;
                })()
                """).WaitAsync(ct);
            ct.ThrowIfCancellationRequested();
            return JsonSerializer.Deserialize<string[]>(json) ?? [];
        }
        finally { controller.Close(); }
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
                    <!doctype html><video src="https://127.0.0.1/private"></video>
                    <video><source src="denied.mp4"><source src="../stream?part=2&amp;q=hd"></video>
                    <script>document.body.innerHTML = ''</script>
                    """, Encoding.UTF8, "text/html"),
                "https://media.invalid/show/denied.mp4" => new StringContent("Not media", Encoding.UTF8, "text/html"),
                "https://media.invalid/stream?part=2&q=hd" => new StringContent("", Encoding.UTF8, "video/mp4"),
                _ => throw new InvalidDataException("网页解析自测出现了未预期的请求。")
            };
            return Task.FromResult(new HttpResponseMessage(HttpStatusCode.OK) { Content = content });
        }
    }
}
