using System.Net;
using System.Net.Http.Headers;
using System.Security.Cryptography;
using System.Text;

namespace Kazumi.Core;

public sealed class OfflineTransfer
{
    public const long MaxEpisode = 4L * 1024 * 1024 * 1024;
    private const int MaxPart = 64 * 1024 * 1024, MaxList = 1024 * 1024;
    private static readonly Lazy<HttpClient> Public = new(RuleClient.CreatePublicClient);
    private readonly OfflineFiles files;
    private readonly HttpClient http;

    public OfflineTransfer(OfflineFiles files) : this(files, Public.Value) { }
    internal OfflineTransfer(OfflineFiles files, HttpClient client) => (this.files, http) = (files, client);

    public async Task<string> FetchAsync(OfflineJob job, PlaySource source, int height,
        IProgress<OfflineProgress>? progress, CancellationToken ct)
    {
        if (job.State != OfflineState.Queued || source.Rule?.WebPage == true ||
            !OfflineJob.IsDirect(source.Address, out var uri) || uri == null ||
            !job.Matches(source))
            throw new InvalidDataException("未找到原先确认的 HTTPS 直链。");
        ct.ThrowIfCancellationRequested();
        string folder = files.Folder(job, true);
        try
        {
            if (uri.AbsolutePath.EndsWith(".m3u8", StringComparison.OrdinalIgnoreCase))
                return await HlsAsync(job, uri, folder, height, progress, ct).ConfigureAwait(false);
            return await Mp4Async(uri, folder, progress, ct).ConfigureAwait(false);
        }
        catch (OperationCanceledException) when (!ct.IsCancellationRequested)
        { throw new TimeoutException("读取视频超时。"); }
        catch (HttpRequestException)
        { throw new HttpRequestException("连接视频站点失败，检查网络或更换来源。"); }
    }

    // No automatic redirects, cookies, login headers or proxy. The shared transport pins validated public DNS addresses.
    private async Task<HttpResponseMessage> GetAsync(Uri uri, CancellationToken ct, long offset = 0, EntityTagHeaderValue? etag = null)
    {
        using var request = new HttpRequestMessage(HttpMethod.Get, uri);
        request.Headers.UserAgent.ParseAdd(BuildInfo.UserAgent);
        request.Headers.AcceptEncoding.ParseAdd("identity");
        if (offset > 0 && etag != null)
        {
            request.Headers.Range = new RangeHeaderValue(offset, null);
            request.Headers.IfRange = new RangeConditionHeaderValue(etag);
        }
        return await http.SendAsync(request, HttpCompletionOption.ResponseHeadersRead, ct).ConfigureAwait(false);
    }

    private static async Task<long> CopyAsync(HttpResponseMessage response, Stream output, long limit,
        string? folder, Action<long>? update, CancellationToken ct)
    {
        var length = response.Content.Headers.ContentLength;
        if (length > limit || limit <= 0) throw new InvalidDataException("超过离线下载大小限制。");
        if (folder != null) OfflineFiles.Reserve(folder, length ?? Math.Min(limit, 8 * 1024 * 1024));
        await using var stream = await response.Content.ReadAsStreamAsync(ct).ConfigureAwait(false);
        using var idle = CancellationTokenSource.CreateLinkedTokenSource(ct);
        var buffer = new byte[81920];
        long received = 0, report = 0, check = 0;
        while (true)
        {
            idle.CancelAfter(TimeSpan.FromSeconds(30));
            int count = await stream.ReadAsync(buffer, idle.Token).ConfigureAwait(false);
            if (count == 0) break;
            received += count;
            if (received > limit || received > length) throw new InvalidDataException("下载内容超出声明大小或上限。");
            if (folder != null && received >= check)
            {
                OfflineFiles.Reserve(folder, Math.Min(limit - received + count, 8 * 1024 * 1024));
                check = received + 8 * 1024 * 1024;
            }
            await output.WriteAsync(buffer.AsMemory(0, count), ct).ConfigureAwait(false);
            if (received >= report)
            {
                update?.Invoke(received);
                report = received + 1024 * 1024;
            }
        }
        if (received == 0 || length.HasValue && length != received)
            throw new InvalidDataException("下载内容不完整。");
        update?.Invoke(received);
        return received;
    }

    private async Task<string> Mp4Async(Uri url, string folder, IProgress<OfflineProgress>? progress, CancellationToken ct)
    {
        string partial = Path.Combine(folder, "video.part"), path = Path.Combine(folder, "video.mp4");
        string resume = Path.Combine(folder, "resume.txt");
        long offset = 0;
        EntityTagHeaderValue? tag = null;
        if (new FileInfo(partial) is { Exists: true, Length: > 0 and < MaxEpisode } file &&
            new FileInfo(resume) is { Exists: true, Length: > 0 and <= 512 } &&
            EntityTagHeaderValue.TryParse(await File.ReadAllTextAsync(resume, ct).ConfigureAwait(false), out tag)
            && !tag.IsWeak && tag.Tag != "*") offset = file.Length;

        using var response = await GetAsync(url, ct, offset, tag).ConfigureAwait(false);
        if (response.StatusCode == HttpStatusCode.RequestedRangeNotSatisfiable && offset > 0)
        {
            File.Delete(partial);
            File.Delete(resume);
            return await Mp4Async(url, folder, progress, ct).ConfigureAwait(false);
        }
        long? total;
        if (response.StatusCode == HttpStatusCode.PartialContent)
        {
            var range = response.Content.Headers.ContentRange;
            if (offset <= 0 || !Equals(response.Headers.ETag, tag) ||
                range?.Unit != "bytes" || range.From != offset || range.Length is not (> 0 and <= MaxEpisode) ||
                range.To != range.Length - 1 || range.Length <= offset || response.Content.Headers.ContentLength != range.Length - offset)
            {
                File.Delete(resume);
                throw new InvalidDataException("站点返回了不匹配的续传片段，请重新下载。");
            }
            total = range.Length;
        }
        else
        {
            RequireComplete(response);
            offset = 0;
            total = response.Content.Headers.ContentLength;
            if (total > MaxEpisode) throw new InvalidDataException("单集超过 4 GiB 上限。");
            File.Delete(partial);
            File.Delete(resume);
            if (total.HasValue && response.Headers.ETag is { IsWeak: false } fresh && fresh.Tag != "*" && fresh.Tag.Length <= 256)
                await File.WriteAllTextAsync(resume, fresh.ToString(), ct).ConfigureAwait(false);
        }
        await using (var output = new FileStream(partial, offset == 0 ? FileMode.CreateNew : FileMode.Append,
            FileAccess.Write, FileShare.None, 81920, true))
        {
            if (output.Length != offset) throw new InvalidDataException("本地续传文件已变化。");
            long bytes = await CopyAsync(response, output, (total ?? MaxEpisode) - offset, folder,
                n => progress?.Report(new(offset + n, total)), ct).ConfigureAwait(false);
            if (total.HasValue && bytes + offset != total) throw new InvalidDataException("MP4 文件不完整。");
        }
        ValidateContainer(partial, ".mp4");
        ct.ThrowIfCancellationRequested();
        FileMoves.Replace(partial, path, ct);
        File.Delete(resume);
        return path;
    }

    private static void RequireComplete(HttpResponseMessage response)
    {
        if (response.StatusCode != HttpStatusCode.OK || response.Content.Headers.ContentRange != null)
            throw new InvalidDataException($"站点未返回完整内容（HTTP {(int)response.StatusCode}）。");
    }

    private async Task<string> ReadListAsync(Uri url, CancellationToken ct)
    {
        using var response = await GetAsync(url, ct).ConfigureAwait(false);
        RequireComplete(response);
        using var bytes = new MemoryStream();
        await CopyAsync(response, bytes, MaxList, null, null, ct).ConfigureAwait(false);
        try { return new UTF8Encoding(false, true).GetString(bytes.ToArray()); }
        catch (DecoderFallbackException) { throw new InvalidDataException("HLS 清单必须使用 UTF-8。"); }
    }

    private async Task<string> HlsAsync(OfflineJob job, Uri url, string folder, int height, IProgress<OfflineProgress>? progress, CancellationToken ct)
    {
        string body = await ReadListAsync(url, ct).ConfigureAwait(false);
        if (OfflinePlaylist.Variant(url, body, height) is { } variant)
        {
            url = variant;
            body = await ReadListAsync(url, ct).ConfigureAwait(false);
        }
        var playlist = OfflinePlaylist.Parse(url, body);
        string index = Path.Combine(folder, "index.sha256"), temp = Path.Combine(folder, "segment.part");
        string fingerprint = Convert.ToHexString(SHA256.HashData(Encoding.UTF8.GetBytes(url.AbsoluteUri + "\n" + body)));
        if (new FileInfo(index) is not { Exists: true, Length: 64 } ||
            await File.ReadAllTextAsync(index, ct).ConfigureAwait(false) != fingerprint)
        {
            ct.ThrowIfCancellationRequested();
            files.Reset(job);
            await File.WriteAllTextAsync(index, fingerprint, ct).ConfigureAwait(false);
        }
        // A fixed-length digest per segment is valid only for this exact manifest and rendition.
        string journal = Path.Combine(folder, "segments.txt");
        await using var log = new FileStream(journal, FileMode.OpenOrCreate, FileAccess.ReadWrite, FileShare.None, 4096, true);
        if (log.Length > OfflinePlaylist.MaxParts * 32L + 32) throw new InvalidDataException("分段记录无效。");
        long received = 0;
        for (int i = 0; i < playlist.Parts.Count; ++i)
        {
            ct.ThrowIfCancellationRequested();
            var item = playlist.Parts[i];
            var path = Path.Combine(folder, item.Name);
            long available = Math.Min(MaxPart, MaxEpisode - received);
            if (available <= 0) throw new InvalidDataException("单集超过 4 GiB 上限。");
            var file = new FileInfo(path);
            bool reuse = false;
            if (file.Exists && file.Length is > 0 and <= MaxPart && file.Length <= available && log.Length >= (i + 1) * 32L)
            {
                var saved = new byte[32];
                log.Position = i * 32L;
                await log.ReadExactlyAsync(saved, ct).ConfigureAwait(false);
                await using var input = File.OpenRead(path);
                byte[] actual = await SHA256.HashDataAsync(input, ct).ConfigureAwait(false);
                reuse = saved.SequenceEqual(actual);
            }
            if (reuse) received += file.Length;
            else
            {
                using var response = await GetAsync(item.Remote, ct).ConfigureAwait(false);
                RequireComplete(response);
                File.Delete(temp);
                await using (var output = new FileStream(temp, FileMode.CreateNew, FileAccess.Write, FileShare.None, 81920, true))
                    received += await CopyAsync(response, output, available, folder,
                        n => progress?.Report(new(received + n, null, i, playlist.Parts.Count)), ct).ConfigureAwait(false);
                ValidateContainer(temp, Path.GetExtension(path));
                FileMoves.Replace(temp, path, ct);
                await using var input = File.OpenRead(path);
                log.Position = i * 32L;
                await log.WriteAsync(await SHA256.HashDataAsync(input, ct).ConfigureAwait(false), ct).ConfigureAwait(false);
                await log.FlushAsync(ct).ConfigureAwait(false);
            }
            progress?.Report(new(received, null, i + 1, playlist.Parts.Count));
        }
        var local = Path.Combine(folder, "local.m3u8");
        File.Delete(temp);
        await File.WriteAllTextAsync(temp, playlist.LocalText(), ct).ConfigureAwait(false);
        FileMoves.Replace(temp, local, ct);
        return local;
    }

    private static void ValidateContainer(string path, string extension)
    {
        using var file = File.OpenRead(path);
        Span<byte> header = stackalloc byte[189];
        int read = file.ReadAtLeast(header, header.Length, throwOnEndOfStream: false);
        if (extension == ".ts" && file.Length % 188 == 0 && read == header.Length && header[0] == 0x47 && header[188] == 0x47) return;
        if (read >= 12)
        {
            string box = Encoding.ASCII.GetString(header[4..8]);
            if (extension == ".mp4" && box == "ftyp" || extension == ".m4s" && box is "styp" or "moof" or "sidx" or "emsg") return;
        }
        throw new InvalidDataException("下载内容与视频格式不符。");
    }
}
