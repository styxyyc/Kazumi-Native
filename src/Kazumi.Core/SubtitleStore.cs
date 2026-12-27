using System.Net;
using System.Text;
using System.Text.RegularExpressions;

namespace Kazumi.Core;

/// <summary>Normalize bounded subtitle text to private UTF-8 files. Never persist the download URL.</summary>
public sealed class SubtitleStore
{
    private const int Limit = 8 * 1024 * 1024;
    private static readonly Lazy<HttpClient> Client = new(RuleClient.CreatePublicClient);
    private static readonly UTF8Encoding Utf8 = new(false, true);
    private readonly HttpClient http;
    private readonly string directory;

    public SubtitleStore(string root) : this(root, Client.Value) { }
    internal SubtitleStore(string root, HttpClient client)
    {
        directory = Path.Combine(Path.GetFullPath(root), "Subtitles");
        http = client;
    }

    public Task<string> AddLocalAsync(string file, string encoding, CancellationToken token = default) =>
        Task.Run(async () =>
        {
            token.ThrowIfCancellationRequested();
            await using var stream = new FileStream(file, FileMode.Open, FileAccess.Read, FileShare.Read, 65536, true);
            if (stream.Length > Limit) throw new InvalidDataException("字幕不能超过 8 MiB。");
            return await ImportAsync(stream, encoding, token).ConfigureAwait(false);
        }, token);

    public async Task<string> AddRemoteAsync(string address, string encoding, CancellationToken token = default)
    {
        if (!RuleClient.PublicHttps(address, out var url))
            throw new InvalidDataException("请使用不带登录信息的公网 HTTPS 字幕直链。");
        using var timeout = CancellationTokenSource.CreateLinkedTokenSource(token);
        timeout.CancelAfter(TimeSpan.FromSeconds(30));
        try
        {
            using var request = new HttpRequestMessage(HttpMethod.Get, url);
            request.Headers.UserAgent.ParseAdd(BuildInfo.UserAgent);
            using var response = await http.SendAsync(request, HttpCompletionOption.ResponseHeadersRead, timeout.Token).ConfigureAwait(false);
            if (response.StatusCode != HttpStatusCode.OK)
                throw new InvalidDataException("无法读取字幕，请检查直链是否有效。");
            if (response.Content.Headers.ContentLength > Limit)
                throw new InvalidDataException("字幕不能超过 8 MiB。");
            await using var stream = await response.Content.ReadAsStreamAsync(timeout.Token).ConfigureAwait(false);
            return await ImportAsync(stream, encoding, timeout.Token).ConfigureAwait(false);
        }
        catch (OperationCanceledException) when (!token.IsCancellationRequested)
        { throw new TimeoutException("读取字幕超时。"); }
        catch (HttpRequestException)
        { throw new InvalidDataException("连接字幕站点失败，请检查网络和直链。"); }
    }

    // Only files created with our random name format are eligible for restoration or removal.
    public string? Resolve(string? key)
    {
        if (string.IsNullOrEmpty(key) || key.Length != 36 || !Guid.TryParseExact(key[..32], "N", out _) ||
            key[32..] is not (".srt" or ".ass" or ".vtt") || !Directory.Exists(directory) || !SafeDirectory()) return null;
        var file = Path.Combine(directory, key);
        var info = new FileInfo(file);
        return info.Exists && !info.Attributes.HasFlag(FileAttributes.ReparsePoint) ? file : null;
    }

    public void Remove(string? key)
    {
        if (Resolve(key) is { } path) File.Delete(path);
    }

    private bool SafeDirectory() =>
        !File.GetAttributes(directory).HasFlag(FileAttributes.ReparsePoint) &&
        !Directory.GetParent(directory)!.Attributes.HasFlag(FileAttributes.ReparsePoint);

    private async Task<string> ImportAsync(Stream input, string encoding, CancellationToken token)
    {
        var buffer = new byte[65536];
        using var bytes = new MemoryStream();
        int count;
        while ((count = await input.ReadAsync(buffer, token).ConfigureAwait(false)) > 0)
        {
            if (bytes.Length + count > Limit) throw new InvalidDataException("字幕不能超过 8 MiB。");
            bytes.Write(buffer, 0, count);
        }
        token.ThrowIfCancellationRequested();
        var text = Decode(bytes.ToArray(), encoding);
        var extension = Format(text);
        var key = Guid.NewGuid().ToString("N") + extension;
        Directory.CreateDirectory(directory);
        if (!SafeDirectory()) throw new InvalidDataException("字幕目录不能是链接。");
        var path = Path.Combine(directory, key);
        bool created = false;
        try
        {
            await using var output = new FileStream(path, FileMode.CreateNew, FileAccess.Write, FileShare.None, 65536, true);
            created = true;
            await output.WriteAsync(Utf8.GetBytes(text), token).ConfigureAwait(false);
            return key;
        }
        catch
        {
            if (created) File.Delete(path);
            throw;
        }
    }

    internal static string Decode(byte[] bytes, string encoding)
    {
        try
        {
            ReadOnlySpan<byte> data = bytes;
            if (data.StartsWith(new byte[] { 0xEF, 0xBB, 0xBF })) return Utf8.GetString(data[3..]);
            if (data.StartsWith(new byte[] { 0xFF, 0xFE })) return new UnicodeEncoding(false, false, true).GetString(data[2..]);
            if (data.StartsWith(new byte[] { 0xFE, 0xFF })) return new UnicodeEncoding(true, false, true).GetString(data[2..]);
            if (encoding == "Auto")
            {
                try { return Utf8.GetString(data); }
                catch (DecoderFallbackException) { encoding = "GB18030"; }
            }
            if (encoding == "UTF-8") return Utf8.GetString(data);
            int code = encoding switch
            {
                "GB18030" => 54936, "Big5" => 950, "Shift_JIS" => 932, "EUC-KR" => 51949,
                "Windows-1252" => 1252, _ => throw new InvalidDataException("请重新选择字幕编码。")
            };
            var reader = CodePagesEncodingProvider.Instance.GetEncoding(code, EncoderFallback.ExceptionFallback,
                DecoderFallback.ExceptionFallback) ?? throw new InvalidDataException("本机不支持此字幕编码。");
            return reader.GetString(data);
        }
        catch (ArgumentException)
        { throw new InvalidDataException("字幕编码不匹配，请重新选择编码后载入。"); }
    }

    private static string Format(string text)
    {
        const RegexOptions options = RegexOptions.CultureInvariant | RegexOptions.IgnoreCase |
            RegexOptions.Multiline | RegexOptions.NonBacktracking;
        if (text.Length > 0 && !text.Any(c => char.IsControl(c) && c is not ('\t' or '\r' or '\n')))
        {
            if (Regex.IsMatch(text, @"^[ \t]*Dialogue:[^\n]*\d:\d\d:\d\d", options)
                && Regex.IsMatch(text, @"^[ \t]*\[Events\]", options)) return ".ass";
            if (Regex.IsMatch(text, @"^[ \t]*(?:\d+:)?\d\d:\d\d[.,]\d{1,3}[ \t]+-->[ \t]+(?:\d+:)?\d\d:\d\d[.,]\d{1,3}", options))
                return text.TrimStart().StartsWith("WEBVTT", StringComparison.OrdinalIgnoreCase) ? ".vtt" : ".srt";
        }
        throw new InvalidDataException("没有识别到有效的 SRT、ASS、SSA 或 WebVTT 字幕。");
    }
}
