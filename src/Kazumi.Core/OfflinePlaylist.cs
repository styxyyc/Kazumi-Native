using System.Globalization;
using System.Text;
using System.Text.RegularExpressions;

namespace Kazumi.Core;

internal sealed record OfflinePart(Uri Remote, string Name, decimal Duration, bool Discontinuity = false);

internal sealed class OfflinePlaylist
{
    internal const int MaxParts = 8192;
    private static readonly CultureInfo Invariant = CultureInfo.InvariantCulture;
    private static readonly Regex Map = new("^#EXT-X-MAP:URI=\"([^\"\\r\\n]+)\"$", RegexOptions.CultureInvariant);
    internal List<OfflinePart> Parts { get; } = [];

    // Restrict links to the exact origin approved at enqueue. Never pass a remote playlist to the local player.
    private static Uri Link(Uri page, string path)
    {
        if (path.Length == 0 || path.Contains('\\') || path.Any(char.IsControl) ||
            !Uri.TryCreate(page, path, out var target) || !RuleClient.PublicHttps(target.AbsoluteUri, out _) ||
            target.IdnHost != page.IdnHost)
            throw new InvalidDataException("仅支持同站点的公网 HTTPS 分段。");
        return target;
    }

    private static string[] Lines(string content)
    {
        var lines = content.TrimStart('\uFEFF').Split('\n', StringSplitOptions.TrimEntries | StringSplitOptions.RemoveEmptyEntries);
        if (lines.Length == 0 || lines[0] != "#EXTM3U" || lines.Any(l => l.Length > 16384))
            throw new InvalidDataException("不是有效的 HLS 清单。");
        if (lines.Any(l => l.StartsWith("#EXT-X-KEY", StringComparison.OrdinalIgnoreCase) ||
            l.StartsWith("#EXT-X-SESSION-KEY", StringComparison.OrdinalIgnoreCase)))
            throw new InvalidDataException("不支持加密或受保护的视频。");
        return lines;
    }

    // Only muxed renditions are eligible. Pick at most one, respecting the configured quality ceiling.
    internal static Uri? Variant(Uri page, string body, int height)
    {
        var lines = Lines(body);
        const string tag = "#EXT-X-STREAM-INF:";
        if (!lines.Any(l => l.StartsWith(tag, StringComparison.Ordinal))) return null;
        var choices = new List<(int Height, Uri Url)>();
        for (int i = 1; i < lines.Length; i++)
        {
            string line = lines[i];
            if (line.StartsWith("#EXT-X-VERSION:", StringComparison.Ordinal) || line == "#EXT-X-INDEPENDENT-SEGMENTS") continue;
            if (!line.StartsWith(tag, StringComparison.Ordinal) || ++i >= lines.Length || lines[i].StartsWith('#') ||
                Regex.IsMatch(line, @"[:,]\s*(?:AUDIO|VIDEO|SUBTITLES)\s*=", RegexOptions.IgnoreCase | RegexOptions.CultureInvariant))
                throw new InvalidDataException("仅支持音视频合一的单层点播清单。");
            var match = Regex.Match(line, @"[:,]\s*RESOLUTION=\d+x(\d+)(?:,|$)");
            if (!match.Success || !int.TryParse(match.Groups[1].Value, out int h) || h <= 0) continue;
            var url = Link(page, lines[i]);
            if (Path.GetExtension(url.AbsolutePath).Equals(".m3u8", StringComparison.OrdinalIgnoreCase))
                choices.Add((h, url));
        }
        return choices.Where(c => height <= 0 || c.Height <= height).OrderByDescending(c => c.Height)
            .Select(c => c.Url).FirstOrDefault() ?? throw new InvalidDataException("没有符合画质要求的点播版本。");
    }

    internal static OfflinePlaylist Parse(Uri page, string body)
    {
        var result = new OfflinePlaylist();
        bool initialized = false, discontinuity = false, end = false;
        decimal seconds = 0;
        int count = 0;
        foreach (string line in Lines(body).Skip(1))
        {
            if (end) throw new InvalidDataException("点播清单结束标记后还有内容。");
            if (line == "#EXT-X-ENDLIST") { end = true; continue; }
            if (line is "#EXT-X-PLAYLIST-TYPE:VOD" or "#EXT-X-INDEPENDENT-SEGMENTS" ||
                line.StartsWith("#EXT-X-VERSION:", StringComparison.Ordinal) ||
                line.StartsWith("#EXT-X-TARGETDURATION:", StringComparison.Ordinal) ||
                line.StartsWith("#EXT-X-MEDIA-SEQUENCE:", StringComparison.Ordinal)) continue;
            if (line == "#EXT-X-DISCONTINUITY") { discontinuity = true; continue; }
            if (line.StartsWith("#EXT-X-MAP:", StringComparison.Ordinal))
            {
                var match = Map.Match(line);
                if (!match.Success || initialized || count != 0 || seconds != 0)
                    throw new InvalidDataException("仅支持一个完整的 fMP4 初始化段。");
                result.Parts.Add(new(Link(page, match.Groups[1].Value), "init.mp4", 0));
                initialized = true;
                continue;
            }
            if (line.StartsWith("#EXTINF:", StringComparison.Ordinal))
            {
                if (seconds != 0 || !decimal.TryParse(line[8..].Split(',')[0], NumberStyles.AllowDecimalPoint, Invariant, out seconds)
                    || seconds is <= 0 or > 3600) throw new InvalidDataException("HLS 分段时长无效。");
                continue;
            }
            if (line.StartsWith('#'))
            {
                if (line.StartsWith("#EXT", StringComparison.OrdinalIgnoreCase))
                    throw new InvalidDataException("清单含有不支持的 HLS 指令，仅接受完整、明文点播分段。");
                continue;
            }
            var segment = Link(page, line);
            string extension = initialized ? ".m4s" : ".ts";
            string original = Path.GetExtension(segment.AbsolutePath).ToLowerInvariant();
            if (seconds <= 0 || ++count > MaxParts || original != extension && !(initialized && original == ".mp4"))
                throw new InvalidDataException("仅支持完整的 TS 或 fMP4 点播分段。");
            result.Parts.Add(new(segment, $"part{count:00000}{extension}", seconds, discontinuity));
            seconds = 0;
            discontinuity = false;
        }
        if (count == 0 || !end || seconds != 0 || discontinuity)
            throw new InvalidDataException("请使用已结束的点播清单，不支持直播。");
        return result;
    }

    internal string LocalText()
    {
        var text = new StringBuilder("#EXTM3U\n#EXT-X-VERSION:7\n#EXT-X-PLAYLIST-TYPE:VOD\n");
        int max = (int)Math.Ceiling(Parts.Max(p => p.Duration));
        text.Append("#EXT-X-TARGETDURATION:").Append(max.ToString(Invariant)).Append('\n');
        foreach (var part in Parts)
        {
            if (part.Duration == 0) { text.Append("#EXT-X-MAP:URI=\"init.mp4\"\n"); continue; }
            if (part.Discontinuity) text.Append("#EXT-X-DISCONTINUITY\n");
            text.Append("#EXTINF:").Append(part.Duration.ToString(Invariant)).Append(",\n").Append(part.Name).Append('\n');
        }
        return text.Append("#EXT-X-ENDLIST\n").ToString();
    }
}
