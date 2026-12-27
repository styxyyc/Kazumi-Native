using System.Net.Security;
using System.Net.Sockets;
using System.Security.Authentication;
using System.Text.Json;
using System.Threading.Channels;

namespace Kazumi.Core;

internal sealed class SyncplayWire
{
    private const int LineLimit = 65536;
    private readonly byte[] partial = new byte[LineLimit + 1];
    private int count;

    internal static byte[] Encode(object message)
    {
        byte[] json = JsonSerializer.SerializeToUtf8Bytes(message);
        if (json.Length is <= 2 or > LineLimit || json[0] != (byte)'{')
            throw new InvalidDataException("同步消息格式或大小不受支持。");
        return [.. json, 13, 10];
    }

    private static JsonElement Parse(ReadOnlyMemory<byte> data)
    {
        using var doc = JsonDocument.Parse(data, new JsonDocumentOptions { AllowDuplicateProperties = false, MaxDepth = 24 });
        if (doc.RootElement.ValueKind != JsonValueKind.Object || !doc.RootElement.EnumerateObject().Any())
            throw new InvalidDataException("同步消息格式无效。");
        return doc.RootElement.Clone();
    }

    internal List<JsonElement> Feed(ReadOnlySpan<byte> data)
    {
        List<JsonElement> messages = [];
        foreach (byte b in data)
        {
            if (b != 10)
            {
                if (count == partial.Length) throw new InvalidDataException("同步消息过长。");
                partial[count++] = b;
                continue;
            }
            if (count > 0 && partial[count - 1] == 13) count--;
            if (count is 0 or > LineLimit || messages.Count == 128)
                throw new InvalidDataException("同步消息过多或格式无效。");
            messages.Add(Parse(partial.AsMemory(0, count)));
            count = 0;
        }
        return messages;
    }

    // Read no further than the first LF. A buffered plaintext reader could consume TLS records.
    internal static async Task NegotiateAsync(Stream stream, CancellationToken ct)
    {
        await stream.WriteAsync("{\"TLS\":{\"startTLS\":\"send\"}}\r\n"u8.ToArray(), ct).ConfigureAwait(false);
        byte[] reply = new byte[1024];
        for (int i = 0; i < reply.Length; i++)
        {
            if (await stream.ReadAsync(reply.AsMemory(i, 1), ct).ConfigureAwait(false) == 0) break;
            if (reply[i] != 10) continue;
            var obj = Parse(reply.AsMemory(0, i));
            if (obj.EnumerateObject().Count() == 1 && obj.TryGetProperty("TLS", out var tls) &&
                tls.ValueKind == JsonValueKind.Object && tls.EnumerateObject().Count() == 1 &&
                tls.TryGetProperty("startTLS", out var ok) &&
                (ok.ValueKind == JsonValueKind.True || ok.ValueKind == JsonValueKind.String && ok.GetString() == "true"))
                return;
            break;
        }
        throw new InvalidDataException("服务器不支持 Syncplay 加密升级，已停止连接。");
    }
}

/// <summary>Single-use Syncplay connection. The only plaintext write is the STARTTLS request.</summary>
public sealed class SyncplayConnection(SyncplayRoom room)
{
    private readonly Channel<byte[]> output = Channel.CreateBounded<byte[]>(new BoundedChannelOptions(64)
        { SingleReader = true });
    private int started;

    public void Send(byte[] frame)
    {
        if (frame.Length > 65538 || !output.Writer.TryWrite(frame))
            throw new InvalidDataException("同步连接繁忙，请重新加入。");
    }

    public async Task RunAsync(Func<JsonElement, Task> receive, CancellationToken ct)
    {
        if (Interlocked.Exchange(ref started, 1) != 0) throw new InvalidOperationException();
        using var client = new TcpClient { NoDelay = true };
        using var deadline = CancellationTokenSource.CreateLinkedTokenSource(ct);
        deadline.CancelAfter(TimeSpan.FromSeconds(12));
        try
        {
            await client.ConnectAsync(room.Host, room.Port, deadline.Token).ConfigureAwait(false);
            using var stream = client.GetStream();
            using var tls = await AuthenticateAsync(stream, room.Host, deadline.Token).ConfigureAwait(false);
            await tls.WriteAsync(SyncplayPeer.Hello(room), deadline.Token).ConfigureAwait(false);
            deadline.CancelAfter(Timeout.Infinite);
            using var session = CancellationTokenSource.CreateLinkedTokenSource(ct);
            var reader = ReadAsync(tls, receive, session.Token);
            var writer = WriteAsync(tls, session.Token);
            await Task.WhenAny(reader, writer).ConfigureAwait(false);
            session.Cancel();
            await Task.WhenAll(reader, writer).ConfigureAwait(false);
        }
        catch (OperationCanceledException) when (!ct.IsCancellationRequested)
        { throw new TimeoutException("等待同步服务器超时，请检查主机与端口。"); }
        finally { output.Writer.TryComplete(); }
    }

    internal static async Task<SslStream> AuthenticateAsync(Stream stream, string host, CancellationToken ct)
    {
        using var upgrade = CancellationTokenSource.CreateLinkedTokenSource(ct);
        upgrade.CancelAfter(TimeSpan.FromSeconds(7));
        await SyncplayWire.NegotiateAsync(stream, upgrade.Token).ConfigureAwait(false);
        var tls = new SslStream(stream);
        try
        {
            await tls.AuthenticateAsClientAsync(new SslClientAuthenticationOptions
            {
                TargetHost = host, EnabledSslProtocols = SslProtocols.Tls12 | SslProtocols.Tls13,
                AllowRenegotiation = false
            }, ct).ConfigureAwait(false);
            if (!tls.IsAuthenticated || !tls.IsEncrypted) throw new AuthenticationException();
            return tls;
        }
        catch
        {
            tls.Dispose();
            throw;
        }
    }

    private async Task WriteAsync(SslStream tls, CancellationToken ct)
    {
        await foreach (var record in output.Reader.ReadAllAsync(ct).ConfigureAwait(false))
            await tls.WriteAsync(record, ct).ConfigureAwait(false);
    }

    private static async Task ReadAsync(SslStream tls, Func<JsonElement, Task> receive, CancellationToken ct)
    {
        var lines = new SyncplayWire();
        byte[] buffer = new byte[8192];
        while (true)
        {
            int length = await tls.ReadAsync(buffer, ct).ConfigureAwait(false);
            if (length == 0) throw new InvalidDataException("服务器已关闭同步连接。");
            foreach (var message in lines.Feed(buffer.AsSpan(0, length)))
            {
                ct.ThrowIfCancellationRequested();
                // Await delivery instead of accumulating data when the player thread is busy.
                await receive(message).ConfigureAwait(false);
            }
        }
    }
}
