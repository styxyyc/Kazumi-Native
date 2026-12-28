using System.Net.Http.Headers;
using System.Text;
using System.Text.Json;
using System.Text.RegularExpressions;

namespace Kazumi.Core;

public sealed class RuleVerificationException() : IOException("此来源需要网页验证，请完成验证或改用其他来源。");

public sealed partial class RuleClient
{
    private static readonly Regex Tokens = new(@"@([a-zA-Z_][a-zA-Z0-9_]*)", RegexOptions.NonBacktracking);
    private static readonly HashSet<string> AllowedHeaders = new(StringComparer.OrdinalIgnoreCase)
    {
        "Accept", "Accept-Language", "Content-Type", "Referer", "Origin", "User-Agent", "X-Requested-With",
        "Cache-Control", "Connect-Protocol-Version", "X-Bangumi-App"
    };

    private static string HeaderValue(string value)
    {
        if (Encoding.UTF8.GetByteCount(value) > 4096 || value.Any(char.IsControl))
            throw new InvalidDataException("请求头无效或过长。");
        return value;
    }

    private void CheckHeaders(JsonElement headers)
    {
        foreach (var pair in Properties(headers))
        {
            if (!AllowedHeaders.Contains(pair.Name) || pair.Value.ValueKind != JsonValueKind.String)
                throw new InvalidDataException("规则包含敏感或不支持的请求头。");
            var raw = HeaderValue(Scalar(pair.Value));
            if (pair.Name.ToLowerInvariant() is "origin" or "referer") RegisterEndpoint(raw, isHeader: true);
        }
    }

    private void RegisterRequest(JsonElement config, string variable)
    {
        var req = Field(config, "request");
        var method = Text(req, "method", "GET").ToUpperInvariant();
        var body = Text(req, "bodyType").ToLowerInvariant();
        if (method is not ("" or "GET" or "POST") || body is not ("" or "none" or "form" or "json"))
            throw new InvalidDataException("规则仅支持 GET、POST 以及 JSON 或表单请求体。");
        var url = Text(req, "url");
        RegisterEndpoint(url);
        var query = Field(req, "query");
        // Validate parameters at import time, even for offline use.
        foreach (var _ in Properties(query)) { }
        var needsBody = method == "POST" && body is "json" or "form";
        var bodyFields = Field(req, "body");
        if (needsBody && body == "form")
            foreach (var _ in Properties(bodyFields)) { }
        RequireVariable(url + "\n" + query + (needsBody ? "\n" + bodyFields : ""), variable);
    }

    private static void RequireVariable(string template, string name)
    {
        var matches = Tokens.Matches(template);
        if (matches.Count is < 1 or > 16 || template.Contains("@" + name + "@" + name, StringComparison.Ordinal) ||
            matches.Any(token => token.Groups[1].Value != name))
            throw new InvalidDataException($"请求模板应包含有效的 @{name}。");
    }

    private Uri RegisterEndpoint(string url, bool relative = false, bool isHeader = false)
    {
        if (url.Length is 0 or > 8192 || url.Contains('\\') || url.Any(char.IsControl))
            throw new InvalidDataException("规则地址无效。");
        const string marker = "kz-placeholder";
        var clean = Tokens.Replace(url, marker);
        Uri? candidate;
        bool valid = relative ? Uri.TryCreate(origin, clean, out candidate) : Uri.TryCreate(clean, UriKind.Absolute, out candidate);
        if (!valid || candidate == null || candidate.IdnHost.Contains(marker, StringComparison.OrdinalIgnoreCase) ||
            candidate.Scheme is not ("https" or "http") || !candidate.IsDefaultPort || candidate.UserInfo.Length != 0)
            throw new InvalidDataException("规则域名必须固定且不能带有登录信息。");
        // A legacy HTTP configuration is viewable for editing, never sent over the network.
        if (candidate.Scheme == "http")
        {
            CanExecute = false;
            candidate = new UriBuilder(candidate) { Scheme = "https", Port = -1 }.Uri;
        }
        if (!PublicHttps(candidate.AbsoluteUri, out _))
            throw new InvalidDataException("规则需使用公网地址。");
        if (candidate.IdnHost.TrimEnd('.').EndsWith(".invalid", StringComparison.OrdinalIgnoreCase)) CanExecute = false;
        if (!isHeader) targets.Add(candidate.IdnHost);
        return candidate;
    }

    private Uri? Resolve(string link)
    {
        if (string.IsNullOrWhiteSpace(link) || link.Length > 16384 || link.StartsWith('#') ||
            link.Contains('\\') || link.Any(char.IsControl) || !Uri.TryCreate(origin, link, out var result)) return null;
        if (result.Scheme == "http" && result.IsDefaultPort && result.IdnHost == origin.IdnHost)
            result = new UriBuilder(result) { Scheme = "https", Port = -1 }.Uri;
        return PublicHttps(result.AbsoluteUri, out var safe) ? safe : null;
    }

    private static string Expand(string template, IReadOnlyDictionary<string, string> vars, bool encode = false)
    {
        if (template.Length > 16384) throw new InvalidDataException("请求模板过长。");
        var result = new StringBuilder();
        var cursor = 0;
        foreach (Match m in Tokens.Matches(template))
        {
            if (!vars.TryGetValue(m.Groups[1].Value, out var val)) throw new InvalidDataException("模板变量未定义。");
            result.Append(template, cursor, m.Index - cursor);
            result.Append(encode ? Uri.EscapeDataString(val) : val);
            if (result.Length > 16384) throw new InvalidDataException("模板替换内容过长。");
            cursor = m.Index + m.Length;
        }
        return result.Append(template, cursor, template.Length - cursor).ToString();
    }

    private static string Parameters(JsonElement obj, IReadOnlyDictionary<string, string> vars)
    {
        StringBuilder query = new();
        foreach (var pair in Properties(obj))
        {
            if (query.Length > 0) query.Append('&');
            query.Append(Uri.EscapeDataString(Expand(pair.Name, vars))).Append('=')
                .Append(Uri.EscapeDataString(Expand(Scalar(pair.Value), vars)));
            if (query.Length > 16384) throw new InvalidDataException("请求参数过长。");
        }
        return query.ToString();
    }

    private string Address(string template, JsonElement query, IReadOnlyDictionary<string, string> vars)
    {
        var url = Resolve(Expand(template, vars, true)) ?? throw new InvalidDataException("解析后的请求地址无效。");
        var args = Parameters(query, vars);
        var value = args.Length == 0 ? url.AbsoluteUri : url.AbsoluteUri + (url.Query.Length == 0 ? "?" : "&") + args;
        if (!targets.Contains(url.IdnHost) || !PublicHttps(value, out _)) throw new InvalidDataException("规则地址过长或不受支持。");
        return value;
    }

    private static object? RenderJson(JsonElement body, IReadOnlyDictionary<string, string> vars) => body.ValueKind switch
    {
        JsonValueKind.String => Expand(Scalar(body), vars),
        JsonValueKind.Array => body.EnumerateArray().Select(x => RenderJson(x, vars)).ToList(),
        JsonValueKind.Object => Properties(body).ToDictionary(k => Expand(k.Name, vars), v => RenderJson(v.Value, vars)),
        JsonValueKind.Null or JsonValueKind.Undefined => null,
        _ => body
    };

    private HttpRequestMessage Request(bool finding, string input)
    {
        if (string.IsNullOrWhiteSpace(input) || input.Length > (finding ? 500 : 8192) || input.Any(char.IsControl))
            throw new ArgumentException("搜索词或来源标识为空、含有控制字符或过长。", nameof(input));
        bool api = finding ? apiSearch : apiChapter;
        var req = api ? Field(finding ? search : chapter, "request") : default;
        Dictionary<string, string> vars = new() { [finding ? "keyword" : "source"] = input.Trim() };
        var uri = api || finding
            ? new Uri(Address(api ? Text(req, "url") : Text(rule, "searchURL"), Field(req, "query"), vars))
            : Resolve(input) ?? throw new InvalidDataException("分集地址无效。");
        bool post = api ? Text(req, "method").Equals("POST", StringComparison.OrdinalIgnoreCase) : finding && Flag(rule, "usePost");
        HttpContent? content = null;
        string? contentType = null;
        if (post && !api)
        {
            content = new ByteArrayContent(Encoding.UTF8.GetBytes(uri.Query.TrimStart('?')));
            contentType = "application/x-www-form-urlencoded";
            uri = new UriBuilder(uri) { Query = "" }.Uri;
        }
        else if (post && Text(req, "bodyType").ToLowerInvariant() is "json" or "form")
        {
            var body = Field(req, "body");
            var json = Text(req, "bodyType").Equals("json", StringComparison.OrdinalIgnoreCase);
            var bytes = json ? JsonSerializer.SerializeToUtf8Bytes(RenderJson(body, vars)) : Encoding.UTF8.GetBytes(Parameters(body, vars));
            if (bytes.Length > 65536) throw new InvalidDataException("请求体超过 64 KiB。");
            content = new ByteArrayContent(bytes);
            contentType = json ? "application/json" : "application/x-www-form-urlencoded";
        }

        var message = new HttpRequestMessage(post ? HttpMethod.Post : HttpMethod.Get, uri) { Content = content };
        try
        {
            Dictionary<string, string> headers = new(StringComparer.OrdinalIgnoreCase)
            {
                ["User-Agent"] = UserAgent.Length > 0 ? UserAgent : BuildInfo.UserAgent,
                ["Cache-Control"] = "no-store",
                ["Accept-Language"] = "zh-CN,zh;q=0.9,en;q=0.6",
                ["Accept"] = api ? "application/json" : "text/html"
            };
            headers["Referer"] = Referer.Length > 0 ? Referer : origin.GetLeftPart(UriPartial.Authority) + "/";
            foreach (var pair in Properties(Field(req, "headers")))
                headers[pair.Name] = HeaderValue(Expand(Scalar(pair.Value), vars));
            foreach (var (name, val) in headers)
            {
                if (name.Equals("Content-Type", StringComparison.OrdinalIgnoreCase)) continue;
                if (name.ToLowerInvariant() is "referer" or "origin" && !PublicHttps(val, out _))
                    throw new InvalidDataException("规则来源头地址无效。");
                if (!message.Headers.TryAddWithoutValidation(name, val)) throw new InvalidDataException("无法添加请求头。");
            }
            if (content != null) content.Headers.ContentType = new MediaTypeHeaderValue(contentType!);
            return message;
        }
        catch { message.Dispose(); throw; }
    }

    private async Task<string> FetchAsync(bool finding, string input, CancellationToken ct)
    {
        ct.ThrowIfCancellationRequested();
        if (!CanExecute) throw new InvalidDataException("该规则只支持离线查看和测试。");
        try
        {
            using var request = Request(finding, input);
            using var response = ReferenceEquals(http, SharedClient)
                ? await CatalogNetwork.SendAsync(http, request, PublicRequest.Rule, ct).ConfigureAwait(false)
                : await http.SendAsync(request, ct).ConfigureAwait(false);
            if (response.Headers.TryGetValues("cf-mitigated", out var flags) &&
                flags.Any(value => value.Equals("challenge", StringComparison.OrdinalIgnoreCase)))
                throw new RuleVerificationException();
            var bytes = await response.Content.ReadAsByteArrayAsync(ct).ConfigureAwait(false);
            if (bytes.Length > MaxResponse) throw new InvalidDataException("响应超过 2 MiB。");
            var body = Encoding.UTF8.GetString(bytes).TrimStart('\uFEFF');
            if (!response.IsSuccessStatusCode && finding && !apiSearch && body.Length > 0 &&
                response.Content.Headers.ContentType?.MediaType == "text/html")
            {
                try { CheckVerification(body, new Sample(body, ct).Root); }
                catch (InvalidDataException) { /* Keep the server's HTTP failure for malformed HTML. */ }
            }
            response.EnsureSuccessStatusCode();
            return body;
        }
        catch (OperationCanceledException e) when (!ct.IsCancellationRequested)
        { throw new TimeoutException("规则请求超时，请稍后重试。", e); }
        catch (Exception ex) when (ex is FormatException or InvalidOperationException or JsonException)
        { throw new InvalidDataException("规则请求中的参数无效。", ex); }
    }
}
