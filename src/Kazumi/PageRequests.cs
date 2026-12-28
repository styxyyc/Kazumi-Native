using System.Runtime.InteropServices;
using System.Text;
using Microsoft.Web.WebView2.Core;
using Kind = Microsoft.Web.WebView2.Core.CoreWebView2WebResourceContext;

namespace Kazumi;

public static partial class WebMediaResolver
{
    private static async Task<string?> PublicPlayerLink(byte[] body, HttpClient http, PlaybackHeaders headers,
        CancellationToken token)
    {
        // Some embedded players still advertise the old HTTP spelling of their public
        // media URL. Never send it in cleartext. Accept only a validated TLS response.
        if (body.Length > 16384 || !body.AsSpan().TrimStart((byte)' ').StartsWith("{"u8)) return null;
        try
        {
            using var json = System.Text.Json.JsonDocument.Parse(body);
            var value = json.RootElement;
            if (value.ValueKind != System.Text.Json.JsonValueKind.Object ||
                !value.TryGetProperty("url", out var field) || field.ValueKind != System.Text.Json.JsonValueKind.String ||
                !Uri.TryCreate(field.GetString(), UriKind.Absolute, out var uri) ||
                uri.UserInfo.Length != 0 || uri.Fragment.Length != 0) return null;
            var secure = uri.Scheme == "http" && uri.IsDefaultPort
                ? new UriBuilder(uri) { Scheme = "https", Port = -1 }.Uri : uri;
            if (uri.Scheme == "https" && Path.GetExtension(uri.AbsolutePath).ToLowerInvariant()
                is not (".m3u8" or ".mp4" or ".mpd" or ".webm" or ".mkv")) return null;
            if (!RuleClient.PlaybackHttps(secure.AbsoluteUri, out _)) return null;
            return await DirectAsync(secure.AbsoluteUri, token, http, headers);
        }
        catch (Exception ex) when (!token.IsCancellationRequested &&
            (SourceDiscovery.Recoverable(ex) || ex is UriFormatException)) { return null; }
    }

    private static string PolicyHeaders(HttpResponseMessage response)
    {
        // Preserve the server's cross-origin, embedding and script restrictions.
        var extra = new StringBuilder();
        foreach (string name in new[] { "Access-Control-Allow-Origin", "Access-Control-Allow-Headers",
            "Access-Control-Allow-Methods", "Access-Control-Expose-Headers", "Content-Security-Policy",
            "Cross-Origin-Resource-Policy", "X-Content-Type-Options", "X-Frame-Options" })
            if (response.Headers.TryGetValues(name, out var values))
                foreach (var value in values)
                    if (!value.Any(char.IsControl)) extra.Append(name).Append(": ").Append(value).Append("\r\n");
        return extra.ToString();
    }

    // Give the page its real HTTPS origin, but not the browser's network stack or cookie jar.
    // The WebView sees HTML, scripts and small player responses. Video is opened only by VLC.
    private sealed class PageRequests(HttpClient http, Uri page, byte[] html, string pagePolicy, PlaybackHeaders headers,
        CoreWebView2Environment environment, CancellationToken token)
    {
        private readonly TaskCompletionSource<ResolvedMedia> result = new(TaskCreationOptions.RunContinuationsAsynchronously);
        private readonly HashSet<string> embeds = new(StringComparer.OrdinalIgnoreCase);
        private int count, frames, posts, total, pending, activity;
        private Exception? rejected;
        private bool opened;
        internal Task<ResolvedMedia> Media => result.Task;
        internal void Failed() => result.TrySetException(new InvalidDataException("网页播放器加载失败。"));

        // A failed media request may trigger another URL in the site's own player.
        // Give it a short grace period, and never abandon another in-flight request.
        private async Task FinishIfIdle(int version, Exception failure)
        {
            try
            {
                await Task.Delay(2500, token);
                if (version == activity && pending == 0 && !token.IsCancellationRequested)
                    result.TrySetException(failure);
            }
            catch (OperationCanceledException) when (token.IsCancellationRequested) { }
        }

        private const string Policy = "Cache-Control: no-store\r\nX-DNS-Prefetch-Control: off\r\n" +
            "Referrer-Policy: origin\r\nContent-Security-Policy: default-src 'none'; " +
            "base-uri 'self'; form-action 'none'; object-src 'none'; worker-src 'none'; " +
            "script-src https: 'unsafe-inline' 'unsafe-eval'; style-src 'unsafe-inline'; frame-src https:; " +
            "connect-src https:; media-src https: blob:; img-src data:; sandbox allow-scripts allow-same-origin\r\n";

        private CoreWebView2WebResourceResponse Reply(byte[]? bytes = null, string type = "text/plain",
            string extra = "", int status = 200) =>
            environment.CreateWebResourceResponse(bytes == null ? null : new MemoryStream(bytes, false), status,
                status == 200 ? "OK" : status == 403 ? "Forbidden" : status >= 400 ? "Request failed" : "Redirect",
                Policy + "Content-Type: " + type + "\r\n" + extra);

        public async void Handle(object? sender, CoreWebView2WebResourceRequestedEventArgs e)
        {
            CoreWebView2Deferral? deferral = null;
            bool mediaRequest = false;
            try
            {
                // Keep a deny response even if a network operation fails or the window is closed.
                e.Response = Reply(status: 403);
                var kind = e.ResourceContext;
                var request = e.Request;
                if (token.IsCancellationRequested || result.Task.IsCompleted || request.Method is not ("GET" or "POST" or "OPTIONS") ||
                    !RuleClient.PlaybackHttps(request.Uri, out var url)) return;
                if (url.IdnHost is "static.cloudflareinsights.com" or "www.googletagmanager.com" or "www.google-analytics.com" or "hm.baidu.com" or "hmcdn.baidu.com")
                {
                    e.Response = Reply([], "application/javascript");
                    return;
                }
                if (kind == Kind.Document && url == page && !opened)
                {
                    opened = true;
                    e.Response = Reply(html, "text/html; charset=utf-8", pagePolicy);
                    return;
                }
                if (kind is not (Kind.Document or Kind.Script or Kind.XmlHttpRequest or Kind.Fetch or Kind.Media or Kind.Other)
                    || kind == Kind.Document && ++frames > 5 || ++count > 64) return;
                deferral = e.GetDeferral();
                activity++;
                pending++;
                using var get = headers.Get(url);
                if (request.Method == "OPTIONS")
                {
                    if (!request.Headers.Contains("Access-Control-Request-Method")) return;
                    var method = request.Headers.GetHeader("Access-Control-Request-Method");
                    if (method is not ("GET" or "POST")) return;
                    get.Method = HttpMethod.Options;
                    get.Headers.TryAddWithoutValidation("Access-Control-Request-Method", method);
                    if (request.Headers.Contains("Access-Control-Request-Headers"))
                    {
                        var names = request.Headers.GetHeader("Access-Control-Request-Headers");
                        if (names.Length > 512 || names.Any(c => !char.IsAsciiLetterOrDigit(c) && c is not ('-' or ',' or ' '))) return;
                        get.Headers.TryAddWithoutValidation("Access-Control-Request-Headers", names);
                    }
                }
                if (request.Method == "POST")
                {
                    // Only small, same-origin player API calls initiated from an already-loaded
                    // embedded frame. No site-wide form posts, credentials, uploads, or analytics.
                    if (kind is not (Kind.Fetch or Kind.XmlHttpRequest) || ++posts > 6 ||
                        !embeds.Contains(url.Authority) || request.Content is not { } input ||
                        !request.Headers.Contains("Origin") || !RuleClient.PlaybackHttps(request.Headers.GetHeader("Origin"), out var src) ||
                        src.Authority != url.Authority || !request.Headers.Contains("Content-Type")) return;
                    var typeName = request.Headers.GetHeader("Content-Type").Split(';')[0].Trim().ToLowerInvariant();
                    if (typeName is not ("application/json" or "application/x-www-form-urlencoded" or "text/plain" or "application/x-protobuf" or "application/protobuf")) return;
                    if (input.CanSeek) input.Position = 0;
                    var buffer = new byte[16385];
                    int bytes = input.ReadAtLeast(buffer, buffer.Length, throwOnEndOfStream: false);
                    if (bytes == 0 || bytes == buffer.Length) return;
                    get.Method = HttpMethod.Post;
                    get.Content = new ByteArrayContent(buffer, 0, bytes);
                    get.Content.Headers.ContentType = new(typeName);
                    if (request.Headers.Contains("X-Requested-With") &&
                        request.Headers.GetHeader("X-Requested-With") == "XMLHttpRequest")
                        get.Headers.TryAddWithoutValidation("X-Requested-With", "XMLHttpRequest");
                }
                if (headers.Referer == null && request.Headers.Contains("Referer") &&
                    RuleClient.PlaybackHttps(request.Headers.GetHeader("Referer"), out var parent))
                    get.Headers.Referrer = new Uri(parent.GetLeftPart(UriPartial.Authority));
                if (request.Headers.Contains("Origin") && RuleClient.PlaybackHttps(request.Headers.GetHeader("Origin"), out var origin))
                    get.Headers.TryAddWithoutValidation("Origin", origin.GetLeftPart(UriPartial.Authority));
                if (headers.UserAgent is null || headers.UserAgent == BuildInfo.UserAgent)
                {
                    get.Headers.Remove("User-Agent");
                    get.Headers.TryAddWithoutValidation("User-Agent", request.Headers.Contains("User-Agent")
                        ? request.Headers.GetHeader("User-Agent") : BuildInfo.UserAgent);
                }
                bool mediaRead = kind == Kind.Media || kind is Kind.XmlHttpRequest or Kind.Fetch &&
                    Path.GetExtension(url.AbsolutePath).ToLowerInvariant() is ".m3u8" or ".mpd" or ".mp4" or ".webm" or ".mkv";
                mediaRequest = mediaRead || get.Method == HttpMethod.Post && embeds.Contains(url.Authority);
                using var response = await SendForHeaders(http, get, mediaRead || kind == Kind.Document, token);
                token.ThrowIfCancellationRequested();
                if ((int)response.StatusCode is 301 or 302 or 303 or 307 or 308 &&
                    response.Headers.Location is { } location && Uri.TryCreate(url, location, out var next) &&
                    RuleClient.PlaybackHttps(next.AbsoluteUri, out _))
                {
                    if (get.Method == HttpMethod.Get && kind is Kind.Fetch or Kind.XmlHttpRequest or Kind.Media)
                    {
                        try
                        {
                            var direct = await DirectAsync(next.AbsoluteUri, token, http, headers);
                            result.TrySetResult(new(direct));
                            return;
                        }
                        catch (Exception ex) when (ex is InvalidDataException or HttpRequestException) { }
                    }
                    e.Response = Reply(extra: "Location: " + next.AbsoluteUri + "\r\n", status: (int)response.StatusCode);
                    return;
                }
                if (!response.IsSuccessStatusCode)
                {
                    int code = (int)response.StatusCode;
                    if (code >= 400)
                    {
                        if (mediaRequest)
                            rejected = new HttpRequestException("网页播放器的媒体请求未成功。", null, response.StatusCode);
                        // Relay the real status so a player can choose its own fallback.
                        // Do not render an error document or replay a failed POST.
                        e.Response = Reply(extra: PolicyHeaders(response), status: code);
                    }
                    return;
                }
                if (get.Method == HttpMethod.Post) rejected = null;
                string type = response.Content.Headers.ContentType?.MediaType?.ToLowerInvariant() ?? "";
                if (get.Method == HttpMethod.Get && kind != Kind.Script && type != "video/mp2t" &&
                    !url.AbsolutePath.EndsWith(".m4s", StringComparison.OrdinalIgnoreCase) &&
                    (kind == Kind.Media || IsMedia(response, url) || IsAttachment(response) ||
                     kind is Kind.Fetch or Kind.XmlHttpRequest && response.Content.Headers.ContentLength > MaxHtmlBytes))
                {
                    if (await ConfirmMediaAsync(response, url, token))
                    {
                        token.ThrowIfCancellationRequested();
                        result.TrySetResult(new(url.AbsoluteUri));
                    }
                    return;
                }
                if (IsAttachment(response)) return;
                if (kind is Kind.Media or Kind.Other || (total >= 10 * MaxHtmlBytes) ||
                    response.Content.Headers.ContentLength > MaxHtmlBytes ||
                    kind is not (Kind.XmlHttpRequest or Kind.Fetch) && !(type.StartsWith("text/") || type is "application/javascript" or "application/x-javascript"
                        or "application/json" or "application/xhtml+xml" or "application/xml" or "application/octet-stream")) return;
                await response.Content.LoadIntoBufferAsync(MaxHtmlBytes, token);
                var body = await response.Content.ReadAsByteArrayAsync(token);
                token.ThrowIfCancellationRequested();
                if (kind is Kind.Fetch or Kind.XmlHttpRequest && embeds.Contains(url.Authority) &&
                    await PublicPlayerLink(body, http, headers, token) is { } upgraded)
                {
                    result.TrySetResult(new(upgraded));
                    return;
                }
                if (type.Length == 0) type = "application/octet-stream";
                if (kind is Kind.Fetch or Kind.XmlHttpRequest && PlaylistPrefix(body, body.Length) &&
                    (get.Method == HttpMethod.Get || get.Method == HttpMethod.Post))
                {
                    var media = get.Method == HttpMethod.Get ? new ResolvedMedia(url.AbsoluteUri)
                        : await Task.Run(() => ResolvedMedia.FromPlaylist(url, body), token);
                    token.ThrowIfCancellationRequested();
                    result.TrySetResult(media);
                    return;
                }
                total += body.Length;
                if (total > 10 * MaxHtmlBytes) return;
                if (kind == Kind.Document && type is "text/html" or "application/xhtml+xml")
                    embeds.Add(url.Authority);
                e.Response = Reply(body, type, PolicyHeaders(response));
            }
            catch (Exception ex) when (mediaRequest && !token.IsCancellationRequested && TransportInterrupted(ex))
            {
                rejected = new HttpRequestException("网页播放器连接中断，请换源或重试。", ex);
            }
            catch (Exception ex) when (SourceDiscovery.Recoverable(ex) || ex is COMException or InvalidOperationException or NotSupportedException or FormatException) { }
            finally
            {
                if (deferral != null && --pending == 0 && rejected is { } error && !result.Task.IsCompleted && !token.IsCancellationRequested)
                    _ = FinishIfIdle(activity, error);
                try { deferral?.Complete(); }
                catch (Exception ex) when (ex is COMException or InvalidOperationException) { }
            }
        }
    }
}
