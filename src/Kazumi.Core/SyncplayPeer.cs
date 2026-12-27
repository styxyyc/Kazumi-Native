using System.Globalization;
using System.Net;
using System.Text;
using System.Text.Json;

namespace Kazumi.Core;

public sealed class SyncplayRoom
{
    public const string DefaultHost = "syncplay.pl";
    public const int DefaultPort = 8996;
    public string Host { get; }
    public int Port { get; }
    public string Name { get; }
    public string Nickname { get; }
    public string Endpoint => Host.Contains(':') ? $"[{Host}]:{Port}" : $"{Host}:{Port}";
    public string Invitation => $"一起看 · Syncplay\n服务器 {Endpoint}\n房间 {Name}\n请在本机打开同一集后加入。";
    public static string RandomName() => "Kazumi-" + Guid.NewGuid().ToString("N")[..8];
    public static string RandomNickname() => "观众" + Random.Shared.Next(1000, 10000);

    public SyncplayRoom(string host, int port, string name, string nickname)
    {
        Host = NormalizeHost(host) ?? throw new InvalidDataException("请只填写服务器主机名或 IP 地址。");
        Port = port is > 0 and <= 65535 ? port : throw new InvalidDataException("端口范围为 1 到 65535。");
        Name = Clean(name, 80) ?? throw new InvalidDataException("房间名应为 1 至 80 字。");
        Nickname = Clean(nickname, 24) ?? throw new InvalidDataException("昵称应为 1 至 24 字。");
        if (Name.IndexOfAny(['/', '\\']) >= 0 || Nickname.IndexOfAny(['/', '\\']) >= 0)
            throw new InvalidDataException("房间名和昵称不能包含网址或路径。");
    }

    private static string? NormalizeHost(string host)
    {
        host = host.Trim();
        if (host.Length is 0 or > 253 || host.Any(char.IsControl) || host.Contains('%')) return null;
        if (IPAddress.TryParse(host, out var ip)) return ip.ToString();
        if (Uri.CheckHostName(host) != UriHostNameType.Dns) return null;
        try
        {
            var ascii = new IdnMapping { UseStd3AsciiRules = true }.GetAscii(host).ToLowerInvariant();
            return ascii.Split('.').All(label => label.Length is > 0 and <= 63) ? ascii : null;
        }
        catch (ArgumentException) { return null; }
    }

    internal static string? Clean(string? value, int limit)
    {
        if (value == null || value.Any(c => char.IsControl(c) || char.GetUnicodeCategory(c) is
            UnicodeCategory.Format or UnicodeCategory.LineSeparator or UnicodeCategory.ParagraphSeparator)) return null;
        value = value.Trim();
        return value.Length > 0 && Encoding.UTF8.GetByteCount(value) <= limit * 4 &&
            new StringInfo(value).LengthInTextElements <= limit ? value : null;
    }
}

// Milliseconds throughout the desktop player, seconds only on the wire.
public readonly record struct SyncplayState(long Position, bool Paused, long Duration)
{
    public bool HasTimeline => Duration is >= 100 and <= 604_800_000;
    internal double Seconds => Math.Clamp(Position, 0, Duration) / 1000d;
}

public sealed class SyncplayUpdate
{
    public List<byte[]> Replies { get; } = [];
    public bool Joined { get; internal set; }
    public bool StateReceived { get; internal set; }
    public long? SeekTo { get; internal set; }
    public bool? Play { get; internal set; }
    public string? Actor { get; internal set; }
}

/// <summary>A single room. It has no access to a show, source, path or playlist.</summary>
public sealed class SyncplayPeer(SyncplayRoom room)
{
    public SyncplayRoom Room => room;
    public string? Username { get; private set; }
    private readonly HashSet<string> members = [];
    public IReadOnlyCollection<string> Members => members;
    private double? latency, serverToken;
    public int? LatencyMs => latency is double seconds ? (int)Math.Round(seconds * 1000) : null;
    private int sequence, pending;
    private long issued;
    private bool started;

    internal static byte[] Hello(SyncplayRoom room) => SyncplayWire.Encode(new
    {
        Hello = new
        {
            username = room.Nickname, room = new { name = room.Name }, version = "1.7.0",
            features = new { sharedPlaylists = false, readiness = false, chat = false, managedRooms = false, featureList = true }
        }
    });

    public byte[]? Changed(SyncplayState local, bool seek, long now)
    {
        if (Username == null || !local.HasTimeline) return null;
        BeginChange(now);
        return SendState(local, seek, now, null);
    }

    private void BeginChange(long now)
    {
        sequence = sequence >= 1_000_000 ? 1 : sequence + 1;
        pending = sequence;
        issued = now;
        started = true;
    }

    public SyncplayUpdate Handle(JsonElement message, SyncplayState local, long now, bool editing = false)
    {
        if (!local.HasTimeline) throw new InvalidDataException("当前影片没有可同步的时间轴。");
        if (Has(message, "Error")) throw new InvalidDataException("服务器拒绝了请求，请确认房间与免密码访问权限。");
        var update = new SyncplayUpdate();
        if (Has(message, "Hello"))
        {
            var hello = Get(message, "Hello");
            var nick = SyncplayRoom.Clean(Text(hello, "username"), 48);
            if (Username != null || nick == null || Text(Get(hello, "room"), "name") != room.Name)
                throw new InvalidDataException("服务器确认的房间与所选房间不一致。");
            Username = nick;
            members.Add(nick);
            update.Joined = true;
            // Syncplay requires an active file descriptor. Never disclose real names or byte counts.
            update.Replies.Add(SyncplayWire.Encode(new { Set = new
                { file = new { name = "video", duration = local.Duration / 1000d, size = 0 } } }));
            update.Replies.Add(SyncplayWire.Encode(new { List = (object?)null }));
        }
        if (Username == null) return update;
        UpdateMembers(message, Username);
        if (!Has(message, "State")) return update;
        var state = Get(message, "State");
        if (state.ValueKind != JsonValueKind.Object || !state.EnumerateObject().Any())
            throw new InvalidDataException("服务器发来了无效的同步状态。");
        update.StateReceived = true;

        var ping = Get(state, "ping");
        if (Number(ping, "clientLatencyCalculation") is double stamp)
        {
            double rtt = now / 1000d - stamp;
            if (rtt is >= 0 and <= 6) latency = latency is double prev ? prev * .8 + rtt * .2 : rtt;
        }
        serverToken = Number(ping, "latencyCalculation");
        var ack = Get(state, "ignoringOnTheFly");
        int? server = Ack(ack, "server");
        if (server != null || Ack(ack, "client") == pending || now - issued > 3000) pending = 0;

        var playback = Get(state, "playstate");
        var reply = local;
        if (!editing && pending == 0 && playback.ValueKind == JsonValueKind.Object && playback.EnumerateObject().Any())
        {
            if (Number(playback, "position") is not double time ||
                Get(playback, "paused").ValueKind is not (JsonValueKind.True or JsonValueKind.False))
                throw new InvalidDataException("房间播放状态无效。");
            if (time < -1 || time >= local.Duration / 1000d + 3)
                throw new InvalidDataException("房间进度超出当前影片，请确认双方打开了同一集。");
            bool paused = Get(playback, "paused").GetBoolean();
            string? sender = SyncplayRoom.Clean(Text(playback, "setBy"), 48);
            if (!started && time <= .01 && paused && members.Count == 1 && (sender == null || sender == Username) &&
                (local.Position > 500 || !local.Paused))
            {
                BeginChange(now);
                update.Replies.Add(SendState(local, true, now, server));
                return update;
            }
            started = true;
            double forward = paused ? 0 : Math.Min((latency ?? 0) / 2, .8);
            long target = Math.Clamp((long)Math.Round((time + forward) * 1000), 0, local.Duration);
            int threshold = Get(playback, "doSeek").ValueKind == JsonValueKind.True ? 200 : paused ? 450 : 1250;
            if (Math.Abs(target - Math.Clamp(local.Position, 0, local.Duration)) > threshold) update.SeekTo = target;
            if (paused != local.Paused) update.Play = !paused;
            if (update.Play != null || update.SeekTo != null) update.Actor = sender;
            reply = local with { Paused = paused, Position = update.SeekTo ?? local.Position };
        }
        update.Replies.Add(SendState(editing || pending > 0 ? null : reply, false, now, server));
        return update;
    }

    private void UpdateMembers(JsonElement message, string self)
    {
        var list = Get(Get(message, "List"), room.Name);
        if (list.ValueKind == JsonValueKind.Object)
        {
            members.Clear();
            members.Add(self);
            foreach (var person in list.EnumerateObject().Take(128))
                if (members.Count < 128 && SyncplayRoom.Clean(person.Name, 48) is { } name) members.Add(name);
        }
        var set = Get(message, "Set");
        if (Text(Get(set, "room"), "name") is { Length: > 0 } newRoom && newRoom != room.Name)
            throw new InvalidDataException("服务器更改了房间，已停止同步。");
        var users = Get(set, "user");
        if (users.ValueKind != JsonValueKind.Object) return;
        foreach (var change in users.EnumerateObject().Take(128))
        {
            var name = SyncplayRoom.Clean(change.Name, 48);
            if (name == null || name == self) continue;
            var destination = Text(Get(change.Value, "room"), "name");
            if (Get(Get(change.Value, "event"), "left").ValueKind == JsonValueKind.True ||
                destination is { Length: > 0 } && destination != room.Name) members.Remove(name);
            else if (destination == room.Name && members.Count < 128) members.Add(name);
        }
    }

    private byte[] SendState(SyncplayState? local, bool seek, long now, int? server)
    {
        Dictionary<string, double> ping = new()
        {
            ["clientLatencyCalculation"] = now / 1000d, ["clientRtt"] = latency ?? 0
        };
        if (serverToken is double token) { ping["latencyCalculation"] = token; serverToken = null; }
        Dictionary<string, object> body = new() { ["ping"] = ping };
        if (local is { } value)
            body["playstate"] = new { position = value.Seconds, paused = value.Paused, doSeek = seek };
        Dictionary<string, int> ack = [];
        if (server.HasValue) ack["server"] = server.Value;
        if (pending > 0) ack["client"] = pending;
        if (ack.Count > 0) body["ignoringOnTheFly"] = ack;
        return SyncplayWire.Encode(new { State = body });
    }

    private static JsonElement Get(JsonElement obj, string key) =>
        obj.ValueKind == JsonValueKind.Object && obj.TryGetProperty(key, out var value) ? value : default;
    private static bool Has(JsonElement obj, string key) =>
        Get(obj, key).ValueKind is not (JsonValueKind.Null or JsonValueKind.Undefined);
    private static string? Text(JsonElement obj, string key) =>
        Get(obj, key) is { ValueKind: JsonValueKind.String } value ? value.GetString() : null;
    private static double? Number(JsonElement obj, string key) =>
        Get(obj, key) is { ValueKind: JsonValueKind.Number } v && v.TryGetDouble(out var n) && double.IsFinite(n) ? n : null;
    private static int? Ack(JsonElement obj, string key) =>
        Get(obj, key) is { ValueKind: JsonValueKind.Number } v && v.TryGetInt32(out int number) && number > 0 ? number : null;
}

// Fold two local toggles inside the platform double-click window into their final state.
public sealed class SyncplayPauseGesture
{
    private bool baseline;
    private long? deadline;
    public bool Pending => deadline.HasValue;

    public void Reset(bool paused)
    {
        baseline = paused;
        deadline = null;
    }

    public void Changed(bool paused, long now, uint delay)
    {
        deadline = paused == baseline ? null : now + delay;
    }

    public bool TryTake(long now, out bool paused)
    {
        paused = !baseline;
        if (deadline == null || now < deadline.Value) return false;
        Reset(paused);
        return true;
    }
}
