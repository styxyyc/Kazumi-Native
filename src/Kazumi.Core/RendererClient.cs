using System.Globalization;
using System.Net;
using System.Text;
using System.Xml.Linq;

namespace Kazumi.Core;

public sealed class RendererClient
{
    private static readonly XNamespace Soap = "http://schemas.xmlsoap.org/soap/envelope/";
    private static readonly HttpClient Lan = new(new SocketsHttpHandler
    {
        AllowAutoRedirect = false, UseCookies = false, UseProxy = false, MaxResponseHeadersLength = 24,
        ConnectTimeout = TimeSpan.FromSeconds(4), PooledConnectionLifetime = TimeSpan.FromMinutes(1)
    });
    private readonly HttpClient http;
    private readonly Func<string, CancellationToken, Task<IPAddress[]>> lookup;

    public RendererClient() : this(Lan, Dns.GetHostAddressesAsync) { }
    internal RendererClient(HttpClient http, Func<string, CancellationToken, Task<IPAddress[]>> lookup) =>
        (this.http, this.lookup) = (http, lookup);

    // A device must be checked explicitly before the caller can obtain a control endpoint.
    public async Task<RendererDevice> IdentifyAsync(RendererAddress address, CancellationToken ct = default)
    {
        using var request = new HttpRequestMessage(HttpMethod.Get, address.Description);
        return RendererDevice.Read(address, await ReadAsync(request, ct).ConfigureAwait(false));
    }

    public static Uri? DirectMedia(Library library, PlaySource source, string playable)
    {
        if (!source.Online || source.Rule?.WebPage == true || !OfflineJob.IsDirect(playable, out var url) ||
            url == null || !OfflineJob.IsDirect(source.Address, out var original) || url.AbsoluteUri != original?.AbsoluteUri)
            return null;
        if (source.Rule is { } rule && !SourceDiscovery.Enabled(library)
            .Any(client => client.Name == rule.Name && client.Host == rule.Host && !client.UseWebView)) return null;
        return url;
    }

    internal async Task SetMediaAsync(RendererDevice device, Uri media, CancellationToken ct)
    {
        if (!media.IsAbsoluteUri || !OfflineJob.IsDirect(media.AbsoluteUri, out _))
            throw new InvalidDataException("仅支持授权的公网 HTTPS 视频直链。");
        using var timeout = CancellationTokenSource.CreateLinkedTokenSource(ct);
        timeout.CancelAfter(TimeSpan.FromSeconds(6));
        // No video request and no server on this computer. Only the receiver will fetch the chosen URL.
        var addresses = await lookup(media.IdnHost, timeout.Token).ConfigureAwait(false);
        if (addresses.Length == 0 || !addresses.All(RuleClient.PublicAddress))
            throw new InvalidDataException("视频地址未能确认为公网来源。");
        ct.ThrowIfCancellationRequested();
        await InvokeAsync(device, "SetAVTransportURI", ct, new XElement("CurrentURI", media.AbsoluteUri),
            new XElement("CurrentURIMetaData", "")).ConfigureAwait(false);
    }

    // A local URL can only be obtained from a live, receiver-bound file handle.
    // Keep the public URL and DNS checks above mandatory for every other request.
    internal Task SetLocalMediaAsync(RendererDevice device, LocalVideoShare video, CancellationToken ct)
    {
        if (!video.Matches(device)) throw new InvalidDataException("本地投屏已结束或设备已变更，请重新确认。");
        ct.ThrowIfCancellationRequested();
        return InvokeAsync(device, "SetAVTransportURI", ct, new XElement("CurrentURI", video.Address.AbsoluteUri),
            new XElement("CurrentURIMetaData", ""));
    }

    internal Task PlayAsync(RendererDevice device, CancellationToken ct) =>
        InvokeAsync(device, "Play", ct, new XElement("Speed", "1"));
    internal Task PauseAsync(RendererDevice device, CancellationToken ct) => InvokeAsync(device, "Pause", ct);
    internal Task StopAsync(RendererDevice device, CancellationToken ct) => InvokeAsync(device, "Stop", ct);
    internal Task SeekAsync(RendererDevice device, long milliseconds, CancellationToken ct)
    {
        long seconds = Math.Clamp(milliseconds / 1000, 0, 360000 - 1);
        var target = FormattableString.Invariant($"{seconds / 3600:00}:{seconds / 60 % 60:00}:{seconds % 60:00}");
        return InvokeAsync(device, "Seek", ct, new XElement("Unit", "REL_TIME"), new XElement("Target", target));
    }

    internal async Task<(string Identity, long? Position, long? Duration)> PositionAsync(RendererDevice device, CancellationToken ct)
    {
        var response = await InvokeAsync(device, "GetPositionInfo", ct).ConfigureAwait(false);
        return (response.Field("TrackURI"), ParseTime(response.Field("RelTime")), ParseTime(response.Field("TrackDuration")));
    }

    internal async Task<RendererState> StateAsync(RendererDevice device, CancellationToken ct)
    {
        var response = await InvokeAsync(device, "GetTransportInfo", ct).ConfigureAwait(false);
        return response.Field("CurrentTransportState") switch
        {
            "PLAYING" => RendererState.Playing,
            "TRANSITIONING" => RendererState.Loading,
            "PAUSED_PLAYBACK" => RendererState.Paused,
            "STOPPED" or "NO_MEDIA_PRESENT" => RendererState.Stopped,
            _ => RendererState.Unknown
        };
    }

    private static long? ParseTime(string value)
    {
        var pieces = value.Split(':');
        if (pieces.Length != 3 ||
            !int.TryParse(pieces[0], NumberStyles.None, CultureInfo.InvariantCulture, out var h) || h is < 0 or > 99 ||
            !int.TryParse(pieces[1], NumberStyles.None, CultureInfo.InvariantCulture, out var m) || m is < 0 or > 59 ||
            !decimal.TryParse(pieces[2], NumberStyles.AllowDecimalPoint, CultureInfo.InvariantCulture, out var s) || s is < 0 or >= 60)
            return null;
        return 3600000L * h + 60000L * m + (long)(1000 * s);
    }

    private async Task<XElement> InvokeAsync(RendererDevice device, string action, CancellationToken ct, params XElement[] args)
    {
        XNamespace service = device.Service;
        var envelope = new XElement(Soap + "Envelope", new XAttribute(XNamespace.Xmlns + "s", Soap.NamespaceName),
            new XAttribute(Soap + "encodingStyle", "http://schemas.xmlsoap.org/soap/encoding/"),
            new XElement(Soap + "Body", new XElement(service + action, new XAttribute(XNamespace.Xmlns + "u", device.Service),
                new XElement("InstanceID", 0), args)));
        using var request = new HttpRequestMessage(HttpMethod.Post, device.Endpoint)
        {
            Content = new StringContent(envelope.ToString(SaveOptions.DisableFormatting), Encoding.UTF8, "text/xml")
        };
        request.Headers.Add("SOAPACTION", $"\"{device.Service}#{action}\"");
        var reply = RendererXml.Parse(await ReadAsync(request, ct).ConfigureAwait(false));
        var bodies = reply.Elements(Soap + "Body").ToArray();
        if (reply.Name != Soap + "Envelope" || bodies.Length != 1 || bodies[0].Elements().Count() != 1 ||
            bodies[0].Element(service + (action + "Response")) is not { } response)
            throw new InvalidDataException("设备没有确认这次操作。");
        return response;
    }

    private async Task<byte[]> ReadAsync(HttpRequestMessage request, CancellationToken ct)
    {
        using var timeout = CancellationTokenSource.CreateLinkedTokenSource(ct);
        timeout.CancelAfter(TimeSpan.FromSeconds(8));
        using var response = await http.SendAsync(request, HttpCompletionOption.ResponseHeadersRead, timeout.Token).ConfigureAwait(false);
        if (response.StatusCode != HttpStatusCode.OK || response.Content.Headers.ContentLength > RendererXml.Limit)
            throw new InvalidDataException("设备没有正常回应，请检查地址或设备的投屏设置。");
        await using var stream = await response.Content.ReadAsStreamAsync(timeout.Token).ConfigureAwait(false);
        using var bytes = new MemoryStream();
        var buffer = new byte[16384];
        int count;
        while ((count = await stream.ReadAsync(buffer, timeout.Token).ConfigureAwait(false)) != 0)
        {
            if (count + bytes.Length > RendererXml.Limit) throw new InvalidDataException("设备返回的数据超过 512 KiB。");
            bytes.Write(buffer, 0, count);
        }
        return bytes.ToArray();
    }

    public static bool Failure(Exception e) => e is IOException or UnauthorizedAccessException or HttpRequestException or OperationCanceledException or
        System.Net.Sockets.SocketException or InvalidDataException or FormatException or TimeoutException or ArgumentException or NotSupportedException;

    public static string Message(Exception e) => e is InvalidDataException ? e.Message :
        "无法联系设备，请检查局域网连接和设备的投屏设置。";
}
