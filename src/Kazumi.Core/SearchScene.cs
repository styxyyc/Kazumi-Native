using System.Net;
using System.Text.Json;

namespace Kazumi.Core;

public sealed record SceneResult(int Id, string Title, string Alternative, string Episode, int? Seconds, double Score);

public static class SearchScene
{
    private const int MaxImage = 2 * 1024 * 1024, MaxResponse = 1024 * 1024;

    // The caller displays the re-encoded preview and gets explicit confirmation for this one upload.
    public static async Task<List<SceneResult>> IdentifyAsync(byte[] preview, CancellationToken ct)
    {
        using var http = RuleClient.CreatePublicClient();
        http.Timeout = TimeSpan.FromSeconds(25);
        http.MaxResponseContentBufferSize = MaxResponse;
        return await IdentifyAsync(preview, http, ct).ConfigureAwait(false);
    }

    internal static async Task<List<SceneResult>> IdentifyAsync(byte[] preview, HttpClient http, CancellationToken ct)
    {
        ct.ThrowIfCancellationRequested();
        if (preview.Length is < 5 or > MaxImage || preview[0] != 0xff || preview[1] != 0xd8 || preview[2] != 0xff ||
            preview[^2] != 0xff || preview[^1] != 0xd9)
            throw new InvalidDataException("请使用不超过 2 MiB 的 JPEG 预览图。");
        using var request = new HttpRequestMessage(HttpMethod.Post, "https://api.trace.moe/search?anilistInfo&cutBorders=1")
        {
            Content = new ByteArrayContent(preview)
        };
        request.Content.Headers.ContentType = new("image/jpeg");
        request.Headers.UserAgent.ParseAdd(BuildInfo.UserAgent);
        request.Headers.CacheControl = new() { NoStore = true };
        request.Headers.Accept.ParseAdd("application/json");
        using var response = await http.SendAsync(request, ct).ConfigureAwait(false);
        if (response.StatusCode == HttpStatusCode.TooManyRequests)
            throw new InvalidDataException("已达到在线识别频率限制，请稍后再试或使用本机提取的文字。");
        if (response.StatusCode == HttpStatusCode.ServiceUnavailable)
            throw new InvalidDataException("在线识别正在排队，请稍后再试。");
        response.EnsureSuccessStatusCode();
        var data = await response.Content.ReadAsByteArrayAsync(ct).ConfigureAwait(false);
        if (data.Length > MaxResponse) throw new InvalidDataException("在线识别返回的数据过大。");
        using var json = JsonDocument.Parse(data, new JsonDocumentOptions { MaxDepth = 16 });
        var root = json.RootElement;
        var result = Field(root, "result");
        if (Text(root, "error").Length != 0 || result.ValueKind != JsonValueKind.Array)
            throw new InvalidDataException("未能识别画面，请换一张截图或稍后再试。");
        return result.EnumerateArray().Take(100).Select(Match).OfType<SceneResult>()
            .OrderByDescending(x => x.Score).DistinctBy(x => x.Id).Take(6).ToList();
    }

    private static JsonElement Field(JsonElement item, string name) =>
        item.ValueKind == JsonValueKind.Object && item.TryGetProperty(name, out var child) ? child : default;
    private static string Text(JsonElement item, string name) =>
        Field(item, name) is { ValueKind: JsonValueKind.String } value ? value.GetString()!.Trim() : "";
    private static int? Number(JsonElement value) =>
        value.ValueKind == JsonValueKind.Number && value.TryGetInt32(out int n) ? n : null;
    private static double? Decimal(JsonElement item, string key) =>
        Field(item, key) is { ValueKind: JsonValueKind.Number } value && value.TryGetDouble(out double n)
            && double.IsFinite(n) ? n : null;

    private static SceneResult? Match(JsonElement row)
    {
        var anime = Field(row, "anilist");
        var id = Number(Field(anime, "id"));
        var score = Decimal(row, "similarity");
        if (id is not > 0 || score is not (>= 0 and <= 1) || Field(anime, "isAdult").ValueKind != JsonValueKind.False)
            return null;
        var names = Field(anime, "title");
        var titles = new[] { "native", "romaji", "english" }.Select(name => Text(names, name))
            .Where(t => t.Length is > 0 and <= 180 && !t.Any(char.IsControl)).Distinct().ToList();
        if (titles.Count == 0) return null;
        var episodes = Field(row, "episode");
        var range = episodes.ValueKind == JsonValueKind.Array && episodes.GetArrayLength() > 0;
        int? first = Number(Field(row, "episode_start")) ?? (range ? Number(episodes[0]) : Number(episodes));
        int? last = Number(Field(row, "episode_end")) ?? (range ? Number(episodes[episodes.GetArrayLength() - 1]) : null);
        string episode = first is not (> 0 and <= 100000) ? "" :
            last > first && last <= 100000 ? $"第 {first}–{last} 集" : $"第 {first} 集";
        var at = Decimal(row, "at") ?? Decimal(row, "from");
        return new(id.Value, titles[0], titles.Skip(1).FirstOrDefault() ?? "", episode,
            at is >= 0 and <= 86400 ? (int)at.Value : null, score.Value);
    }
}
