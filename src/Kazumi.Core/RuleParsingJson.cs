using System.Text.Json;
using System.Text.RegularExpressions;

namespace Kazumi.Core;

public sealed partial class RuleClient
{
    // Only property names, quoted property keys, nonnegative array offsets and [*].
    private sealed class JsonPath
    {
        private readonly record struct Step(string? Name = null, int Index = -1);
        private readonly List<Step> steps = [];

        public JsonPath(string path)
        {
            static InvalidDataException BadPath() => new("JSONPath 仅支持属性、引号键、数组下标和 [*]。");
            if (path.Length is 0 or > 512 || path[0] != '$') throw BadPath();
            int i = 1;
            while (i < path.Length)
            {
                if (steps.Count >= 48) throw BadPath();
                if (path[i] == '.')
                {
                    int begin = ++i;
                    while (i < path.Length && (char.IsLetterOrDigit(path[i]) || "_-$".Contains(path[i]))) i++;
                    if (i == begin) throw BadPath();
                    steps.Add(new(path[begin..i]));
                    continue;
                }
                if (path[i++] != '[' || i >= path.Length) throw BadPath();
                if (path[i] is '\'' or '"')
                {
                    char quote = path[i++];
                    var key = new System.Text.StringBuilder();
                    while (i < path.Length && path[i] != quote)
                    {
                        if (path[i] == '\\' && ++i >= path.Length) throw BadPath();
                        key.Append(path[i++]);
                    }
                    if (++i >= path.Length || path[i++] != ']') throw BadPath();
                    steps.Add(new(key.ToString()));
                }
                else
                {
                    var end = path.IndexOf(']', i);
                    if (end < 0) throw BadPath();
                    var token = path[i..end].Trim();
                    if (token == "*") steps.Add(new(null, -1));
                    else if (token.All(char.IsAsciiDigit) && int.TryParse(token, out int n)) steps.Add(new(null, n));
                    else throw BadPath();
                    i = end + 1;
                }
            }
        }

        private static IEnumerable<JsonElement> Apply(JsonElement node, Step step)
        {
            if (step.Name != null)
            {
                if (node.ValueKind == JsonValueKind.Object && node.TryGetProperty(step.Name, out var v)) yield return v;
            }
            else if (step.Index >= 0)
            {
                if (node.ValueKind == JsonValueKind.Array && step.Index < node.GetArrayLength()) yield return node[step.Index];
            }
            else if (node.ValueKind == JsonValueKind.Array)
            {
                foreach (var item in node.EnumerateArray()) yield return item;
            }
            else if (node.ValueKind == JsonValueKind.Object)
            {
                foreach (var item in node.EnumerateObject().Take(5000).OrderBy(p => p.Name, StringComparer.Ordinal))
                    yield return item.Value;
            }
        }

        private IEnumerable<JsonElement> Values(JsonElement root)
        {
            IEnumerable<JsonElement> nodes = [root];
            foreach (var step in steps) nodes = nodes.SelectMany(x => Apply(x, step)).Take(5000);
            return nodes;
        }

        public string Read(JsonElement root) => Scalar(Values(root).FirstOrDefault()).Trim();

        public IEnumerable<JsonElement> List(JsonElement root, int count)
        {
            foreach (var item in Values(root))
            {
                if (item.ValueKind == JsonValueKind.Array && (steps.Count == 0 || steps[^1] != new Step(null, -1)))
                {
                    foreach (var child in item.EnumerateArray())
                    {
                        yield return child;
                        if (--count == 0) yield break;
                    }
                }
                else
                {
                    yield return item;
                    if (--count == 0) yield break;
                }
            }
        }
    }

    private void RegisterPath(JsonElement obj, string key, string fallback = "", bool optional = false)
    {
        var value = Text(obj, key, fallback);
        if (value.Length > 0 || !optional) paths[key] = new(value);
    }

    private void RegisterChapter()
    {
        foreach (var pair in Properties(Field(chapter, "variables")))
        {
            if (!Regex.IsMatch(pair.Name, @"\A[a-zA-Z_][a-zA-Z_0-9]{0,63}\z", RegexOptions.NonBacktracking))
                throw new InvalidDataException("无效的分集变量。");
            paths["@" + pair.Name] = new JsonPath(Scalar(pair.Value));
        }
        var pageConfig = Field(chapter, "episodePage");
        var page = Text(pageConfig, "url");
        if (page.Length > 0)
        {
            RegisterEndpoint(page, relative: true);
            var query = Field(pageConfig, "query");
            foreach (var _ in Properties(query)) { }
            foreach (Match token in Tokens.Matches(page + "\n" + query))
            {
                if (token.Value is not ("@source" or "@episodeUrl" or "@roadIndex" or "@roadNumber" or "@episodeIndex" or "@episodeNumber")
                    && !paths.ContainsKey(token.Value))
                    throw new InvalidDataException("播放页模板使用了未定义的变量。");
            }
        }
        switch (Text(chapter, "format").ToLowerInvariant())
        {
            case "delimited":
                RegisterPath(chapter, "roadEpisodesPath");
                RegisterPath(chapter, "roadNamesPath", optional: true);
                var separators = new[] { Text(chapter, "roadSeparator", "$$$"), Text(chapter, "episodeSeparator", "#"), Text(chapter, "fieldSeparator", "$") };
                if (separators.Distinct().Count() != 3 || separators.Any(x => x.Length is 0 or > 32))
                    throw new InvalidDataException("线路、剧集、字段的分隔符不能重复或为空。");
                break;
            case "nested":
            case "":
                RegisterPath(chapter, "roadsPath", "$.data.roads[*]", true);
                RegisterPath(chapter, "roadNamePath", "$.name", true);
                RegisterPath(chapter, "episodesPath", "$.episodes[*]");
                RegisterPath(chapter, "episodeNamePath", "$.name");
                RegisterPath(chapter, "episodeUrlPath", "$.url", page.Length != 0);
                break;
            default: throw new InvalidDataException("不支持此分集格式。");
        }
    }

    private IEnumerable<MatchResult> JsonSearch(string response, CancellationToken ct)
    {
        using var json = JsonDocument.Parse(response);
        var template = Text(search, "sourceTemplate");
        foreach (var node in paths["listPath"].List(json.RootElement, MaxResults))
        {
            ct.ThrowIfCancellationRequested();
            var title = paths["namePath"].Read(node);
            var key = paths["sourcePath"].Read(node);
            if (key.Length is 0 or > 8192) continue;
            if (template.Length > 0) key = Expand(template, new Dictionary<string, string> { ["source"] = key }, true);
            yield return new(Short(title), key);
        }
    }

    private IEnumerable<SourceLine> JsonRoads(string response, string key, CancellationToken ct)
    {
        using var json = JsonDocument.Parse(response);
        var root = json.RootElement;
        var page = Field(chapter, "episodePage");
        var template = Text(page, "url");
        Dictionary<string, string> vars = new() { ["source"] = key };
        foreach (var (name, path) in paths.Where(pair => pair.Key.StartsWith('@')))
        {
            var value = path.Read(root);
            if (value.Length is 0 or > 8192) throw new InvalidDataException("缺少有效的分集变量 " + name);
            vars[name[1..]] = value;
        }

        int budget = 4 * 1024 * 1024;
        foreach (var (roadIndex, road) in ReadRoads(root).Index())
        {
            ct.ThrowIfCancellationRequested();
            var episodes = new List<SourceEpisode>();
            HashSet<string> urls = new(StringComparer.Ordinal);
            vars["roadIndex"] = roadIndex.ToString();
            vars["roadNumber"] = (roadIndex + 1).ToString();
            foreach (var (index, title, raw) in road.Items)
            {
                ct.ThrowIfCancellationRequested();
                if (raw.Length > 16384) continue;
                string url;
                if (template.Length > 0)
                {
                    vars["episodeIndex"] = index.ToString();
                    vars["episodeNumber"] = (index + 1).ToString();
                    vars["episodeUrl"] = raw;
                    url = Address(template, Field(page, "query"), vars);
                }
                else
                {
                    if (Resolve(raw) is not { } media) continue;
                    url = media.AbsoluteUri;
                }
                if ((budget -= url.Length + title.Length) < 0) throw new InvalidDataException("分集结果过大。");
                if (urls.Add(url)) episodes.Add(Episode(title, url, index));
            }
            if (episodes.Count > 0)
                yield return new(road.Name.Length == 0 ? $"线路 {roadIndex + 1}" : Short(road.Name, 128), episodes);
        }
    }

    private sealed record Road(string Name, IEnumerable<(int Index, string Title, string Raw)> Items);

    private IEnumerable<Road> ReadRoads(JsonElement root)
    {
        if (paths.TryGetValue("roadEpisodesPath", out var delimited))
        {
            var roadSep = Text(chapter, "roadSeparator", "$$$");
            var epSep = Text(chapter, "episodeSeparator", "#");
            var fieldSep = Text(chapter, "fieldSeparator", "$");
            var names = paths.GetValueOrDefault("roadNamesPath")?.Read(root).Split(roadSep, MaxRoads + 1) ?? [];
            var values = delimited.Read(root).Split(roadSep, MaxRoads + 1);
            for (int i = 0; i < Math.Min(MaxRoads, values.Length); i++)
                yield return new(i < names.Length ? names[i].Trim() : "", Split(values[i]));

            IEnumerable<(int, string, string)> Split(string raw)
            {
                foreach (var (i, entry) in raw.Split(epSep, MaxEpisodes + 1).Take(MaxEpisodes).Index())
                {
                    var split = entry.IndexOf(fieldSep, StringComparison.Ordinal);
                    if (split >= 0) yield return (i, entry[..split].Trim(), entry[(split + fieldSep.Length)..].Trim());
                }
            }
        }
        else
        {
            var rows = paths.GetValueOrDefault("roadsPath")?.List(root, MaxRoads) ?? [root];
            foreach (var row in rows)
            {
                var items = paths["episodesPath"].List(row, MaxEpisodes)
                    .Select((ep, i) => (i, paths["episodeNamePath"].Read(ep), paths.GetValueOrDefault("episodeUrlPath")?.Read(ep) ?? ""));
                yield return new(paths.GetValueOrDefault("roadNamePath")?.Read(row) ?? "", items);
            }
        }
    }
}
