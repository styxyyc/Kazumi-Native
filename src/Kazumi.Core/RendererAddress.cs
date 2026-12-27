using System.Net;
using System.Text;
using System.Xml;
using System.Xml.Linq;

namespace Kazumi.Core;

public sealed partial class Library
{
    // Local opt-in only. Opening the player does not contact a remembered device.
    public string? RendererAddress { get; set; }
}

public sealed class RendererAddress
{
    public Uri Description { get; }
    private RendererAddress(Uri description) => Description = description;

    public static RendererAddress Parse(string text)
    {
        string address = text.Trim();
        if (!address.Contains("://", StringComparison.Ordinal)) address = "http://" + address;
        if (!ValidText(address) || !Uri.TryCreate(address, UriKind.Absolute, out var url) || !Valid(url) ||
            !IPAddress.TryParse(url.IdnHost, out var ip) || !Private(ip))
            throw new InvalidDataException("请填写局域网 IP 形式的设备描述网址，去掉账号、密码和查询参数。");

        // Disallow legacy integer, octal and abbreviated spellings that Uri may silently reinterpret.
        string authority = address[(address.IndexOf("://", StringComparison.Ordinal) + 3)..].Split('/')[0];
        if (authority.Contains('%') || authority.Contains('@') || authority.EndsWith(':') ||
            (ip.GetAddressBytes().Length == 4 && authority.Split(':')[0] != ip.ToString()))
            throw new InvalidDataException("请使用标准局域网 IP 地址。");
        return new(url);
    }

    internal static bool Private(IPAddress ip)
    {
        var bytes = ip.GetAddressBytes();
        if (bytes.Length == 16) return (bytes[0] & 0xfe) == 0xfc;
        return bytes[0] == 10 || bytes[0] == 172 && bytes[1] is >= 16 and <= 31 ||
            bytes[0] == 192 && bytes[1] == 168;
    }

    private static bool ValidText(string text)
    {
        if (string.IsNullOrWhiteSpace(text) || Encoding.UTF8.GetByteCount(text) > 2048 ||
            text.Any(char.IsWhiteSpace) || text.IndexOfAny(['\\', '#', '?', '@']) >= 0) return false;
        for (int i = 0; i < text.Length; i++)
            if (text[i] == '%' && (i + 2 >= text.Length || !char.IsAsciiHexDigit(text[i + 1]) ||
                !char.IsAsciiHexDigit(text[i + 2]))) return false;
        var decoded = Uri.UnescapeDataString(text);
        return !decoded.Contains('\\') && !decoded.Any(char.IsControl);
    }

    private static bool Valid(Uri url) => url.Scheme is "http" or "https" && url.Port is > 0 and <= 65535 &&
        url.UserInfo.Length == 0 && url.Fragment.Length == 0 && url.Query.Length == 0 &&
        url.HostNameType is UriHostNameType.IPv4 or UriHostNameType.IPv6 && ValidText(url.AbsoluteUri);

    internal Uri Resolve(string text, Uri? root = null)
    {
        if (!ValidText(text) || !Uri.TryCreate(root ?? Description, text, out var target) || !Valid(target) ||
            target.Scheme != Description.Scheme || target.IdnHost != Description.IdnHost || target.Port != Description.Port)
            throw new InvalidDataException("设备控制地址不属于已确认的 IP、协议和端口。");
        return target;
    }
}

public sealed class RendererDevice
{
    public string Name { get; }
    public RendererAddress Address { get; }
    internal string Service { get; }
    internal Uri Endpoint { get; }

    private RendererDevice(RendererAddress address, string name, string service, Uri endpoint) =>
        (Address, Name, Service, Endpoint) = (address, name, service, endpoint);

    internal static RendererDevice Read(RendererAddress address, byte[] data)
    {
        var root = RendererXml.Parse(data);
        if (root.Name.LocalName != "root") throw new InvalidDataException("设备描述格式无效。");
        var description = root.Field("URLBase");
        var baseUri = description.Length > 0 ? address.Resolve(description) : address.Description;
        foreach (var device in Devices(root))
        {
            if (!Supported(device.Field("deviceType"), "device:MediaRenderer")) continue;
            foreach (var service in device.Elements().Where(n => n.Name.LocalName == "serviceList")
                .SelectMany(n => n.Elements()).Where(n => n.Name.LocalName == "service"))
            {
                string kind = service.Field("serviceType");
                if (!Supported(kind, "service:AVTransport")) continue;
                string name = new(device.Field("friendlyName").Where(c => !char.IsControl(c) &&
                    char.GetUnicodeCategory(c) != System.Globalization.UnicodeCategory.Format).Take(96).ToArray());
                return new(address, string.IsNullOrWhiteSpace(name) ? address.Description.Host : name,
                    kind, address.Resolve(service.Field("controlURL"), baseUri));
            }
        }
        throw new InvalidDataException("没有找到支持 AVTransport 的 DLNA 播放设备。");

        static bool Supported(string name, string kind) =>
            name == $"urn:schemas-upnp-org:{kind}:1" || name == $"urn:schemas-upnp-org:{kind}:2" ||
            name == $"urn:schemas-upnp-org:{kind}:3";

        static IEnumerable<XElement> Devices(XElement node)
        {
            foreach (var element in node.Elements().Where(n => n.Name.LocalName is "device" or "deviceList"))
            {
                if (element.Name.LocalName == "device") yield return element;
                foreach (var child in Devices(element)) yield return child;
            }
        }
    }
}

internal static class RendererXml
{
    internal const int Limit = 512 * 1024;

    internal static string Field(this XElement parent, string key)
    {
        var elements = parent.Elements().Where(n => n.Name.LocalName == key).Take(2).ToArray();
        if (elements.Length > 1 || elements.FirstOrDefault()?.HasElements == true)
            throw new InvalidDataException("设备返回了重复或无效的属性。");
        return elements.FirstOrDefault()?.Value.Trim() ?? "";
    }

    internal static XElement Parse(byte[] data)
    {
        if (data.Length is 0 or > Limit) throw new InvalidDataException("设备返回的数据为空或过大。");
        try
        {
            string xml = new UTF8Encoding(false, true).GetString(data).TrimStart('\uFEFF');
            var settings = new XmlReaderSettings
            {
                DtdProcessing = DtdProcessing.Prohibit, XmlResolver = null, MaxCharactersInDocument = Limit,
                IgnoreComments = true, IgnoreProcessingInstructions = true
            };
            using var scan = XmlReader.Create(new StringReader(xml), settings);
            int count = 0;
            while (scan.Read())
                if (scan.NodeType == XmlNodeType.Element && (++count > 4096 || scan.Depth >= 32 || scan.Name.Length > 160 || scan.AttributeCount > 64))
                    throw new InvalidDataException("设备描述层级过深或过于复杂。");
            using var reader = XmlReader.Create(new StringReader(xml), settings);
            return XElement.Load(reader);
        }
        catch (Exception e) when (e is XmlException or DecoderFallbackException)
        {
            throw new InvalidDataException("设备返回的 XML 无效。");
        }
    }
}
