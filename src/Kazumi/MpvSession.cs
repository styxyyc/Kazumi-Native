using System.Net;
using System.Runtime.CompilerServices;
using System.Text;
using System.Text.Json;

namespace Kazumi;

internal sealed record MpvTarget(string Executable, PlaySource Source, string Video, string? Subtitle,
    long Start, long Length, int Volume, float Speed, int SubtitleOffset);
internal readonly record struct MpvPoint(long Position, bool Completed, bool SubtitleFailed);

internal static class MpvSession
{
    internal static async Task<MpvPoint> PlayAsync(MpvTarget target, IProgress<MpvPoint> updates, CancellationToken ct)
    {
        using var timeout = CancellationTokenSource.CreateLinkedTokenSource(ct);
        timeout.CancelAfter(TimeSpan.FromSeconds(18));
        var token = timeout.Token;
        if (!ExternalPlayback.CanPassVideo(target.Source, target.Video) ||
            target.Subtitle != null && !(ExternalPlayback.CanPassSubtitle(target.Subtitle) && MpvProcess.LocalFile(target.Subtitle)))
            throw new InvalidDataException("无法交接当前文件。");
        if (target.Source.Online)
        {
            var addresses = await Dns.GetHostAddressesAsync(new Uri(target.Video).IdnHost, token).ConfigureAwait(false);
            if (addresses.Length == 0 || !addresses.All(RuleClient.PublicAddress))
                throw new InvalidDataException("仅支持公开的 HTTPS 视频直链。");
        }
        else if (!MpvProcess.LocalFile(target.Video)) throw new FileNotFoundException();
        using var pipe = await MpvProcess.StartAsync(target.Executable, token).ConfigureAwait(false);
        using var cancellation = token.Register(pipe.Dispose);
        var progress = new ExternalProgress(target.Start, target.Length);
        bool verified = false, subtitleFailed = false;
        long reported = 0;
        MpvPoint Point() => new(progress.Position, progress.Completed, subtitleFailed);
        async Task Send(int id, params object[] command)
        {
            var bytes = Encoding.UTF8.GetBytes(JsonSerializer.Serialize(new { command, request_id = id }) + "\n");
            await pipe.WriteAsync(bytes, token).ConfigureAwait(false);
        }

        // Do not send any file paths before the expected mpv handshake.
        await Send(90, "get_property", "mpv-version").ConfigureAwait(false);
        await foreach (var line in Lines(pipe, token).ConfigureAwait(false))
        {
            if (!verified)
            {
                using var doc = JsonDocument.Parse(line);
                var value = doc.RootElement;
                if (!value.TryGetProperty("request_id", out var request) || !request.TryGetInt32(out int id) || id != 90)
                    continue;
                if (!value.TryGetProperty("error", out var message) || message.GetString() != "success" ||
                    !value.TryGetProperty("data", out var data) || data.GetString()?.StartsWith("mpv ", StringComparison.OrdinalIgnoreCase) != true)
                    throw new InvalidDataException("未找到兼容的 mpv。");
                verified = true;
                await Send(1, "observe_property", 1, "time-pos").ConfigureAwait(false);
                await Send(2, "observe_property", 2, "duration").ConfigureAwait(false);
                await Send(3, "loadfile", target.Video, "replace").ConfigureAwait(false);
                continue;
            }
            switch (progress.Read(line))
            {
                case ExternalEvent.Loaded:
                    if (progress.Position > 0) await Send(4, "seek", progress.Position / 1000.0, "absolute+exact").ConfigureAwait(false);
                    await Send(5, "set_property", "volume", Math.Clamp(target.Volume, 0, 100)).ConfigureAwait(false);
                    if (target.Speed != 1) await Send(9, "set_property", "speed", target.Speed).ConfigureAwait(false);
                    if (target.Subtitle != null)
                    {
                        await Send(6, "sub-add", target.Subtitle, "select").ConfigureAwait(false);
                        if (target.SubtitleOffset != 0)
                            await Send(7, "set_property", "sub-delay", target.SubtitleOffset / 1000.0).ConfigureAwait(false);
                    }
                    await Send(8, "set_property", "pause", false).ConfigureAwait(false);
                    break;
                case ExternalEvent.Started:
                    timeout.CancelAfter(Timeout.InfiniteTimeSpan);
                    updates.Report(Point());
                    break;
                case ExternalEvent.Progress:
                    long now = Environment.TickCount64;
                    if (now - reported < 400) break;
                    reported = now;
                    updates.Report(Point());
                    break;
                case ExternalEvent.SubtitleUnavailable:
                    subtitleFailed = true;
                    break;
                case ExternalEvent.Ended:
                    return Point();
                case ExternalEvent.Error:
                    throw new InvalidDataException("mpv 无法继续播放本集。");
            }
        }
        token.ThrowIfCancellationRequested();
        if (progress.Started) return Point();
        throw new IOException("mpv 未能启动。");
    }

    // mpv JSON IPC is newline-delimited. Bound each frame, including an unterminated response.
    private static async IAsyncEnumerable<string> Lines(Stream pipe, [EnumeratorCancellation] CancellationToken ct)
    {
        var buffer = new byte[65536];
        int rest = 0;
        while (true)
        {
            int n = await pipe.ReadAsync(buffer.AsMemory(rest), ct).ConfigureAwait(false);
            if (n == 0) yield break;
            int size = rest + n, from = 0;
            while (Array.IndexOf(buffer, (byte)'\n', from, size - from) is int end && end >= 0)
            {
                if (end > from) yield return Encoding.UTF8.GetString(buffer, from, end - from);
                from = end + 1;
            }
            rest = size - from;
            if (rest == buffer.Length) throw new InvalidDataException("mpv 返回的数据过长。");
            if (rest > 0) Buffer.BlockCopy(buffer, from, buffer, 0, rest);
        }
    }
}
