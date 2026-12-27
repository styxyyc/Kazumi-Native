using System.Net;
using System.Security.Cryptography;
using System.Text;
using System.Text.Json;

namespace Kazumi.Core;

public sealed record AppRelease(Version Version, string Tag, string Notes, DateTimeOffset Published,
    bool Prerelease, Uri Page, Uri Download, long Size, string? Sha256, bool Installer = false)
{
    public string FileName => GitHubUpdates.PackageName(Version,Installer);
}

/// <summary>Anonymous GitHub Releases lookup and verified Windows x64 ZIP and MSI downloads.</summary>
public sealed class GitHubUpdates
{
    private const string Repo = "styxyyc/Kazumi-Native";
    private const string Releases = $"https://github.com/{Repo}/releases";
    private const string Prefix = "windows-v";
    private const int MaxIndex = 8 * 1024 * 1024;
    private const int MaxChecksum = 2048;
    private const long MaxPackage = 512L * 1024 * 1024;
    private static readonly Uri Index = new($"https://api.github.com/repos/{Repo}/releases?per_page=100");
    private static readonly Uri Feed = new($"https://raw.githubusercontent.com/{Repo}/windows/updates/windows.json");
    private static readonly HttpClient Shared = new(new SocketsHttpHandler
    {
        AllowAutoRedirect = false, UseCookies = false, UseProxy = true,
        ConnectTimeout = TimeSpan.FromSeconds(12), PooledConnectionLifetime = TimeSpan.FromMinutes(5)
    }) { Timeout = Timeout.InfiniteTimeSpan };
    private readonly HttpClient http;
    private readonly TimeSpan inactivity;
    private readonly TimeSpan retryDelay;

    public GitHubUpdates() : this(Shared) { }
    internal GitHubUpdates(HttpClient client, TimeSpan? inactivity = null, TimeSpan? retryDelay = null)
    {
        http = client;
        this.inactivity = inactivity ?? TimeSpan.FromSeconds(45);
        this.retryDelay = retryDelay ?? TimeSpan.FromSeconds(1);
    }

    public Task<AppRelease?> LatestAsync(bool includePreviews, CancellationToken ct = default, bool installer = false) =>
        WithTimeout(async token =>
        {
            byte[] json;
            try { json = await ReadSmallAsync(Index, MaxIndex, token).ConfigureAwait(false); }
            catch (HttpRequestException error) when (error.StatusCode is HttpStatusCode.Forbidden or
                HttpStatusCode.TooManyRequests or HttpStatusCode.ServiceUnavailable or null)
            {
                // Same repository and schema. Only published assets are written to this branch-specific feed.
                json = await ReadSmallAsync(Feed, MaxIndex, token).ConfigureAwait(false);
            }
            try
            {
                using var doc = JsonDocument.Parse(json, new JsonDocumentOptions { MaxDepth = 24, AllowDuplicateProperties = false });
                if (doc.RootElement.ValueKind != JsonValueKind.Array)
                    throw new InvalidDataException("GitHub 发布列表格式无效。");
                AppRelease? latest = null;
                foreach (var item in doc.RootElement.EnumerateArray())
                {
                    token.ThrowIfCancellationRequested();
                    if (Parse(item, includePreviews, installer) is { } release && (latest == null || release.Version > latest.Version))
                        latest = release;
                }
                return latest;
            }
            catch (Exception e) when (e is JsonException or InvalidOperationException)
            { throw new InvalidDataException("无法读取 GitHub 发布列表。"); }
        }, TimeSpan.FromSeconds(30), ct);

    internal static string PackageName(Version version,bool installer) => $"Kazumi-{version}-win-x64." + (installer ? "msi" : "zip");
    private static bool IsHash(string? value) => value is { Length: 64 } && value.All(char.IsAsciiHexDigit);
    private static bool IsVersion(Version? version) => version is { Build: >= 0, Revision: -1 };
    private static JsonElement Field(JsonElement item, string name) =>
        item.ValueKind == JsonValueKind.Object && item.TryGetProperty(name, out var value) ? value : default;
    private static string? Text(JsonElement item, string name) =>
        Field(item, name) is { ValueKind: JsonValueKind.String } value ? value.GetString() : null;

    private static AppRelease? Parse(JsonElement item, bool includePreviews, bool installer)
    {
        string? tag = Text(item, "tag_name");
        var preview = Field(item, "prerelease").ValueKind;
        if (tag == null || !tag.StartsWith(Prefix, StringComparison.Ordinal) ||
            !Version.TryParse(tag.AsSpan(Prefix.Length), out var version) || !IsVersion(version) || tag != Prefix + version ||
            Field(item, "draft").ValueKind != JsonValueKind.False ||
            preview is not (JsonValueKind.False or JsonValueKind.True) || (!includePreviews && preview == JsonValueKind.True) ||
            Field(item, "published_at") is not { ValueKind: JsonValueKind.String } date || !date.TryGetDateTimeOffset(out var published) ||
            Field(item, "assets") is not { ValueKind: JsonValueKind.Array } assets) return null;

        string page = $"{Releases}/tag/{tag}";
        string file = PackageName(version,installer);
        string download = $"{Releases}/download/{tag}/{file}";
        if (Text(item, "html_url") != page) return null;
        JsonElement package = default;
        bool checksum = false;
        long size = 0;
        foreach (var asset in assets.EnumerateArray())
        {
            var name = Text(asset, "name");
            if (name != file && name != file + ".sha256") continue;
            if (Text(asset, "state") != "uploaded" ||
                Text(asset, "browser_download_url") != $"{Releases}/download/{tag}/{name}" ||
                Field(asset, "size") is not { ValueKind: JsonValueKind.Number } length ||
                !length.TryGetInt64(out long bytes) || bytes <= 0) return null;
            if (name == file)
            {
                if (size != 0 || bytes > MaxPackage) return null;
                package = asset;
                size = bytes;
            }
            else
            {
                if (checksum || bytes > MaxChecksum) return null;
                checksum = true;
            }
        }
        if (size == 0 || !checksum) return null;
        string? digest = Text(package, "digest");
        string? hash = digest is { Length: 71 } && digest.StartsWith("sha256:", StringComparison.Ordinal)
            && IsHash(digest[7..]) ? digest[7..].ToLowerInvariant() : null;
        return new(version, tag, Text(item, "body") ?? "", published, preview == JsonValueKind.True,
            new Uri(page), new Uri(download), size, hash, installer);
    }

    public Task<string> DownloadAsync(AppRelease release, string directory, IProgress<double>? progress = null,
        CancellationToken ct = default, IProgress<int>? reconnect = null) => WithTimeout(async token =>
    {
        // AppRelease is a public value. Rebuild and pin the two asset URLs before making any request.
        string file = release.FileName;
        string expected = $"{Releases}/download/{release.Tag}/{file}";
        if (!IsVersion(release.Version) || release.Tag != Prefix + release.Version ||
            release.Page?.OriginalString != $"{Releases}/tag/{release.Tag}" ||
            release.Download?.OriginalString != expected || release.Size is <= 0 or > MaxPackage || !IsHash(release.Sha256))
            throw new InvalidDataException("缺少可信的 Windows 安装包信息或 SHA-256，请在 GitHub 查看该版本。");

        progress?.Report(0);
        byte[] manifest = await WithTimeout(t => ReadSmallAsync(new Uri(expected + ".sha256"), MaxChecksum, t),
            TimeSpan.FromSeconds(30), token).ConfigureAwait(false);
        var fields = Encoding.ASCII.GetString(manifest).TrimEnd('\r', '\n').Split(' ', StringSplitOptions.RemoveEmptyEntries);
        if (fields.Length != 2 || fields[1] != file || !string.Equals(fields[0], release.Sha256, StringComparison.OrdinalIgnoreCase))
            throw new InvalidDataException("校验文件与 GitHub 资产摘要不一致，已停止下载。");

        string destination = Path.Combine(Path.GetFullPath(directory), file);
        string temporary = destination + "." + Guid.NewGuid().ToString("N") + ".partial";
        Directory.CreateDirectory(Path.GetDirectoryName(destination)!);
        bool created = false;
        try
        {
            await using (var output = new FileStream(temporary, FileMode.CreateNew, FileAccess.Write, FileShare.None,
                81920, FileOptions.Asynchronous | FileOptions.SequentialScan))
            {
                created = true;
                await CopyPackageAsync(release, output, progress, reconnect, token).ConfigureAwait(false);
            }
            token.ThrowIfCancellationRequested();
            File.Move(temporary, destination);
            created = false;
        }
        finally
        {
            if (created) File.Delete(temporary);
        }
        progress?.Report(1);
        return destination;
    }, TimeSpan.FromMinutes(30), ct);

    private async Task CopyPackageAsync(AppRelease release, FileStream output, IProgress<double>? progress,
        IProgress<int>? reconnect, CancellationToken token)
    {
        using var hash = IncrementalHash.CreateHash(HashAlgorithmName.SHA256);
        var buffer = new byte[81920];
        long received = 0;
        double last = 0;
        for (int attempt = 0; ; attempt++)
        {
            // Return to the pinned release URL on each attempt. Never persist a temporary CDN URL.
            using var idle = CancellationTokenSource.CreateLinkedTokenSource(token);
            bool reading = true;
            try
            {
                idle.CancelAfter(inactivity);
                using var response = await SendAsync(release.Download, idle.Token, received).ConfigureAwait(false);
                var headers = response.Content.Headers;
                if (response.StatusCode == HttpStatusCode.PartialContent)
                {
                    if (headers.ContentRange is not { Unit: "bytes" } range || range.From != received ||
                        range.Length != release.Size || range.To != release.Size - 1)
                        throw new InvalidDataException("下载续传位置不一致，已停止下载。");
                }
                else if (received > 0)
                {
                    // A server may decline a range and return the whole package. Start at byte zero.
                    reading = false;
                    output.SetLength(0);
                    output.Position = received = 0;
                    hash.GetHashAndReset();
                    progress?.Report(last = 0);
                    reading = true;
                }
                if (headers.ContentLength is long length && length != release.Size - received)
                    throw new InvalidDataException("安装包大小与 GitHub 发布信息不一致。");
                await using var source = await response.Content.ReadAsStreamAsync(idle.Token).ConfigureAwait(false);
                while (true)
                {
                    idle.CancelAfter(inactivity);
                    int read = await source.ReadAsync(buffer, idle.Token).ConfigureAwait(false);
                    if (read == 0) break;
                    if (received + read > release.Size) throw new InvalidDataException("安装包超出声明大小。");
                    reading = false;
                    await output.WriteAsync(buffer.AsMemory(0, read), token).ConfigureAwait(false);
                    hash.AppendData(buffer, 0, read);
                    received += read;
                    double ratio = (double)received / release.Size;
                    if (ratio < 1 && ratio - last >= .002) progress?.Report(last = ratio);
                    reading = true;
                }
                if (received < release.Size && attempt < 3) throw new EndOfStreamException();
                if (received != release.Size || !Convert.ToHexString(hash.GetHashAndReset()).Equals(release.Sha256, StringComparison.OrdinalIgnoreCase))
                    throw new InvalidDataException("安装包不完整或 SHA-256 校验失败，请重新下载。");
                return;
            }
            catch (Exception e) when (reading && attempt < 3 && !token.IsCancellationRequested && received < release.Size &&
                e is OperationCanceledException or IOException or HttpRequestException
                    { StatusCode: null or HttpStatusCode.RequestTimeout or HttpStatusCode.BadGateway or HttpStatusCode.ServiceUnavailable or HttpStatusCode.GatewayTimeout })
            {
                reconnect?.Report(attempt + 1);
                await Task.Delay(retryDelay * (1 << attempt), token).ConfigureAwait(false);
            }
        }
    }

    private async Task<byte[]> ReadSmallAsync(Uri url, int limit, CancellationToken ct)
    {
        using var response = await SendAsync(url, ct).ConfigureAwait(false);
        if (response.Content.Headers.ContentLength > limit) throw new InvalidDataException("GitHub 响应过大。");
        await using var stream = await response.Content.ReadAsStreamAsync(ct).ConfigureAwait(false);
        using var bytes = new MemoryStream();
        var buffer = new byte[Math.Min(16384, limit + 1)];
        int n;
        while ((n = await stream.ReadAsync(buffer, ct).ConfigureAwait(false)) != 0)
        {
            if (bytes.Length + n > limit) throw new InvalidDataException("GitHub 响应过大。");
            bytes.Write(buffer, 0, n);
        }
        return bytes.ToArray();
    }

    private async Task<HttpResponseMessage> SendAsync(Uri url, CancellationToken ct, long offset = 0)
    {
        bool metadata = url == Index;
        for (int hop = 0; ; hop++)
        {
            using var request = new HttpRequestMessage(HttpMethod.Get, url);
            request.Headers.UserAgent.ParseAdd(BuildInfo.UserAgent);
            if (offset > 0) request.Headers.Range = new System.Net.Http.Headers.RangeHeaderValue(offset, null);
            if (metadata)
            {
                request.Headers.Accept.ParseAdd("application/vnd.github+json");
                request.Headers.Add("X-GitHub-Api-Version", "2026-03-10");
            }
            var response = await http.SendAsync(request, HttpCompletionOption.ResponseHeadersRead, ct).ConfigureAwait(false);
            if (response.StatusCode == HttpStatusCode.OK || offset > 0 && response.StatusCode == HttpStatusCode.PartialContent)
                return response;
            using (response)
            {
                if (response.StatusCode is not (HttpStatusCode.MovedPermanently or HttpStatusCode.Found or
                    HttpStatusCode.SeeOther or HttpStatusCode.TemporaryRedirect or HttpStatusCode.PermanentRedirect))
                    throw new HttpRequestException("GitHub 请求失败。", null, response.StatusCode);
                if (metadata || url == Feed || hop >= 3 || response.Headers.Location is not { IsAbsoluteUri: true } target ||
                    target.Scheme != Uri.UriSchemeHttps || !target.IsDefaultPort || target.UserInfo.Length != 0 ||
                    target.Fragment.Length != 0 || target.Host is not ("release-assets.githubusercontent.com"
                        or "objects.githubusercontent.com" or "github-releases.githubusercontent.com"))
                    throw new InvalidDataException("GitHub 返回了不允许的下载跳转。");
                url = target;
            }
        }
    }

    // A signed asset redirect can contain temporary credentials. Never surface the raw request exception.
    private static async Task<T> WithTimeout<T>(Func<CancellationToken, Task<T>> work, TimeSpan timeout, CancellationToken ct)
    {
        using var deadline = CancellationTokenSource.CreateLinkedTokenSource(ct);
        deadline.CancelAfter(timeout);
        ct.ThrowIfCancellationRequested();
        try { return await work(deadline.Token).ConfigureAwait(false); }
        catch (OperationCanceledException) when (ct.IsCancellationRequested) { throw new OperationCanceledException(ct); }
        catch (OperationCanceledException) { throw new TimeoutException("连接 GitHub 超时，请稍后重试。"); }
        catch (HttpRequestException e)
        {
            var text = e.StatusCode is HttpStatusCode.Forbidden or HttpStatusCode.TooManyRequests
                ? "GitHub 暂时限制了请求，请稍后重试。" : "连接 GitHub 失败，请检查网络或系统代理。";
            throw new HttpRequestException(text, null, e.StatusCode);
        }
        catch (FormatException) { throw new InvalidDataException("GitHub 返回的下载地址或响应头无效。"); }
        catch (IOException) { throw new IOException("读取更新数据或写入安装包失败，请检查网络和可用磁盘空间。"); }
    }
}
