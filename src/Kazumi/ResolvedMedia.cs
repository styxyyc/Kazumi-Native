using System.Net;
using System.Text;
using System.Text.RegularExpressions;
using LibVLCSharp.Shared;

namespace Kazumi;

// The public episode page, not the transient media response, is the library identity.
// For a POST-only playlist the URL is a base URI and must never be replayed as a GET.
internal sealed record ResolvedMedia(string Url, byte[]? Playlist = null, bool MultipleFiles = false)
{
    private IReadOnlyList<string> Hosts { get; init; } = [];
    internal Media Open(LibVLC engine)
    {
        if (Playlist == null) return new Media(engine, new Uri(Url, UriKind.Absolute));
        var input = new StreamMediaInput(new MemoryStream(Playlist, writable: false));
        try { return new PlaylistMedia(engine, input); }
        catch { input.Dispose(); throw; }
    }

    // MediaInput must stay alive until LibVLC releases the media, including a
    // background handover where the old video surface is retired asynchronously.
    private sealed class PlaylistMedia(LibVLC engine, StreamMediaInput input) : Media(engine, input, ":demux=adaptive")
    {
        protected override void Dispose(bool disposing)
        {
            base.Dispose(disposing);
            if (disposing) input.Dispose();
        }
    }

    internal async Task<bool> PublicAsync(CancellationToken ct)
    {
        if (!RuleClient.PlaybackHttps(Url, out var target)) return false;
        async Task<bool> Public(string host)
        {
            var addresses = await Dns.GetHostAddressesAsync(host, ct);
            return addresses.Length > 0 && addresses.All(RuleClient.PublicAddress);
        }
        var checks = await Task.WhenAll(Hosts.Append(target.IdnHost).Distinct(StringComparer.OrdinalIgnoreCase).Select(Public));
        return checks.All(valid => valid);
    }

    internal static ResolvedMedia FromPlaylist(Uri origin, byte[] data)
    {
        const int limit = 2 * 1024 * 1024;
        static InvalidDataException Invalid() => new("本次网页请求没有返回支持的公开点播清单。");
        if (data.Length > limit || !RuleClient.PlaybackHttps(origin.AbsoluteUri, out _)) throw Invalid();
        var lines = new UTF8Encoding(false, true).GetString(data).TrimStart('\uFEFF', ' ', '\r', '\n', '\t')
            .Split('\n', StringSplitOptions.TrimEntries | StringSplitOptions.RemoveEmptyEntries);
        if (lines.Length is < 3 or > 24576 || lines[0] != "#EXTM3U") throw Invalid();
        var hosts = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
        var text = new StringBuilder("#EXTM3U\n");
        bool next = false, master = false, media = false;
        foreach (string line in lines.Skip(1))
        {
            if (line.Length > 16384 || line.Any(char.IsControl) || text.Length > limit) throw Invalid();
            if (!line.StartsWith('#'))
            {
                if (!next) throw Invalid();
                text.Append(Link(line)).Append('\n');
                next = false;
                continue;
            }

            string tag = line.Split(':', 2)[0];
            switch (tag)
            {
                case "#EXT-X-STREAM-INF":
                case "#EXTINF":
                    if (next) throw Invalid();
                    master |= tag == "#EXT-X-STREAM-INF";
                    media |= tag == "#EXTINF";
                    next = true;
                    break;
                case "#EXT-X-MEDIA":
                case "#EXT-X-MAP":
                case "#EXT-X-I-FRAME-STREAM-INF":
                    if (line.Contains("URI=", StringComparison.OrdinalIgnoreCase))
                    {
                        var matches = Regex.Matches(line, "(?:[:,])URI=\"([^\"]+)\"", RegexOptions.NonBacktracking);
                        if (matches.Count != 1 || line.IndexOf("URI=", StringComparison.OrdinalIgnoreCase) !=
                            line.LastIndexOf("URI=", StringComparison.OrdinalIgnoreCase)) throw Invalid();
                        var value = matches[0].Groups[1];
                        text.Append(line, 0, value.Index).Append(Link(value.Value))
                            .Append(line.AsSpan(value.Index + value.Length)).Append('\n');
                        continue;
                    }
                    break;
                case "#EXT-X-VERSION":
                case "#EXT-X-TARGETDURATION":
                case "#EXT-X-MEDIA-SEQUENCE":
                case "#EXT-X-DISCONTINUITY":
                case "#EXT-X-DISCONTINUITY-SEQUENCE":
                case "#EXT-X-PLAYLIST-TYPE":
                case "#EXT-X-INDEPENDENT-SEGMENTS":
                case "#EXT-X-PROGRAM-DATE-TIME":
                case "#EXT-X-BYTERANGE":
                case "#EXT-X-ENDLIST":
                    break;
                default:
                    // Never pass player-specific directives, key requests or unrecognised
                    // URI-bearing tags to the native player.
                    if (tag.StartsWith("#EXT", StringComparison.OrdinalIgnoreCase)) throw Invalid();
                    continue;
            }
            text.Append(line).Append('\n');
        }
        if (next || master == media || media && lines[^1] != "#EXT-X-ENDLIST" || text.Length > limit) throw Invalid();
        var bytes = Encoding.UTF8.GetBytes(text.ToString());
        if (bytes.Length > limit) throw Invalid();
        return new(origin.AbsoluteUri, bytes) { Hosts = hosts.ToArray() };

        string Link(string value)
        {
            if (value.Contains('\\') || value.Contains('"') || !Uri.TryCreate(origin, value, out var url) ||
                !RuleClient.PlaybackHttps(url.AbsoluteUri, out _)) throw Invalid();
            hosts.Add(url.IdnHost);
            if (hosts.Count > 12) throw Invalid();
            return url.AbsoluteUri;
        }
    }
}
