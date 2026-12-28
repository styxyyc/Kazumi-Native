using System.Net;
using System.Runtime.InteropServices;
using System.Windows;
using System.Windows.Controls;
using Microsoft.Web.WebView2.Core;
using Microsoft.Web.WebView2.Wpf;
using static Kazumi.Design;
using Kind = Microsoft.Web.WebView2.Core.CoreWebView2WebResourceContext;

namespace Kazumi;

public partial class MainWindow
{
    // Invoked only from a failed manual search, never during automatic selection.
    internal async void VerifySearch(RuleClient provider, Uri address, HttpClient session,
        Action<List<MatchResult>?> done)
    {
        var ct = ShowSheet("网站验证 · " + provider.Name);
        var view = new WebView2 { Height = Math.Clamp(ActualHeight - 285, 160, 350) };
        var hint = Para("正在打开验证页…", 13);
        var read = Pill("读取搜索结果", null, null, true);
        read.IsEnabled = false;
        var check = new WebMediaResolver.SearchPage(provider, address, session, ct);
        read.Click += (_, _) => Read();
        ct.Register(() =>
        {
            view.Dispose();
            session.Dispose();
        });
        Dialog.Children.Add(Text(address.IdnHost, 14, bold: true));
        Dialog.Children.Add(Para("仅在本站完成验证，请勿输入账号或密码。离开后结束本次会话。", 13).Gap(t:5, b:10));
        Dialog.Children.Add(view);
        Dialog.Children.Add(hint.Gap(t:10, b:12));
        Dialog.Children.Add(Row(read, Pill("返回搜索", "back", () => done(null)).Gap(10)));
        try
        {
            await check.OpenAsync(view, dataRoot);
            if (ct.IsCancellationRequested) return;
            hint.Text = "在网页中完成验证后，点击下方按钮。";
            read.IsEnabled = true;
        }
        catch (Exception ex) when (WebsiteError(ex))
        {
            if (!ct.IsCancellationRequested) hint.Text = "无法打开站内验证页，请返回搜索或检查 WebView2 运行时。";
        }

        async void Read()
        {
            if (!read.IsEnabled || ct.IsCancellationRequested) return;
            read.IsEnabled = false;
            hint.Text = "正在读取搜索结果…";
            try
            {
                var hits = await check.ReadAsync();
                if (!ct.IsCancellationRequested) done(hits);
            }
            catch (Exception ex) when (WebsiteError(ex))
            {
                if (ct.IsCancellationRequested) return;
                hint.Text = ex is RuleVerificationException ? "验证尚未完成，请在网页中完成验证再试。" :
                    "暂时无法读取结果。如果网站要求登录或跨站验证，请改用其他来源。";
                read.IsEnabled = true;
            }
        }

        static bool WebsiteError(Exception error) => SourceDiscovery.Recoverable(error) ||
            error is COMException or WebView2RuntimeNotFoundException or InvalidOperationException or
                DllNotFoundException or NotSupportedException or NotImplementedException;
    }
}

public static partial class WebMediaResolver
{
    // A temporary HTTP session connects only to the search origin. The browser
    // cannot reach other sites, call app code, start downloads or use stored logins.
    internal sealed class SearchPage(RuleClient provider, Uri page, HttpClient http, CancellationToken ct)
    {
        private string? browserAgent;
        private int requests, submissions, total;
        private const string Policy = "Cache-Control: no-store\r\nReferrer-Policy: no-referrer\r\n" +
            "X-DNS-Prefetch-Control: off\r\nContent-Security-Policy: default-src 'none'; base-uri 'self'; " +
            "object-src 'none'; worker-src 'none'; form-action 'self'; connect-src 'self'; " +
            "img-src 'self' data:; style-src 'self' 'unsafe-inline'; script-src 'self' 'unsafe-inline'; " +
            "sandbox allow-scripts allow-forms allow-same-origin\r\n";

        private bool SameSite(string raw) =>
            RuleClient.PublicHttps(raw, out var url) && url.IdnHost == provider.Host;

        internal async Task OpenAsync(WebView2 view, string root)
        {
            if (!SameSite(page.AbsoluteUri)) throw new InvalidDataException("验证页必须与来源同站。");
            var env = await EnvironmentFor(Path.GetFullPath(Path.Combine(root, "WebMedia")));
            ct.ThrowIfCancellationRequested();
            var options = env.CreateCoreWebView2ControllerOptions();
            options.ProfileName = "KazumiVerification";
            options.IsInPrivateModeEnabled = true;
            await view.EnsureCoreWebView2Async(env, options);
            ct.ThrowIfCancellationRequested();
            var web = view.CoreWebView2;
            ConfigureWebsite(web, PlaybackHeaders.From(provider).UserAgent);
            browserAgent = web.Settings.UserAgent;
            web.Settings.AreBrowserAcceleratorKeysEnabled = false;
            web.NavigationStarting += (_, e) => e.Cancel = !SameSite(e.Uri);
            web.FrameNavigationStarting += (_, e) => e.Cancel = true;
            web.AddWebResourceRequestedFilter("*", Kind.All, CoreWebView2WebResourceRequestSourceKinds.All);
            web.WebResourceRequested += (_, e) => Handle(env, e);
            web.Navigate(page.AbsoluteUri);
        }

        private HttpRequestMessage Get(Uri url)
        {
            var request = new PlaybackHeaders(browserAgent, page.GetLeftPart(UriPartial.Authority) + "/").Get(url);
            request.Headers.TryAddWithoutValidation("Accept-Language", "zh-CN,zh;q=0.9,en;q=0.6");
            return request;
        }

        // Ask the originally requested search URL again. Do not read the DOM,
        // site storage, cookies or form fields from the verification page.
        internal async Task<List<MatchResult>> ReadAsync()
        {
            ct.ThrowIfCancellationRequested();
            if (browserAgent == null || !SameSite(page.AbsoluteUri)) throw new InvalidOperationException();
            using var request = Get(page);
            using var response = await http.SendAsync(request, ct);
            if (response.StatusCode == HttpStatusCode.Forbidden) throw new RuleVerificationException();
            response.EnsureSuccessStatusCode();
            if (IsAttachment(response) || response.Content.Headers.ContentType?.MediaType != "text/html")
                throw new InvalidDataException("不是可识别的搜索结果。");
            string body = await response.Content.ReadAsStringAsync(ct);
            return await Task.Run(() => provider.ParseSearch(body), ct);
        }

        private async void Handle(CoreWebView2Environment env, CoreWebView2WebResourceRequestedEventArgs e)
        {
            CoreWebView2Deferral? deferral = null;
            try
            {
                e.Response = env.CreateWebResourceResponse(null, 403, "Forbidden", Policy);
                var incoming = e.Request;
                if (ct.IsCancellationRequested || !SameSite(incoming.Uri) || ++requests > 96 ||
                    incoming.Method is not ("GET" or "POST") ||
                    e.ResourceContext is not (Kind.Document or Kind.Script or Kind.Image or Kind.Stylesheet or Kind.Fetch or Kind.XmlHttpRequest))
                    return;
                deferral = e.GetDeferral();
                using var request = Get(new Uri(incoming.Uri));
                if (incoming.Method == "POST")
                {
                    if (++submissions > 8 || !incoming.Headers.Contains("Origin") ||
                        !SameSite(incoming.Headers.GetHeader("Origin")) || !incoming.Headers.Contains("Content-Type") ||
                        incoming.Content is not { } input) return;
                    var contentType = incoming.Headers.GetHeader("Content-Type").Split(';')[0].Trim().ToLowerInvariant();
                    if (contentType is not ("application/json" or "application/x-www-form-urlencoded")) return;
                    if (input.CanSeek) input.Position = 0;
                    var bytes = new byte[16385];
                    int length = input.ReadAtLeast(bytes, bytes.Length, throwOnEndOfStream: false);
                    if (length == 0 || length == bytes.Length) return;
                    request.Method = HttpMethod.Post;
                    request.Content = new ByteArrayContent(bytes, 0, length);
                    request.Content.Headers.ContentType = new(contentType);
                    request.Headers.TryAddWithoutValidation("Origin", page.GetLeftPart(UriPartial.Authority));
                }
                using var response = await http.SendAsync(request, ct);
                ct.ThrowIfCancellationRequested();
                if ((int)response.StatusCode is 301 or 302 or 303 or 307 or 308 &&
                    response.Headers.Location is { } next && Uri.TryCreate(request.RequestUri, next, out var location) &&
                    SameSite(location.AbsoluteUri))
                {
                    e.Response = env.CreateWebResourceResponse(null, (int)response.StatusCode, "Redirect",
                        Policy + "Location: " + location.AbsoluteUri + "\r\n");
                    return;
                }
                if (!response.IsSuccessStatusCode && response.StatusCode != HttpStatusCode.Forbidden ||
                    response.Content.Headers.ContentType is not { } type || IsAttachment(response)) return;
                if (type.MediaType?.ToLowerInvariant() is not ("text/html" or "text/plain" or "text/css" or "text/javascript" or
                    "application/json" or "application/javascript" or "application/x-javascript" or "image/png" or
                    "image/gif" or "image/jpeg" or "image/webp")) return;
                var body = await response.Content.ReadAsByteArrayAsync(ct);
                if ((total += body.Length) > 8 * MaxHtmlBytes) return;
                ct.ThrowIfCancellationRequested();
                e.Response = env.CreateWebResourceResponse(new MemoryStream(body, false),
                    (int)response.StatusCode, response.IsSuccessStatusCode ? "OK" : "Forbidden",
                    Policy + "Content-Type: " + type + "\r\n" + PolicyHeaders(response));
            }
            catch (Exception ex) when (SourceDiscovery.Recoverable(ex) ||
                ex is COMException or InvalidOperationException or NotSupportedException or FormatException) { }
            finally
            {
                try { deferral?.Complete(); }
                catch (Exception ex) when (ex is COMException or InvalidOperationException) { }
            }
        }
    }
}
