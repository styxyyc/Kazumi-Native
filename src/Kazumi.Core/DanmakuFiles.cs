using System.Globalization;
using System.Text;
using System.Text.Encodings.Web;
using System.Text.Json;
using System.Xml;

namespace Kazumi.Core;

public sealed class DanmakuFiles(string root)
{
    public const int MaxBytes = 12 * 1024 * 1024;
    private const int MaxRows = 100000;
    private readonly string directory = Path.Combine(root, "danmaku");
    private static readonly HttpClient PublicClient = RuleClient.CreatePublicClient();

    public static List<DanmakuComment> Parse(byte[] data, CancellationToken ct = default)
    {
        ct.ThrowIfCancellationRequested();
        if (data.Length is 0 or > MaxBytes) throw new InvalidDataException("弹幕文件为空或超过 12 MiB。");
        var comments = new List<DanmakuComment>();
        int offset = data.AsSpan().StartsWith(Encoding.UTF8.Preamble) ? Encoding.UTF8.Preamble.Length : 0;
        while (offset < data.Length && data[offset] is 9 or 10 or 13 or 32) offset++;
        try
        {
            if (offset < data.Length && data[offset] is (byte)'[' or (byte)'{')
            {
                using var doc = JsonDocument.Parse(data.AsMemory(offset), new JsonDocumentOptions { MaxDepth = 16 });
                var rows = doc.RootElement;
                if (rows.ValueKind == JsonValueKind.Object && rows.TryGetProperty("comments", out var items))
                    rows = items;
                if (rows.ValueKind != JsonValueKind.Array) throw new InvalidDataException("弹弹 JSON 没有弹幕列表。");
                int count = 0;
                foreach (var item in rows.EnumerateArray())
                {
                    if (count++ >= MaxRows) break;
                    ct.ThrowIfCancellationRequested();
                    if (item.ValueKind == JsonValueKind.Object &&
                        item.TryGetProperty("p", out var metadata) && metadata.ValueKind == JsonValueKind.String &&
                        item.TryGetProperty("m", out var text) && text.ValueKind == JsonValueKind.String)
                        Add(metadata.GetString(), text.GetString(), false);
                }
            }
            else
            {
                using var stream = new MemoryStream(data, writable: false);
                using var reader = XmlReader.Create(stream, new XmlReaderSettings
                {
                    DtdProcessing = DtdProcessing.Prohibit, XmlResolver = null,
                    MaxCharactersInDocument = MaxBytes, IgnoreComments = true, IgnoreProcessingInstructions = true
                });
                int count = 0;
                while (!reader.EOF && count < MaxRows)
                {
                    ct.ThrowIfCancellationRequested();
                    if (reader.Depth > 32) throw new InvalidDataException("弹幕 XML 嵌套过深。");
                    if (reader.NodeType != XmlNodeType.Element || reader.LocalName != "d")
                    {
                        reader.Read();
                        continue;
                    }
                    count++;
                    var metadata = reader.GetAttribute("p");
                    Add(metadata, reader.ReadElementContentAsString(), true);
                }
            }
        }
        catch (Exception ex) when (ex is XmlException or JsonException or InvalidOperationException or FormatException)
        { throw new InvalidDataException("弹幕格式无效，请检查 XML 或 JSON。"); }
        if (comments.Count == 0) throw new InvalidDataException("没有可显示的弹幕。");
        ct.ThrowIfCancellationRequested();
        return comments.OrderBy(p => p.TimeMs).ToList();

        void Add(string? metadata, string? text, bool bili)
        {
            if (metadata is not { Length: > 0 and <= 1024 } || string.IsNullOrWhiteSpace(text)) return;
            var fields = metadata.Split(',', 5);
            int colorField = bili ? 3 : 2;
            if (fields.Length <= colorField ||
                !double.TryParse(fields[0], NumberStyles.Float, CultureInfo.InvariantCulture, out double seconds) ||
                !double.IsFinite(seconds) || seconds is < 0 or >= 10000000 ||
                !int.TryParse(fields[1], out var mode) || mode is < 1 or > 5 ||
                !int.TryParse(fields[colorField], out var color) || color is < 0 or > 0xFFFFFF) return;
            var value = new StringBuilder();
            foreach (var rune in text.Trim().EnumerateRunes())
            {
                if (value.Length + rune.Utf16SequenceLength > 140) break;
                if (Rune.IsControl(rune) || rune.Value is >= 0x202A and <= 0x202E or >= 0x2066 and <= 0x2069 or 0x2028 or 0x2029)
                    value.Append(' ');
                else value.Append(rune.ToString());
            }
            var clean = value.ToString().Trim();
            if (clean.Length == 0) return;
            comments.Add(new((long)Math.Round(seconds * 1000), mode <= 3 ? DanmakuMode.Scroll : (DanmakuMode)mode,
                color, clean));
        }
    }

    internal static async Task<byte[]> ReadBoundedAsync(Stream stream, int limit, CancellationToken ct)
    {
        using var memory = new MemoryStream();
        var buffer = new byte[32768];
        int read;
        while ((read = await stream.ReadAsync(buffer, ct).ConfigureAwait(false)) != 0)
        {
            if (memory.Length + read > limit) throw new InvalidDataException("弹幕数据超过大小限制。");
            memory.Write(buffer, 0, read);
        }
        return memory.ToArray();
    }

    internal static async Task<byte[]> FetchAsync(HttpClient client, HttpRequestMessage request, int limit, CancellationToken ct)
    {
        using var timeout = CancellationTokenSource.CreateLinkedTokenSource(ct);
        timeout.CancelAfter(TimeSpan.FromSeconds(18));
        using var response = await client.SendAsync(request, HttpCompletionOption.ResponseHeadersRead, timeout.Token)
            .ConfigureAwait(false);
        response.EnsureSuccessStatusCode();
        if (response.Content.Headers.ContentLength > limit) throw new InvalidDataException("弹幕数据超过大小限制。");
        await using var stream = await response.Content.ReadAsStreamAsync(timeout.Token).ConfigureAwait(false);
        return await ReadBoundedAsync(stream, limit, timeout.Token).ConfigureAwait(false);
    }

    public static Task<List<DanmakuComment>> ImportUrlAsync(string address, CancellationToken ct = default) =>
        ImportUrlAsync(address, PublicClient, ct);

    internal static async Task<List<DanmakuComment>> ImportUrlAsync(string address, HttpClient client, CancellationToken ct)
    {
        if (!RuleClient.PublicHttps(address, out var uri)) throw new InvalidDataException("请使用公网 HTTPS 弹幕网址。");
        using var request = new HttpRequestMessage(HttpMethod.Get, uri);
        request.Headers.UserAgent.ParseAdd(BuildInfo.UserAgent);
        var bytes = await FetchAsync(client, request, MaxBytes, ct).ConfigureAwait(false);
        return await Task.Run(() => Parse(bytes, ct), ct).ConfigureAwait(false);
    }

    public static async Task<List<DanmakuComment>> ImportFileAsync(string file, CancellationToken ct = default)
    {
        var fullPath = Path.GetFullPath(file);
        if (fullPath.StartsWith(@"\\", StringComparison.Ordinal))
            throw new InvalidDataException("请选择本机文件或使用 HTTPS 弹幕网址。");
        await using var stream = new FileStream(fullPath, FileMode.Open, FileAccess.Read, FileShare.Read, 32768, true);
        if (stream.Length > MaxBytes) throw new InvalidDataException("弹幕文件超过 12 MiB。");
        var bytes = await ReadBoundedAsync(stream, MaxBytes, ct).ConfigureAwait(false);
        return await Task.Run(() => Parse(bytes, ct), ct).ConfigureAwait(false);
    }

    private string Location(string key)
    {
        if (!Guid.TryParseExact(key, "N", out var id)) throw new InvalidDataException("本机弹幕标识无效。");
        return Path.Combine(directory, id.ToString("N") + ".json");
    }

    public Task<List<DanmakuComment>> RestoreAsync(string key, CancellationToken ct = default) =>
        ImportFileAsync(Location(key), ct);

    public void Remove(string key) => File.Delete(Location(key));

    // Save only sanitized display fields. No publisher identifiers, input path, URL, service key or query.
    public async Task<string> SaveAsync(IReadOnlyList<DanmakuComment> rows, CancellationToken ct = default)
    {
        var data = await Task.Run(() =>
        {
            using var memory = new MemoryStream();
            using var writer = new Utf8JsonWriter(memory, new() { Encoder = JavaScriptEncoder.UnsafeRelaxedJsonEscaping });
            writer.WriteStartArray();
            foreach (var row in rows.Take(MaxRows))
            {
                ct.ThrowIfCancellationRequested();
                writer.WriteStartObject();
                writer.WriteString("p", FormattableString.Invariant($"{row.TimeMs / 1000m},{(int)row.Mode},{row.Color}"));
                writer.WriteString("m", row.Text);
                writer.WriteEndObject();
                if (writer.BytesCommitted + writer.BytesPending > MaxBytes - 1)
                    throw new InvalidDataException("整理后的弹幕超过 12 MiB。");
            }
            writer.WriteEndArray();
            writer.Flush();
            return memory.ToArray();
        }, ct).ConfigureAwait(false);
        Directory.CreateDirectory(directory);
        var key = Guid.NewGuid().ToString("N");
        var path = Location(key);
        await using var file = new FileStream(path, FileMode.CreateNew, FileAccess.Write, FileShare.None, 32768, true);
        try { await file.WriteAsync(data, ct).ConfigureAwait(false); }
        catch
        {
            await file.DisposeAsync().ConfigureAwait(false);
            File.Delete(path);
            throw;
        }
        return key;
    }
}
