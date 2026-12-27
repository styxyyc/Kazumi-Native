using System.Text.Json;

namespace Kazumi.Core;

public sealed partial class Library
{
    public bool SystemMediaControls { get; set; } = true;
    public bool ShowSystemMediaInfo { get; set; }
}

public static class ExternalPlayback
{
    public static (string Title, string Episode, bool Cover) SystemLabel(Entry entry, int number, bool show)
    {
        if (!show || entry.Private) return ("Kazumi", "", false);
        var name = entry.Show.Title.Trim();
        return (name.Length > 0 ? name : "Kazumi", entry.Show.Id > 0 ? $"第 {number} 集" : "", true);
    }

    // No file URLs, device names, UNC paths, alternate streams or control characters.
    public static bool DrivePath(string? value) => value is { Length: >= 4 and < 32768 } &&
        char.IsAsciiLetter(value[0]) && value[1] == ':' && value[2] == '\\' &&
        !value.AsSpan(2).ContainsAny(':', '"', '/') && !value.Any(char.IsControl) &&
        !value.Split('\\').Skip(1).Any(segment => segment is "" or "." or ".." || segment.EndsWith(' ') || segment.EndsWith('.'));

    public static bool CanPassSubtitle(string? file) => DrivePath(file) &&
        Path.GetExtension(file)!.ToLowerInvariant() is ".srt" or ".ass" or ".ssa" or ".vtt";

    public static bool CanPassVideo(PlaySource source, string address)
    {
        if (source.Rule != null || source.Address != address || string.IsNullOrWhiteSpace(address)) return false;
        if (!source.Online) return DrivePath(address) && MediaImport.IsVideo(address);
        // Only a user's direct public file. Resolved rule URLs, credentials, signed queries,
        // redirects to a different URL, playlists and likely opaque path tokens stay in Kazumi.
        if (!RuleClient.PublicHttps(address, out var uri) || uri.Query.Length != 0 || address.Contains('?') ||
            uri.IdnHost.EndsWith(".invalid", StringComparison.OrdinalIgnoreCase) || uri.AbsoluteUri != address ||
            !MediaImport.IsVideo(uri.AbsolutePath)) return false;
        return uri.AbsolutePath.Split('/').All(segment => segment.Length <= 64 &&
            !segment.Any(c => !char.IsAsciiLetterOrDigit(c) && c is not ('-' or '_' or '.')) &&
            !segment.Contains("token", StringComparison.OrdinalIgnoreCase) &&
            !segment.Contains("signature", StringComparison.OrdinalIgnoreCase));
    }

    public const long MaxTime = 1000L * 60 * 60 * 24 * 30;

    public static long Bound(long value, long duration) =>
        Math.Clamp(value, 0, duration is > 0 and <= MaxTime ? duration : MaxTime);
}

public enum ExternalEvent { Ignore, Loaded, Started, Progress, SubtitleUnavailable, Ended, Error }

/// <summary>One mpv handoff owns one file. Ignore startup samples until the pause/seek barrier is acknowledged.</summary>
public sealed class ExternalProgress(long start, long length)
{
    private bool opening, loaded, done;
    public bool Started { get; private set; }
    public bool Completed { get; private set; }
    public long Position { get; private set; } = ExternalPlayback.Bound(start, length);
    public long Duration { get; private set; } = length is > 0 and <= ExternalPlayback.MaxTime ? length : 0;

    public ExternalEvent Read(string line)
    {
        if (done) return ExternalEvent.Ignore;
        if (line.Length > 65536) return Fail();
        try
        {
            using var doc = JsonDocument.Parse(line, new JsonDocumentOptions { MaxDepth = 16 });
            var root = doc.RootElement;
            if (root.ValueKind != JsonValueKind.Object) return Fail();
            string? Text(string key) => root.TryGetProperty(key, out var property) &&
                property.ValueKind == JsonValueKind.String ? property.GetString() : null;
            if (root.TryGetProperty("request_id", out var request) && request.ValueKind == JsonValueKind.Number &&
                request.TryGetInt32(out int id) && id > 0)
            {
                if (Text("error") != "success")
                    return id is 6 or 7 ? ExternalEvent.SubtitleUnavailable : Fail();
                if (id != 8) return ExternalEvent.Ignore;
                if (!loaded || Started) return Fail();
                Started = true;
                return ExternalEvent.Started;
            }
            switch (Text("event"))
            {
                case "start-file":
                    if (opening || loaded) return Fail();
                    opening = true;
                    break;
                case "file-loaded":
                    if (loaded) return Fail();
                    loaded = true;
                    return ExternalEvent.Loaded;
                case "property-change":
                    if (!loaded || !root.TryGetProperty("data", out var data) ||
                        data.ValueKind != JsonValueKind.Number || !data.TryGetDouble(out double seconds) ||
                        !double.IsFinite(seconds) || seconds < 0 || seconds > ExternalPlayback.MaxTime / 1000.0) break;
                    var millis = (long)Math.Round(1000 * seconds);
                    if (Text("name") == "duration" && millis > 0)
                    {
                        if (length > 0 && Math.Abs(length - millis) > Math.Max(5000, length / 20)) return Fail();
                        Duration = millis;
                    }
                    else if (Started && Text("name") == "time-pos")
                    {
                        if (Duration > 0 && millis > Duration + 2000) break;
                        Position = ExternalPlayback.Bound(millis, Duration);
                        return ExternalEvent.Progress;
                    }
                    break;
                case "end-file":
                    if (!Started || Text("reason") is not ("quit" or "stop" or "eof")) return Fail();
                    Completed = Text("reason") == "eof";
                    if (Completed && Duration > 0) Position = Duration;
                    done = true;
                    return ExternalEvent.Ended;
                case "shutdown":
                    done = true;
                    return Started ? ExternalEvent.Ended : ExternalEvent.Error;
            }
        }
        catch (JsonException) { return Fail(); }
        return ExternalEvent.Ignore;
    }

    private ExternalEvent Fail()
    {
        done = true;
        return ExternalEvent.Error;
    }
}
