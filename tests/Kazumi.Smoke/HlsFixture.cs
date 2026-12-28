using System.IO;
using System.Net;
using System.Net.Sockets;
using System.Text;
using LibVLCSharp.Shared;

internal sealed class HlsFixture : IAsyncDisposable
{
    // Remux with the existing keyframes. No external encoder or network.
    internal static void Generate(string root, string? input = null)
    {
        using var engine = new LibVLC("--quiet", "--no-video-title-show");
        using var media = new Media(engine, new Uri(input ?? Path.Combine(AppContext.BaseDirectory, "Assets", "Dusk.mp4")));
        using var mux = new MediaPlayer(engine);
        string folder = root.Replace('\\', '/');
        media.AddOption(":sout=#std{access=livehttp{seglen=1,delsegs=false,numsegs=0,index=\"" +
            folder + "/playlist.m3u8\",index-url='dusk-####.ts'},mux=ts{use-key-frames},dst=\"" + folder + "/dusk-####.ts\"}");
        long deadline = Environment.TickCount64 + 20_000;
        if (!mux.Play(media)) throw new InvalidOperationException("Cannot start fixture remux.");
        while (mux.State is not (VLCState.Ended or VLCState.Error) && Environment.TickCount64 < deadline)
            Thread.Sleep(35);
        if (mux.State != VLCState.Ended) throw new InvalidOperationException("Fixture remux failed.");
        mux.Stop();
    }

    private readonly TcpListener listener = new(IPAddress.Loopback, 0);
    private readonly CancellationTokenSource stop = new();
    private readonly Dictionary<string, (int Index, byte[] Data)> files = new(StringComparer.Ordinal);
    private readonly List<Task> requests = [];
    private readonly Task accepting;
    private readonly TaskCompletionSource primaryGate = new(TaskCreationOptions.RunContinuationsAsynchronously);
    private readonly TaskCompletionSource backupGate = new(TaskCreationOptions.RunContinuationsAsynchronously);
    private volatile bool primaryBlocked, backupStarted;
    internal Uri Primary { get; }
    internal Uri Backup { get; }
    internal bool PrimaryBlocked => primaryBlocked;
    internal bool BackupStarted => backupStarted;

    private void AddPlaylist(string root, string prefix, int minimum)
    {
        var playlist = File.ReadAllText(Path.Combine(root, "playlist.m3u8")).ReplaceLineEndings("\n");
        // livehttp advertises the minimum, not the actual duration up to the next keyframe.
        int target = 2, count = 0;
        foreach (string line in playlist.Split('\n', StringSplitOptions.TrimEntries | StringSplitOptions.RemoveEmptyEntries))
        {
            if (line.StartsWith("#EXTINF:"))
                target = Math.Max(target, (int)Math.Ceiling(double.Parse(line[8..].Split(',')[0], System.Globalization.CultureInfo.InvariantCulture)));
            if (line.StartsWith('#')) continue;
            if (line != $"dusk-{++count:0000}.ts") throw new InvalidDataException("Unexpected HLS fixture file.");
            files.Add(prefix + line, (count, File.ReadAllBytes(Path.Combine(root, line))));
        }
        if (count < minimum || !playlist.Contains("#EXT-X-ENDLIST")) throw new InvalidDataException($"Incomplete HLS fixture ({count} segments).");
        playlist = playlist.Replace("#EXT-X-TARGETDURATION:1\n", $"#EXT-X-TARGETDURATION:{target}\n")
            .Replace("dusk-", prefix + "dusk-");
        files[prefix + "playlist.m3u8"] = (0, Encoding.UTF8.GetBytes(playlist));
    }

    internal HlsFixture(string root, bool holdBackup, bool adaptive = false)
    {
        if (adaptive)
        {
            AddPlaylist(Path.Combine(root, "360"), "low-", 2);
            AddPlaylist(Path.Combine(root, "720"), "high-", 2);
            files["playlist.m3u8"] = (0, Encoding.UTF8.GetBytes(
                "#EXTM3U\n#EXT-X-STREAM-INF:BANDWIDTH=450000,RESOLUTION=640x360\nlow-playlist.m3u8\n" +
                "#EXT-X-STREAM-INF:BANDWIDTH=1300000,RESOLUTION=1280x720\nhigh-playlist.m3u8\n"));
            ReleasePrimary();
        }
        else AddPlaylist(root, "", 7);
        if (!holdBackup) ReleaseBackup();
        listener.Start(16);
        var origin = new Uri($"http://127.0.0.1:{((IPEndPoint)listener.LocalEndpoint).Port}/");
        Primary = new Uri(origin, "primary/playlist.m3u8");
        Backup = new Uri(origin, "backup/playlist.m3u8");
        accepting = Accept(stop.Token);
    }

    internal void ReleasePrimary() => primaryGate.TrySetResult();
    internal void ReleaseBackup() => backupGate.TrySetResult();

    private async Task Accept(CancellationToken ct)
    {
        try
        {
            while (!ct.IsCancellationRequested)
            {
                var client = await listener.AcceptTcpClientAsync(ct).ConfigureAwait(false);
                requests.RemoveAll(t => t.IsCompletedSuccessfully);
                if (requests.Count >= 64) client.Dispose();
                else requests.Add(Serve(client, ct));
            }
        }
        catch (Exception e) when (ct.IsCancellationRequested && e is OperationCanceledException or SocketException or ObjectDisposedException) { }
    }

    // Only serve a preloaded fixture on loopback. Never map an HTTP request to a filesystem path.
    private async Task Serve(TcpClient client, CancellationToken ct)
    {
        using var peer = client;
        try
        {
            using var stream = peer.GetStream();
            using var timeout = CancellationTokenSource.CreateLinkedTokenSource(ct);
            timeout.CancelAfter(TimeSpan.FromSeconds(4));
            var header = new byte[8192];
            int count = 0;
            while (header.AsSpan(0, count).IndexOf("\r\n\r\n"u8) < 0)
            {
                if (count == header.Length) return;
                int n = await stream.ReadAsync(header.AsMemory(count), timeout.Token).ConfigureAwait(false);
                if (n == 0) return;
                count += n;
            }
            var lines = Encoding.ASCII.GetString(header, 0, count).Split("\r\n");
            if (lines[0].Split(' ') is not [var method, var path, _] || method is not ("HEAD" or "GET") ||
                path.Split('/') is not ["", "primary" or "backup", var name] || !files.TryGetValue(name, out var item))
                return;
            string type = item.Index == 0 ? "application/vnd.apple.mpegurl" : "video/mp2t";
            string status = "200 OK", extra = "";
            int from = 0, to = item.Data.Length - 1;
            const string prefix = "Range: bytes=";
            var range = lines.FirstOrDefault(s => s.StartsWith(prefix, StringComparison.OrdinalIgnoreCase));
            if (range != null)
            {
                if (range[prefix.Length..].Split('-') is not [var start, var end] ||
                    !int.TryParse(start, out from) || from < 0 || from >= item.Data.Length) return;
                if (end.Length != 0 && (!int.TryParse(end, out to) || to < from)) return;
                to = Math.Min(to, item.Data.Length - 1);
                status = "206 Partial Content";
                extra = $"Content-Range: bytes {from}-{to}/{item.Data.Length}\r\n";
            }
            int length = to - from + 1;
            var response = Encoding.ASCII.GetBytes($"HTTP/1.1 {status}\r\nContent-Type: {type}\r\n" +
                $"Cache-Control: no-store\r\nAccept-Ranges: bytes\r\n{extra}Content-Length: {length}\r\nConnection: close\r\n\r\n");
            await stream.WriteAsync(response, ct).ConfigureAwait(false);
            if (method == "HEAD") return;

            // Return headers, then stall the body, just like a segment transfer that stops making progress.
            if (path.StartsWith("/primary/", StringComparison.Ordinal))
            {
                if (item.Index >= 4)
                {
                    primaryBlocked = true;
                    await primaryGate.Task.WaitAsync(ct).ConfigureAwait(false);
                }
            }
            else if (item.Index >= 1)
            {
                backupStarted = true;
                await backupGate.Task.WaitAsync(ct).ConfigureAwait(false);
            }
            await stream.WriteAsync(item.Data.AsMemory(from, length), ct).ConfigureAwait(false);
        }
        catch (Exception e) when (e is OperationCanceledException or IOException or SocketException or ObjectDisposedException) { }
    }

    public async ValueTask DisposeAsync()
    {
        stop.Cancel();
        listener.Stop();
        ReleasePrimary();
        ReleaseBackup();
        await accepting.ConfigureAwait(false);
        await Task.WhenAll(requests).ConfigureAwait(false);
        stop.Dispose();
    }
}
