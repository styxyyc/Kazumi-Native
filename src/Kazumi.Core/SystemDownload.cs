using System.Net;
using System.Net.Http.Headers;
using System.Security.Cryptography;
using System.Text;

namespace Kazumi.Core;

/// A job is tied to its own BITS id, one canonical address hash and one generated destination.
/// The original URL is already in the library. Never log it or store extra copies in the queue.
public sealed record SystemTransfer(Guid Id, long Bytes, string AddressHash)
{
    public bool Valid() => Id != Guid.Empty && Bytes is > 0 and <= OfflineTransfer.MaxEpisode &&
        AddressHash is { Length: 64 } && AddressHash.All(char.IsAsciiHexDigit);
    public static string Fingerprint(Uri address) => Convert.ToHexString(SHA256.HashData(Encoding.UTF8.GetBytes(address.AbsoluteUri)));
}

public static class SystemDownload
{
    private static readonly Lazy<HttpClient> Client = new(RuleClient.CreatePublicClient);

    // BITS owns another persistent queue. Never hand it rule results or URLs with
    // credentials, fragments or query parameters. Plain HTTPS on port 443 only.
    public static Uri? Eligible(PlaySource? source)
    {
        if (source is not { Rule: null, Online: true } || !OfflineJob.IsDirect(source.Address, out var uri) ||
            uri == null || !uri.IsDefaultPort || uri.Query.Length != 0 || uri.Fragment.Length != 0 ||
            uri.UserInfo.Length != 0 || !uri.AbsolutePath.EndsWith(".mp4", StringComparison.OrdinalIgnoreCase))
            return null;
        return uri;
    }

    public static Task<long> MeasureAsync(PlaySource source, CancellationToken ct) => MeasureAsync(Client.Value, source, ct);
    internal static async Task<long> MeasureAsync(HttpClient client, PlaySource source, CancellationToken ct)
    {
        var uri = Eligible(source) ?? throw new InvalidDataException("系统下载仅接受没有查询参数的公开 HTTPS MP4 直链。");
        using var head = new HttpRequestMessage(HttpMethod.Head, uri);
        head.Headers.AcceptEncoding.ParseAdd("identity");
        using var metadata = await client.SendAsync(head, HttpCompletionOption.ResponseHeadersRead, ct).ConfigureAwait(false);
        if (metadata.StatusCode != HttpStatusCode.OK || metadata.Content.Headers.ContentLength is not long bytes ||
            bytes is <= 0 or > OfflineTransfer.MaxEpisode || metadata.Content.Headers.ContentEncoding.Count > 0)
            throw new InvalidDataException("服务器没有提供有效的文件大小，或超过 4 GiB。可重选来源。");
        using var get = new HttpRequestMessage(HttpMethod.Get, uri);
        get.Headers.Range = new RangeHeaderValue(0, 0);
        get.Headers.AcceptEncoding.ParseAdd("identity");
        using var probe = await client.SendAsync(get, HttpCompletionOption.ResponseHeadersRead, ct).ConfigureAwait(false);
        if (probe.StatusCode != HttpStatusCode.PartialContent || probe.Content.Headers.ContentLength != 1 ||
            probe.Content.Headers.ContentRange is not { Unit: "bytes", From: 0, To: 0 } part || part.Length != bytes ||
            probe.Content.Headers.ContentEncoding.Count > 0)
            throw new InvalidDataException("服务器不支持稳定的分段读取，请改用应用内下载。");
        return bytes;
    }
}
