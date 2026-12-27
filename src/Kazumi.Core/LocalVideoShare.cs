using System.Net;
using System.Net.Http.Headers;
using System.Net.Sockets;
using System.Security.Cryptography;
using System.Text;
using Microsoft.Win32.SafeHandles;

namespace Kazumi.Core;

/// <summary>A single open video for a single receiver, limited to the current casting session.</summary>
public sealed class LocalVideoShare : IDisposable
{
    private readonly IPAddress receiver;
    private readonly SafeFileHandle video;
    private readonly long length;
    private readonly TcpListener listener;
    private readonly CancellationTokenSource stop;
    private readonly CancellationToken lifetime;
    private readonly SemaphoreSlim slots = new(4);
    private int closed;
    internal Uri Address { get; }
    public bool Active => !lifetime.IsCancellationRequested && Volatile.Read(ref closed) == 0;

    public static bool Supported(string path)
    {
        if (!Path.IsPathFullyQualified(path) || !Path.GetExtension(path).Equals(".mp4", StringComparison.OrdinalIgnoreCase))
            return false;
        if (OperatingSystem.IsWindows() && (path.Length < 4 || !char.IsAsciiLetter(path[0]) || path[1] != ':' ||
            path[2] != '\\' || path.AsSpan(2).Contains(':'))) return false;
        return !path.StartsWith("//", StringComparison.Ordinal) && !path.StartsWith(@"\\", StringComparison.Ordinal);
    }

    internal static LocalVideoShare Start(RendererDevice device, string file)
    {
        var peer = IPAddress.Parse(device.Address.Description.IdnHost);
        if (peer.AddressFamily != AddressFamily.InterNetwork || !RendererAddress.Private(peer))
            throw new InvalidDataException("本地投屏只支持同一局域网的 IPv4 设备。");
        // Resolve the route without sending a probe or listening on every adapter.
        using var route = new Socket(AddressFamily.InterNetwork, SocketType.Dgram, ProtocolType.Udp);
        route.Connect(peer, device.Address.Description.Port);
        if (route.LocalEndPoint is not IPEndPoint source || !RendererAddress.Private(source.Address) || source.Address.Equals(peer))
            throw new InvalidDataException("请将电脑和电视连接到同一个受信任的局域网。");
        return new(source.Address, peer, file);
    }

    internal static LocalVideoShare Loopback(string file, Task? acceptAfter = null) =>
        new(IPAddress.Loopback, IPAddress.Loopback, file, acceptAfter);
    internal bool Matches(RendererDevice device) =>
        Active && receiver.Equals(IPAddress.Parse(device.Address.Description.IdnHost));

    private LocalVideoShare(IPAddress local, IPAddress peer, string file, Task? acceptAfter = null)
    {
        receiver = peer;
        if (!Supported(file)) throw new InvalidDataException("请使用本机磁盘上的 MP4 文件。");
        var info = new FileInfo(file);
        if (!info.Exists || info.Attributes.HasFlag(FileAttributes.ReparsePoint) ||
            OperatingSystem.IsWindows() && new DriveInfo(info.Directory!.Root.FullName).DriveType is not (DriveType.Fixed or DriveType.Removable))
            throw new InvalidDataException("无法共享网络盘、链接或不可用的文件。");
        for (var dir = info.Directory; dir != null; dir = dir.Parent)
            if (dir.Attributes.HasFlag(FileAttributes.ReparsePoint)) throw new InvalidDataException("视频目录含有链接。");
        listener = new(local, 0) { ExclusiveAddressUse = true };
        video = File.OpenHandle(info.FullName, FileMode.Open, FileAccess.Read, FileShare.Read,
            FileOptions.Asynchronous | FileOptions.RandomAccess);
        stop = new(TimeSpan.FromHours(6));
        lifetime = stop.Token;
        try
        {
            length = RandomAccess.GetLength(video);
            if (length < 1) throw new InvalidDataException("当前视频文件是空的。");
            listener.Start(4);
            string id = Convert.ToHexString(RandomNumberGenerator.GetBytes(24));
            Address = new Uri($"http://{listener.LocalEndpoint}/{id}.mp4");
            _ = AcceptAsync(acceptAfter);
        }
        catch { Dispose(); throw; }
    }

    private static bool Expected(Exception e) => e is SocketException or OperationCanceledException or
        ObjectDisposedException or IOException or InvalidOperationException or UnauthorizedAccessException;

    private async Task AcceptAsync(Task? acceptAfter)
    {
        try
        {
            if (acceptAfter != null) await acceptAfter.WaitAsync(lifetime).ConfigureAwait(false);
            while (!lifetime.IsCancellationRequested)
            {
                TcpClient? client = null;
                try
                {
                    client = await listener.AcceptTcpClientAsync(lifetime).ConfigureAwait(false);
                    if (client.Client.RemoteEndPoint is not IPEndPoint peer || !peer.Address.Equals(receiver) || !slots.Wait(0))
                    { client.Dispose(); continue; }
                    _ = ServeAsync(client);
                }
                catch (SocketException ex) when (ex.SocketErrorCode is SocketError.ConnectionReset or SocketError.ConnectionAborted)
                {
                    client?.Dispose();
                }
            }
        }
        catch (Exception e) when (Expected(e)) { }
        finally { Dispose(); }
    }

    private async Task ServeAsync(TcpClient client)
    {
        try
        {
            using var timeout = CancellationTokenSource.CreateLinkedTokenSource(lifetime);
            var ct = timeout.Token;
            timeout.CancelAfter(TimeSpan.FromSeconds(6));
            var stream = client.GetStream();
            var buffer = new byte[8192];
            int used = 0, end;
            while ((end = buffer.AsSpan(0, used).IndexOf("\r\n\r\n"u8)) < 0)
            {
                if (used == buffer.Length) return;
                int n = await stream.ReadAsync(buffer.AsMemory(used), ct).ConfigureAwait(false);
                if (n == 0) return;
                used += n;
            }
            string[] headers = Encoding.ASCII.GetString(buffer, 0, end).Split("\r\n");
            string[] line = headers[0].Split(' ');
            Task Send(string response) => stream.WriteAsync(Encoding.ASCII.GetBytes(response), ct).AsTask();
            if (line is not ["GET" or "HEAD", _, "HTTP/1.1" or "HTTP/1.0"] || line[1] != Address.AbsolutePath ||
                headers.Skip(1).Any(h => h.StartsWith("Host:", StringComparison.OrdinalIgnoreCase) && h[5..].Trim() != Address.Authority))
            {
                await Send("HTTP/1.1 404 Not Found\r\nConnection: close\r\nContent-Length: 0\r\n\r\n").ConfigureAwait(false);
                return;
            }
            long from = 0, to = length - 1;
            var ranges = headers.Skip(1).Where(h => h.StartsWith("Range:", StringComparison.OrdinalIgnoreCase)).ToArray();
            bool partial = line[0] == "GET" && ranges.Length > 0;
            if (partial && (ranges.Length > 1 || !Interval(ranges[0][6..].Trim(), length, out from, out to)))
            {
                await Send($"HTTP/1.1 416 Range Not Satisfiable\r\nContent-Range: bytes */{length}\r\nConnection: close\r\nContent-Length: 0\r\n\r\n").ConfigureAwait(false);
                return;
            }
            string status = partial ? $"206 Partial Content\r\nContent-Range: bytes {from}-{to}/{length}" : "200 OK";
            await Send($"HTTP/1.1 {status}\r\nContent-Length: {to - from + 1}\r\nAccept-Ranges: bytes\r\n" +
                "Content-Type: video/mp4\r\nCache-Control: no-store\r\nConnection: close\r\n" +
                "transferMode.dlna.org: Streaming\r\ncontentFeatures.dlna.org: DLNA.ORG_OP=01;DLNA.ORG_CI=0\r\n\r\n").ConfigureAwait(false);
            if (line[0] == "HEAD") return;
            byte[] block = new byte[64 * 1024];
            while (from <= to && !ct.IsCancellationRequested)
            {
                timeout.CancelAfter(TimeSpan.FromSeconds(30));
                int n = await RandomAccess.ReadAsync(video, block.AsMemory(0, (int)Math.Min(block.Length, to - from + 1)), from, ct)
                    .ConfigureAwait(false);
                if (n == 0) return;
                await stream.WriteAsync(block.AsMemory(0, n), ct).ConfigureAwait(false);
                from += n;
            }
        }
        catch (Exception e) when (Expected(e)) { }
        finally { client.Dispose(); slots.Release(); }
    }

    private static bool Interval(string value, long size, out long first, out long last)
    {
        first = 0;
        last = size - 1;
        if (!RangeHeaderValue.TryParse(value, out var ranges) ||
            !ranges.Unit.Equals("bytes", StringComparison.OrdinalIgnoreCase) || ranges.Ranges.Count != 1) return false;
        var range = ranges.Ranges.First();
        if (range.From is long offset)
        {
            first = offset;
            if (range.To.HasValue) last = Math.Min(last, range.To.Value);
        }
        else if (range.To is > 0) first = Math.Max(0, size - range.To.Value);
        else return false;
        return first >= 0 && first <= last;
    }

    public void Dispose()
    {
        if (Interlocked.Exchange(ref closed, 1) != 0) return;
        stop.Cancel();
        listener.Stop();
        video.Dispose();
        stop.Dispose();
    }
}
