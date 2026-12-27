using System.Net;
using System.Net.Http.Headers;
using System.Text;

namespace Kazumi.Core;

/// <summary>Credentials for a directory explicitly selected by the user, including a private NAS.</summary>
public sealed class WebDavLogin
{
    public const string FileName = "Kazumi-Library-v1.json";
    public Uri Folder { get; }
    internal Uri Endpoint => new(Folder, FileName);
    private readonly string username, password;

    public WebDavLogin(string directory, string username, string password)
    {
        string address = directory.Trim();
        if (address.Length > 8192 || address.IndexOfAny(['\\', '#', '?']) >= 0 ||
            address.Any(char.IsControl) || !address.StartsWith("https://", StringComparison.OrdinalIgnoreCase) ||
            !Uri.TryCreate(address, UriKind.Absolute, out var uri) || uri.Scheme != Uri.UriSchemeHttps ||
            uri.HostNameType is UriHostNameType.Basic or UriHostNameType.Unknown || uri.Port <= 0 ||
            uri.UserInfo.Length != 0 || !ValidPath(address))
            throw new InvalidDataException("请填写已有的 HTTPS 文件夹地址，移除账号、查询参数和文件名。");

        this.username = username.Trim();
        this.password = password;
        if (this.username.Length == 0 || username.Contains(':') || password.Length == 0 ||
            Encoding.UTF8.GetByteCount(this.username) > 512 || Encoding.UTF8.GetByteCount(password) > 4096 ||
            username.Any(char.IsControl) || password.Any(char.IsControl))
            throw new InvalidDataException("请核对 WebDAV 用户名和应用专用密码。");
        Folder = address.EndsWith('/') ? uri : new Uri(uri.AbsoluteUri + "/");
    }

    // Check the original segments before System.Uri can fold away encoded or literal "..".
    private static bool ValidPath(string address)
    {
        var parts = address["https://".Length..].TrimEnd('/').Split('/');
        if (parts[0].Contains('@')) return false;
        for (int i = 1; i < parts.Length; i++)
        {
            var part = Uri.UnescapeDataString(parts[i]);
            if (part is "." or ".." || part.IndexOfAny(['/', '\\']) >= 0 || part.Any(char.IsControl) ||
                i == parts.Length - 1 && part.EndsWith(".json", StringComparison.OrdinalIgnoreCase))
                return false;
        }
        return true;
    }

    // One atomic Windows credential. Newlines are forbidden in all three components.
    public string ToCredential() => $"{Folder.AbsoluteUri}\n{username}\n{password}";

    public static WebDavLogin FromCredential(string value) =>
        value.Split('\n') is [var address, var name, var secret] ? new(address, name, secret) :
            throw new InvalidDataException("WebDAV 凭据已损坏，请断开后重新连接。");

    internal HttpRequestMessage Request(HttpMethod method)
    {
        var request = new HttpRequestMessage(method, Endpoint);
        var token = Convert.ToBase64String(Encoding.UTF8.GetBytes(username + ":" + password));
        request.Headers.Authorization = new("Basic", token);
        request.Headers.CacheControl = new() { NoStore = true };
        request.Headers.Accept.Add(new("application/json"));
        request.Headers.UserAgent.ParseAdd("Kazumi-Native/Windows");
        return request;
    }
}

public sealed class WebDavSnapshot
{
    internal WebDavClient Owner { get; }
    internal string? Tag { get; }
    public byte[]? Data { get; }
    public bool Exists => Data != null;
    public bool CanWrite => !Exists || Tag != null;

    internal WebDavSnapshot(WebDavClient owner, byte[]? data, string? tag) =>
        (Owner, Data, Tag) = (owner, data, tag);
}

/// <summary>Only accesses the fixed library file. The caller validates and merges the public backup.</summary>
public sealed class WebDavClient
{
    internal const int Limit = LibraryExchange.MaxBytes;
    private static readonly HttpClient Shared = new(new SocketsHttpHandler
    {
        AllowAutoRedirect = false, UseCookies = false, UseProxy = false,
        MaxResponseDrainSize = 0, AutomaticDecompression = DecompressionMethods.All,
        ConnectTimeout = TimeSpan.FromSeconds(15), PooledConnectionLifetime = TimeSpan.FromMinutes(2)
    }) { Timeout = TimeSpan.FromSeconds(30) };

    private readonly WebDavLogin login;
    private readonly HttpClient http;
    private readonly Func<string?>? currentCredential;

    public WebDavClient(WebDavLogin login, Func<string?> currentCredential) : this(login, Shared, currentCredential) { }

    internal WebDavClient(WebDavLogin login, HttpClient http, Func<string?>? currentCredential = null) =>
        (this.login, this.http, this.currentCredential) = (login, http, currentCredential);

    public async Task<WebDavSnapshot> ReadAsync(CancellationToken ct = default)
    {
        using var request = login.Request(HttpMethod.Get);
        using var timeout = Deadline(ct);
        try
        {
            using var response = await SendAsync(request, timeout.Token).ConfigureAwait(false);
            if (response.StatusCode == HttpStatusCode.NotFound) return new(this, null, null);
            if (response.StatusCode != HttpStatusCode.OK) throw Failure(response.StatusCode);
            byte[] data = await ReadBody(response.Content, timeout.Token).ConfigureAwait(false);
            return new(this, data, StrongTag(response));
        }
        catch (OperationCanceledException) when (!ct.IsCancellationRequested)
        { throw new TimeoutException("WebDAV 读取超时，请稍后重试。"); }
    }

    public async Task WriteAsync(byte[] data, WebDavSnapshot previous, CancellationToken ct = default)
    {
        ct.ThrowIfCancellationRequested();
        if (previous.Owner != this || !previous.CanWrite ||
            currentCredential != null && currentCredential() != login.ToCredential())
            throw new InvalidDataException("WebDAV 连接或文件版本已变，请重新对照媒体库。");
        if (data.Length is 0 or > Limit) throw new InvalidDataException("只能写入非空且不超过 32 MiB 的媒体库。");

        using var request = login.Request(HttpMethod.Put);
        request.Content = new ByteArrayContent(data);
        request.Content.Headers.ContentType = new("application/json") { CharSet = "utf-8" };
        if (previous.Tag is { } tag) request.Headers.IfMatch.Add(new EntityTagHeaderValue(tag));
        else request.Headers.IfNoneMatch.Add(EntityTagHeaderValue.Any);

        using var timeout = Deadline(ct);
        try
        {
            using var response = await SendAsync(request, timeout.Token).ConfigureAwait(false);
            if (response.StatusCode is not (HttpStatusCode.OK or HttpStatusCode.Created or HttpStatusCode.NoContent))
                throw Failure(response.StatusCode);
        }
        catch (OperationCanceledException) when (!ct.IsCancellationRequested)
        { throw new TimeoutException("写入超时，远端可能已保存，请重新对照。"); }
    }

    private static CancellationTokenSource Deadline(CancellationToken ct)
    {
        var timeout = CancellationTokenSource.CreateLinkedTokenSource(ct);
        timeout.CancelAfter(TimeSpan.FromSeconds(75));
        return timeout;
    }

    private async Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken ct)
    {
        ct.ThrowIfCancellationRequested();
        var response = await http.SendAsync(request, HttpCompletionOption.ResponseHeadersRead, ct).ConfigureAwait(false);
        if (!ct.IsCancellationRequested && response.RequestMessage?.Method == request.Method &&
            response.RequestMessage.RequestUri?.AbsoluteUri == login.Endpoint.AbsoluteUri)
            return response;
        response.Dispose();
        ct.ThrowIfCancellationRequested();
        throw new InvalidDataException("响应地址与 WebDAV 文件不符，请核对服务器。");
    }

    private static async Task<byte[]> ReadBody(HttpContent content, CancellationToken ct)
    {
        var declared = content.Headers.ContentLength;
        if (declared > Limit) throw new InvalidDataException("远端媒体库超过 32 MiB。");
        using var body = new MemoryStream();
        using var stream = await content.ReadAsStreamAsync(ct).ConfigureAwait(false);
        byte[] chunk = new byte[64 * 1024];
        while (true)
        {
            int read = await stream.ReadAsync(chunk, ct).ConfigureAwait(false);
            if (read == 0) break;
            if (body.Length + read > Limit) throw new InvalidDataException("远端媒体库超过 32 MiB。");
            body.Write(chunk, 0, read);
        }
        ct.ThrowIfCancellationRequested();
        if (body.Length == 0 || declared != null && declared != body.Length)
            throw new InvalidDataException("远端文件为空或不完整，请检查目录中的媒体库。");
        return body.ToArray();
    }

    private static string? StrongTag(HttpResponseMessage response)
    {
        if (!response.Headers.NonValidated.TryGetValues("ETag", out var values) || values.Count != 1) return null;
        string tag = values.First();
        return tag.Length is >= 2 and <= 1024 && tag[0] == '"' && tag[^1] == '"' &&
            tag[1..^1].All(c => c == '!' || c is >= '#' and <= '~') &&
            EntityTagHeaderValue.TryParse(tag, out var parsed) && parsed.Tag == tag ? tag : null;
    }

    private static InvalidDataException Failure(HttpStatusCode code) => new((int)code switch
    {
        >= 300 and < 400 => "服务器要求跳转，请填写最终的 WebDAV 文件夹地址。",
        401 or 403 => "WebDAV 验证失败，请检查地址、应用专用密码和读写权限。",
        409 => "找不到可写入的文件夹，请检查 WebDAV 目录。",
        412 => "其他设备已更改远端内容，请重新对照媒体库。",
        423 => "文件正被锁定，请稍后重试。",
        507 => "远端空间不足，请释放空间后重试。",
        _ => $"WebDAV 请求失败（HTTP {(int)code}）。"
    });
}
