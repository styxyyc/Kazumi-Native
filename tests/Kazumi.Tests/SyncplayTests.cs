using System.Net.Security;
using System.Security.Authentication;
using System.Security.Cryptography;
using System.Security.Cryptography.X509Certificates;
using System.Text;
using System.Text.Json;
using System.Threading.Channels;
using Kazumi.Core;

internal static class SyncplayTests
{
    private static readonly SyncplayRoom Room = new("LOCALHOST", 8996, "点映", " 安 ");
    private static readonly SyncplayState Paused = new(46000, true, 1380000);
    private const string Hello = """{"Hello":{"username":"安","room":{"name":"点映"}}}""";

    private static void Check(bool result, [System.Runtime.CompilerServices.CallerLineNumber] int line = 0)
    {
        if (!result) throw new Exception($"Syncplay assertion failed on line {line}.");
    }

    private static void Reject(Action action)
    {
        try { action(); }
        catch (Exception ex) when (ex is InvalidDataException or JsonException) { return; }
        throw new Exception("Unexpectedly accepted invalid Syncplay data.");
    }

    private static JsonElement Read(byte[] data) => JsonSerializer.Deserialize<JsonElement>(data);
    private static JsonElement Json(string data) => Read(Encoding.UTF8.GetBytes(data));
    private static JsonElement State(byte[] data) => Read(data).GetProperty("State");
    private static SyncplayPeer Joined()
    {
        var peer = new SyncplayPeer(Room);
        Check(peer.Handle(Json(Hello), Paused, 1000).Joined);
        return peer;
    }

    public static async Task Run()
    {
        ValidateRoom();
        Framing();
        Members();
        Playback();
        Gestures();
        await Upgrade();
        await RejectUntrustedServer();
        Console.WriteLine("Syncplay: in-memory STARTTLS, untrusted certificate, room privacy, members, seek, ack and double-click passed.");
    }

    private static void ValidateRoom()
    {
        Check(Room.Endpoint == "localhost:8996" && Room.Nickname == "安");
        Check(Room.Invitation.Contains("点映") && !Room.Invitation.Contains("安"));
        Check(new SyncplayRoom("::1", 8996, "x", "x").Endpoint == "[::1]:8996");
        Check(SyncplayRoom.RandomName().StartsWith("Kazumi-") && SyncplayRoom.RandomNickname().StartsWith("观众"));
        foreach (var host in new[] { "a@localhost", "localhost:8996", "https://localhost", "bad\nhost", "" })
            Reject(() => new SyncplayRoom(host, 8996, "r", "a"));
        Reject(() => new SyncplayRoom("localhost", 0, "x", "u"));
        Reject(() => new SyncplayRoom("localhost", 65536, "x", "u"));
        Reject(() => new SyncplayRoom("localhost", 8996, " ", "u"));
        Reject(() => new SyncplayRoom("localhost", 8996, new string('中', 81), "u"));
        Reject(() => new SyncplayRoom("localhost", 8996, "x", new string('a', 25)));
        Reject(() => new SyncplayRoom("localhost", 8996, "x", "a\nb"));
        Reject(() => new SyncplayRoom("localhost", 8996, "https://example.invalid/", "a"));
    }

    private static void Framing()
    {
        var frame = SyncplayWire.Encode(Json(Hello));
        Check(frame[^2] == 13 && frame[^1] == 10);
        var wire = new SyncplayWire();
        int split = frame.Length / 2;
        Check(wire.Feed(frame[..split]).Count == 0);
        var records = wire.Feed([.. frame[split..], .. frame]);
        Check(records.Count == 2 && records[0].GetProperty("Hello").GetProperty("username").GetString() == "安");
        Reject(() => new SyncplayWire().Feed("[1]\n"u8));
        Reject(() => new SyncplayWire().Feed("{}\n"u8));
        Reject(() => new SyncplayWire().Feed(new byte[65538]));
        Reject(() => new SyncplayWire().Feed(Enumerable.Range(0, 129).SelectMany(_ => frame).ToArray()));
        Reject(() => SyncplayWire.Encode(new { data = new string('x', 65537) }));
        Reject(() => SyncplayWire.Encode(new { }));
        var busy = new SyncplayConnection(Room);
        for (int i = 0; i < 64; i++) busy.Send(frame);
        Reject(() => busy.Send(frame));
    }

    private static void Members()
    {
        var peer = new SyncplayPeer(Room);
        var hello = Read(SyncplayPeer.Hello(Room)).GetProperty("Hello");
        Check(hello.GetProperty("username").GetString() == "安" && !hello.GetProperty("features").GetProperty("sharedPlaylists").GetBoolean());
        Check(peer.Changed(Paused, true, 1000) == null);
        var early = peer.Handle(Json("""{"Set":{"playlist":{"files":["https://example.invalid/private"]}},"State":{"playstate":{"position":51,"paused":false}}}"""), Paused, 1000);
        Check(!early.Joined && early.Replies.Count == 0 && early.Play == null && early.SeekTo == null);
        Reject(() => peer.Handle(Json("""{"Hello":{"username":"安","room":{"name":"错"}}}"""), Paused, 2000));
        var joined = peer.Handle(Json(Hello), Paused, 3000);
        Check(joined.Joined && joined.Replies.Count == 2);
        var file = Read(joined.Replies[0]).GetProperty("Set").GetProperty("file");
        Check(file.EnumerateObject().Count() == 3 && file.GetProperty("name").GetString() == "video" &&
            file.GetProperty("size").GetInt32() == 0 && file.GetProperty("duration").GetDouble() == 1380);
        Check(Read(joined.Replies[1]).GetProperty("List").ValueKind == JsonValueKind.Null);
        Reject(() => peer.Handle(Json(Hello), Paused, 4000));
        Reject(() => peer.Handle(Json("""{"Set":{"room":{"name":"改房间"}}}"""), Paused, 4000));
        Reject(() => peer.Handle(Json("""{"Error":{"message":"untrusted"}}"""), Paused, 4000));
        peer.Handle(Json("""{"List":{"点映":{"乙":{}},"别处":{"丙":{}}}}"""), Paused, 5000);
        Check(peer.Members.Order().SequenceEqual(new[] { "乙", "安" }.Order()));
        peer.Handle(Json("""{"Set":{"user":{"乙":{"event":{"left":true}},"丙":{"room":{"name":"点映"}}}}}"""), Paused, 6000);
        Check(peer.Members.Count == 2 && peer.Members.Contains("丙") && !peer.Members.Contains("乙"));
        var ignored = peer.Handle(Json("""{"Set":{"playlist":{"files":["private.mp4"]},"user":{"丙":{"room":{"name":"别处"}}}}}"""), Paused, 7000);
        Check(peer.Members.Single() == "安" && ignored.Replies.Count == 0);
    }

    private static void Playback()
    {
        var peer = Joined();
        var initial = peer.Handle(Json("""{"State":{"playstate":{"paused":true,"position":0}}}"""), Paused, 2000);
        Check(initial.SeekTo == null);
        var kept = State(initial.Replies.Single()).GetProperty("playstate");
        Check(kept.GetProperty("position").GetDouble() == 46 && kept.GetProperty("doSeek").GetBoolean());
        var playing = Paused with { Position = 48000, Paused = false };
        var sent = peer.Changed(playing, false, 3000)!;
        Check(State(sent).GetProperty("ignoringOnTheFly").GetProperty("client").GetInt32() == 2);
        var stale = Json("""{"State":{"playstate":{"paused":true,"position":2},"ignoringOnTheFly":{"client":1}}}""");
        var dropped = peer.Handle(stale, playing, 3100);
        Check(dropped.SeekTo == null && dropped.Play == null && !State(dropped.Replies.Single()).TryGetProperty("playstate", out _));
        var ack = Json("""{"State":{"playstate":{"paused":true,"position":49},"ignoringOnTheFly":{"client":2}}}""");
        var confirmed = peer.Handle(ack, playing, 3200);
        Check(confirmed.SeekTo == 49000 && confirmed.Play == false);
        _ = peer.Changed(Paused, false, 4000);
        Check(peer.Handle(ack, Paused, 8000).SeekTo == 49000);

        peer = Joined();
        _ = peer.Changed(Paused, true, 7000);
        var seek = Json("""{"State":{"playstate":{"paused":false,"position":80,"doSeek":true,"setBy":"乙"},"ignoringOnTheFly":{"server":7},"ping":{"latencyCalculation":65,"clientLatencyCalculation":7}}}""");
        var follow = peer.Handle(seek, Paused, 7500);
        Check(follow.SeekTo == 80250 && follow.Play == true && follow.Actor == "乙" && peer.LatencyMs == 500);
        var reply = State(follow.Replies.Single());
        Check(reply.GetProperty("ping").GetProperty("latencyCalculation").GetInt32() == 65);
        Check(reply.GetProperty("ignoringOnTheFly").GetProperty("server").GetInt32() == 7);
        Check(!reply.GetProperty("playstate").GetProperty("doSeek").GetBoolean());
        var editing = peer.Handle(seek, Paused, 8000, editing: true);
        Check(editing.SeekTo == null && editing.Play == null && !State(editing.Replies.Single()).TryGetProperty("playstate", out _));
        var close = Json("""{"State":{"playstate":{"paused":false,"position":82}}}""");
        Check(peer.Handle(close, playing with { Position = 82200 }, 9000).SeekTo == null);
        Reject(() => peer.Handle(Json("""{"State":{"playstate":{"paused":false,"position":9000}}}"""), Paused, 10000));
        Reject(() => peer.Handle(Json("""{"State":{"playstate":{"paused":false,"position":1e500}}}"""), Paused, 10000));
        Reject(() => peer.Handle(close, Paused with { Duration = 0 }, 11000));

        var second = Joined();
        var other = second.Handle(Read(sent), Paused, 3001);
        Check(other.Play == true && other.SeekTo == playing.Position);
    }

    private static void Gestures()
    {
        var gesture = new SyncplayPauseGesture();
        gesture.Reset(false);
        gesture.Changed(true, 1000, 500);
        Check(gesture.Pending && !gesture.TryTake(1499, out _));
        gesture.Changed(false, 1499, 500);
        Check(!gesture.Pending && !gesture.TryTake(2000, out _));
        gesture.Changed(true, 2500, 500);
        Check(gesture.TryTake(3000, out var pause) && pause && !gesture.Pending);
        Check(!gesture.TryTake(3001, out _));
    }

    // Duplex memory streams keep TLS tests entirely offline, without touching machine trust or listening on a port.
    private sealed class Pipe : Stream
    {
        private readonly Channel<byte[]> incoming = Channel.CreateUnbounded<byte[]>();
        private Pipe peer = null!;
        private ReadOnlyMemory<byte> pending;
        public static (Pipe, Pipe) Pair()
        {
            var a = new Pipe();
            var b = new Pipe { peer = a };
            a.peer = b;
            return (a, b);
        }
        public override bool CanSeek => false;
        public override bool CanRead => true;
        public override bool CanWrite => true;
        public override long Length => throw new NotSupportedException();
        public override long Position { get => throw new NotSupportedException(); set => throw new NotSupportedException(); }
        public override void Flush() { }
        public override long Seek(long offset, SeekOrigin origin) => throw new NotSupportedException();
        public override void SetLength(long value) => throw new NotSupportedException();
        public override void Write(byte[] buffer, int offset, int count) => WriteAsync(buffer.AsMemory(offset, count)).AsTask().GetAwaiter().GetResult();
        public override int Read(byte[] buffer, int offset, int count) => ReadAsync(buffer.AsMemory(offset, count)).AsTask().GetAwaiter().GetResult();
        public override ValueTask WriteAsync(ReadOnlyMemory<byte> buffer, CancellationToken ct = default) =>
            peer.incoming.Writer.WriteAsync(buffer.ToArray(), ct);
        public override async ValueTask<int> ReadAsync(Memory<byte> buffer, CancellationToken ct = default)
        {
            while (pending.Length == 0)
            {
                if (!await incoming.Reader.WaitToReadAsync(ct)) return 0;
                if (incoming.Reader.TryRead(out var data)) pending = data;
            }
            int count = Math.Min(buffer.Length, pending.Length);
            pending[..count].CopyTo(buffer);
            pending = pending[count..];
            return count;
        }
        protected override void Dispose(bool disposing)
        {
            peer.incoming.Writer.TryComplete();
            base.Dispose(disposing);
        }
    }

    private const string UpgradeRequest = "{\"TLS\":{\"startTLS\":\"send\"}}\r\n";

    private static async Task Upgrade()
    {
        using var timeout = new CancellationTokenSource(TimeSpan.FromSeconds(5));
        foreach (var reply in new[] { """{"TLS":{"startTLS":"true"}}""", """{"TLS":{"startTLS":true}}""" })
        {
            var (client, server) = Pipe.Pair();
            await server.WriteAsync(Encoding.UTF8.GetBytes(reply + "\r\nX"));
            await SyncplayWire.NegotiateAsync(client, timeout.Token);
            byte[] request = new byte[UpgradeRequest.Length];
            await server.ReadExactlyAsync(request, timeout.Token);
            Check(Encoding.UTF8.GetString(request) == UpgradeRequest);
            Check(await client.ReadAsync(request, timeout.Token) == 1 && request[0] == (byte)'X');
        }
        foreach (var reply in new[] { """{"TLS":{"startTLS":"false"}}""", """{"TLS":{"startTLS":true},"Set":{}}""",
            """{"TLS":{"startTLS":true}}{}""", """{"TLS":{"startTLS":true,"startTLS":true}}""", new string('A', 1024) })
        {
            var (client, server) = Pipe.Pair();
            await server.WriteAsync(Encoding.UTF8.GetBytes(reply + "\n"));
            try { await SyncplayWire.NegotiateAsync(client, timeout.Token); Check(false); }
            catch (Exception e) when (e is JsonException or InvalidDataException) { }
        }
        using var cancel = new CancellationTokenSource();
        var pending = SyncplayWire.NegotiateAsync(Pipe.Pair().Item1, cancel.Token);
        cancel.Cancel();
        try { await pending; Check(false); } catch (OperationCanceledException) { }
    }

    private static async Task RejectUntrustedServer()
    {
        using var timeout = new CancellationTokenSource(TimeSpan.FromSeconds(10));
        using var key = RSA.Create(2048);
        var request = new CertificateRequest("CN=syncplay.invalid", key, HashAlgorithmName.SHA256, RSASignaturePadding.Pkcs1);
        var names = new SubjectAlternativeNameBuilder();
        names.AddDnsName("syncplay.invalid");
        request.CertificateExtensions.Add(names.Build());
        var now = DateTimeOffset.UtcNow;
        using var generated = request.CreateSelfSigned(now.AddDays(-1), now.AddDays(1));
        // Schannel needs a temporary user-key handle to serve the synthetic certificate.
        // Do not persist the key or install the certificate in any trust store.
        using var cert = OperatingSystem.IsWindows()
            ? X509CertificateLoader.LoadPkcs12(generated.Export(X509ContentType.Pfx), null, X509KeyStorageFlags.UserKeySet)
            : generated;
        var (client, server) = Pipe.Pair();
        var attempting = SyncplayConnection.AuthenticateAsync(client, "syncplay.invalid", timeout.Token);
        byte[] first = new byte[UpgradeRequest.Length];
        await server.ReadExactlyAsync(first, timeout.Token);
        Check(Encoding.UTF8.GetString(first) == UpgradeRequest);
        await server.WriteAsync("{\"TLS\":{\"startTLS\":true}}\r\n"u8.ToArray(), timeout.Token);
        using var tls = new SslStream(server);
        var serving = tls.AuthenticateAsServerAsync(new SslServerAuthenticationOptions
        {
            ServerCertificate = cert, EnabledSslProtocols = SslProtocols.Tls12
        }, timeout.Token);
        var firstToFinish = await Task.WhenAny(serving, attempting);
        if (firstToFinish == serving && serving.IsFaulted) await serving;
        try { using var unexpected = await attempting; Check(false); }
        catch (AuthenticationException) { }
        try { await serving; }
        catch (Exception e) when (e is IOException or AuthenticationException or ChannelClosedException) { }
    }
}
