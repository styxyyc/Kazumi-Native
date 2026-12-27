using System.Net;
using System.Text;
using System.Xml.Linq;
using Kazumi.Core;

namespace Kazumi.Tests;

internal static class RendererTests
{
    private const string Address = "http://192.168.1.20:1400/device/description.xml";
    private const string Endpoint = "http://192.168.1.20:1400/upnp/play";
    private const string Media = "https://video.example.org/movie.mp4?token=private&n=4";
    private const string Service = "urn:schemas-upnp-org:service:AVTransport:2";
    private const string Description = $"""
        <root xmlns="urn:schemas-upnp-org:device-1-0">
          <URLBase>http://192.168.1.20:1400/upnp/</URLBase>
          <device><deviceList><device>
            <deviceType>urn:schemas-upnp-org:device:MediaRenderer:1</deviceType>
            <friendlyName>客厅电视</friendlyName>
            <serviceList><service>
              <serviceType>{Service}</serviceType>
              <controlURL>play</controlURL>
            </service></serviceList>
          </device></deviceList></device>
        </root>
        """;
    private static readonly XNamespace Soap = "http://schemas.xmlsoap.org/soap/envelope/";

    private static void Check(bool value)
    {
        if (!value) throw new Exception("Renderer test assertion failed");
    }

    private static void Reject(Action action)
    {
        try { action(); }
        catch (InvalidDataException) { return; }
        throw new Exception("Expected renderer input rejection");
    }

    private static async Task RejectAsync(Func<Task> action)
    {
        try { await action(); }
        catch (InvalidDataException e) { Check(!e.Message.Contains("private")); return; }
        throw new Exception("Expected renderer transport rejection");
    }

    private sealed class Receiver : HttpMessageHandler
    {
        public List<string> Actions { get; } = [];
        public string Identity = Media, Elapsed = "00:00:35.750", State = "PLAYING";
        public string Body = Description;
        public HttpStatusCode Code = HttpStatusCode.OK;
        public bool Broken, WrongAction, MissingIdentity;
        public string? LastSeek;
        public int Checks;
        public TaskCompletionSource? Locked;

        protected override async Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken ct)
        {
            Check(request.Headers.Authorization == null && !request.Headers.Contains("Cookie"));
            if (request.Method == HttpMethod.Get)
            {
                Check(request.RequestUri?.AbsoluteUri == Address && request.Content == null);
                Checks++;
                return new(Code) { Content = new StringContent(Body) };
            }
            Check(request.Method == HttpMethod.Post && request.RequestUri?.AbsoluteUri == Endpoint);
            string xml = await request.Content!.ReadAsStringAsync(ct);
            var envelope = XElement.Parse(xml);
            Check(envelope.Name == Soap + "Envelope");
            var call = envelope.Element(Soap + "Body")!.Elements().Single();
            var name = call.Name.LocalName;
            Check(call.Name.NamespaceName == Service && call.Element("InstanceID")?.Value == "0");
            Check(request.Headers.GetValues("SOAPACTION").Single() == $"\"{Service}#{name}\"");
            Actions.Add(name);
            if (Broken) throw new HttpRequestException("private");
            XNamespace ns = Service;
            var result = new XElement(ns + (WrongAction ? "Fault" : name + "Response"));
            if (name != "SetAVTransportURI") Check(!xml.Contains("private"));
            switch (name)
            {
                case "SetAVTransportURI":
                    Check(call.Element("CurrentURI")?.Value == Media && xml.Contains("&amp;n=4") &&
                        call.Element("CurrentURIMetaData")?.Value == "");
                    break;
                case "Play": Check(call.Element("Speed")?.Value == "1"); break;
                case "Pause":
                case "Stop": break;
                case "Seek":
                    Check(call.Element("Unit")?.Value == "REL_TIME");
                    LastSeek = call.Element("Target")?.Value;
                    break;
                case "GetPositionInfo":
                    if (Locked != null) await Locked.Task.WaitAsync(ct);
                    if (!MissingIdentity) result.Add(new XElement("TrackURI", Identity));
                    result.Add(new XElement("RelTime", Elapsed), new XElement("TrackDuration", "01:01:01"));
                    break;
                case "GetTransportInfo":
                    result.Add(new XElement("CurrentTransportState", State));
                    break;
                default: throw new Exception("Unexpected renderer command");
            }
            var response = new XElement(Soap + "Envelope", new XElement(Soap + "Body", result));
            return new(Code) { Content = new StringContent(response.ToString()) };
        }
    }

    public static async Task Run()
    {
        AddressesAndXml();
        var handler = new Receiver();
        using var http = new HttpClient(handler);
        int lookups = 0;
        bool publicHost = true;
        var client = new RendererClient(http, (host, ct) =>
        {
            Check(host == "video.example.org");
            ct.ThrowIfCancellationRequested();
            lookups++;
            IPAddress[] ips = publicHost ? [IPAddress.Parse("1.1.1.1")] : [IPAddress.Parse("1.1.1.1"), IPAddress.Parse("10.0.0.1")];
            return Task.FromResult(ips);
        });
        var address = RendererAddress.Parse(Address);
        var device = await client.IdentifyAsync(address);
        Check(device.Name == "客厅电视" && device.Endpoint.AbsoluteUri == Endpoint && device.Service == Service);
        Check(handler.Checks == 1 && handler.Actions.Count == 0 && lookups == 0);
        handler.Code = HttpStatusCode.Redirect;
        await RejectAsync(() => client.IdentifyAsync(address));
        handler.Code = HttpStatusCode.OK;
        handler.Body = new string('x', 512 * 1024 + 1);
        await RejectAsync(() => client.IdentifyAsync(address));
        Check(handler.Checks == 3);
        foreach (var invalid in new[] { "file:///D:/local.mp4", "http://video.example.org/a.mp4", "https://127.0.0.1/a.mp4", "https://video.example.org/page" })
            await RejectAsync(() => new RendererSession(client, device, new(invalid)).StartAsync(0, 0, default));
        Check(lookups == 0 && handler.Actions.Count == 0);
        var session = new RendererSession(client, device, new(Media));
        publicHost = false;
        await RejectAsync(() => session.StartAsync(0, 0, default));
        Check(lookups == 1 && handler.Actions.Count == 0);
        publicHost = true;
        session = new(client, device, new(Media));
        await session.StartAsync(81234, 3661000, default);
        Check(session.Active && session.Playing && session.Position == 81000 && handler.LastSeek == "00:01:21");
        Check(handler.Actions.SequenceEqual(["SetAVTransportURI", "Play", "GetPositionInfo", "Seek"]));
        await session.RefreshAsync(default);
        Check(session.Duration == 3661000 && session.Position == 35750 && session.PositionKnown);
        await session.PlayAsync(false, default);
        Check(!session.Playing && handler.Actions.TakeLast(2).SequenceEqual(["GetPositionInfo", "Pause"]));
        await session.PlayAsync(true, default);
        Check(session.Playing && handler.Actions.TakeLast(2).SequenceEqual(["GetPositionInfo", "Play"]));
        await session.SeekAsync(long.MaxValue, default);
        Check(handler.LastSeek == "01:01:00");
        handler.Elapsed = "00:00:00";
        handler.State = "STOPPED";
        await session.RefreshAsync(default);
        Check(session.State == RendererState.Stopped && session.Position == 3660000);
        handler.MissingIdentity = true;
        await session.StopAsync(default);
        Check(session.Active && session.Unavailable && handler.Actions.Last() == "GetPositionInfo");
        handler.MissingIdentity = false;
        await session.RefreshAsync(default);
        Check(!session.Unavailable);
        handler.Broken = true;
        await session.RefreshAsync(default);
        await session.RefreshAsync(default);
        Check(session.Unavailable && session.Issue?.Contains("private") == false);
        handler.Broken = false;
        await session.StopAsync(default);
        Check(!session.Active && handler.Actions.TakeLast(2).SequenceEqual(["GetPositionInfo", "Stop"]));

        session = new(client, device, new(Media));
        await session.StartAsync(0, 0, default);
        handler.Locked = new(TaskCreationOptions.RunContinuationsAsynchronously);
        var polling = session.RefreshAsync(default);
        var pause = session.PlayAsync(false, default);
        handler.Identity = Media + "2";
        handler.Locked.SetResult();
        await Task.WhenAll(polling, pause);
        Check(session.Replaced && !session.Active && handler.Actions.Last() == "GetPositionInfo");
        handler.WrongAction = true;
        await RejectAsync(() => new RendererSession(client, device, new(Media)).StartAsync(0, 0, default));
        int total = handler.Actions.Count;
        using var canceled = new CancellationTokenSource();
        canceled.Cancel();
        try { await new RendererSession(client, device, new(Media)).StartAsync(0, 0, canceled.Token); }
        catch (OperationCanceledException) { }
        Check(handler.Actions.Count == total);
        Console.WriteLine("DLNA address, XML, SOAP handoff, remote identity and controls passed.");
    }

    private static void AddressesAndXml()
    {
        Check(RendererAddress.Parse(Address[7..]).Description.AbsoluteUri == Address);
        foreach (var value in new[] { "10.1.1.1:8090/desc.xml", "172.16.0.1", "https://172.31.1.2/service", "http://[fd00::44]:8000/root.xml" })
            _ = RendererAddress.Parse(value);
        foreach (var value in new[] { "127.0.0.1", "172.32.0.1", "0.0.0.0", "192.168.2", "010.0.0.1", "1.1.1.1",
            "localhost", "example.local", "[::1]", "[fe80::1]", "[::ffff:192.168.0.10]", "http://user:secret@10.0.0.1",
            "http://192.168.2.1:0", "file://10.0.0.2/", Address + "?key=1", Address + "#x", Address + "%5c",
            Address + "%0a", Address + "\\x", Address + new string('x', 2048) })
            Reject(() => RendererAddress.Parse(value));
        var address = RendererAddress.Parse(Address);
        foreach (string value in new[] { "http://10.0.0.1/control", "//192.168.1.20/control", "https://192.168.1.20:1400/control",
            "http://192.168.1.20:1500/control", "control?id=1", "/%0D%0A", "file:///tmp/data" })
            Reject(() => RendererDevice.Read(address, Encoding.UTF8.GetBytes(Description.Replace(">play<", $">{value}<"))));
        foreach (var xml in new[] { Description.Replace("1400/upnp", "1700/upnp"), Description.Replace("AVTransport:2", "AVTransport:5"),
            Description.Replace("MediaRenderer", "Server"), "<!DOCTYPE root [<!ENTITY local 'demo'>]><root>&local;</root>",
            "<root>" + string.Concat(Enumerable.Repeat("<a/>", 4097)) + "</root>",
            string.Concat(Enumerable.Repeat("<a>", 33)) + string.Concat(Enumerable.Repeat("</a>", 33)) })
            Reject(() => RendererDevice.Read(address, Encoding.UTF8.GetBytes(xml)));
        var library = new Library();
        var direct = new PlaySource(Media, "direct");
        var rule = new RuleBinding("rule", "video.example.org", "id", "group", 1, "", false);
        Check(RendererClient.DirectMedia(library, direct, Media)?.AbsoluteUri == Media);
        Check(RendererClient.DirectMedia(library, direct, Media + "changed") == null);
        Check(RendererClient.DirectMedia(library, direct with { Rule = rule }, Media) == null);
        Check(RendererClient.DirectMedia(library, direct with { Rule = rule with { WebPage = true } }, Media) == null);
        Check(RendererClient.DirectMedia(library, new(@"D:\local.mp4", "本机"), Media) == null);
    }
}
