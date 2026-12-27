using System.Text;
using System.Text.Encodings.Web;
using System.Text.Json;
using System.Text.RegularExpressions;

namespace Kazumi.Core;

public sealed class InstalledRule
{
    public string Name { get; set; } = "";
    public string Json { get; set; } = "";
    public bool Enabled { get; set; }
    public string? Previous { get; set; }
    public string? Repository { get; set; }
    public string? PreviousRepository { get; set; }
}

/// <summary>All writes are explicit. A provider keeps its position when updated or restored.</summary>
public sealed class RuleBook
{
    public List<InstalledRule> Items { get; set; } = [];
    public string Repository { get; set; } = RuleBookRepository.Default;
    public InstalledRule? Find(string name) =>
        Items.FirstOrDefault(r => r.Name.Equals(name, StringComparison.OrdinalIgnoreCase));

    public bool Move(InstalledRule item, int delta)
    {
        int i = Items.IndexOf(item);
        if (i < 0 || delta is not (-1 or 1) || i + delta < 0 || i + delta >= Items.Count) return false;
        (Items[i], Items[i + delta]) = (Items[i + delta], Items[i]);
        return true;
    }

    public InstalledRule Install(RuleDraft incoming, string? repository = null)
    {
        var current = Find(incoming.Name);
        if (current == null)
        {
            current = new InstalledRule { Name = incoming.Name };
            Items.Add(current);
        }
        else
        {
            if (current.Json == incoming.Json) return current;
            var before = RuleDraft.TryRead(current.Json);
            current.Previous = current.Json;
            current.PreviousRepository = current.Repository;
            // Only an upgrade from the original repository may inherit consent for the same hosts.
            current.Enabled &= incoming.CanEnable && before != null && before.CanEnable
                && repository != null && current.Repository == repository
                && incoming.Targets == before.Targets && incoming.Name == before.Name
                && incoming.Web == before.Web && new RuleVersion(incoming.Name, incoming.Version).IsNewerThan(before.Version);
        }
        current.Json = incoming.Json;
        current.Name = incoming.Name;
        current.Repository = repository;
        return current;
    }

    public void Restore(InstalledRule item)
    {
        if (!Items.Contains(item) || item.Previous is null) throw new InvalidDataException("没有可恢复的版本。");
        var prior = RuleDraft.Read(item.Previous);
        if (!prior.Name.Equals(item.Name, StringComparison.OrdinalIgnoreCase))
            throw new InvalidDataException("旧版本与当前规则名称不一致。");
        (item.Previous, item.Json) = (item.Json, item.Previous);
        (item.PreviousRepository, item.Repository) = (item.Repository, item.PreviousRepository);
        item.Name = prior.Name;
        item.Enabled = false;
    }

    public void SetEnabled(InstalledRule item, bool enabled)
    {
        if (!Items.Contains(item)) throw new InvalidDataException("请重新打开规则列表。");
        if (enabled && !RuleDraft.Read(item.Json).CanEnable)
            throw new InvalidDataException("这条规则只能离线查看和调试。");
        item.Enabled = enabled;
    }
}

public sealed class RuleDraft
{
    public const int MaxInputBytes = 2 * 1024 * 1024;
    public static readonly JsonSerializerOptions Format = new()
    {
        Encoder = JavaScriptEncoder.UnsafeRelaxedJsonEscaping, WriteIndented = true
    };
    private static readonly UTF8Encoding Utf8 = new(false, true);
    public string Name { get; }
    public string Version { get; }
    public string Json { get; }
    public string Targets { get; }
    public bool CanEnable { get; }
    public bool Web { get; }
    public string ShareLink => "kazumi://" + Convert.ToBase64String(Utf8.GetBytes(Json));

    private RuleDraft(JsonElement root)
    {
        if (root.ValueKind != JsonValueKind.Object) throw new InvalidDataException("规则需为单个 JSON 对象。");
        Json = root.GetRawText();
        var client = new RuleClient(Json);
        Name = client.Name;
        Version = client.Version;
        Web = client.UseWebView;
        // Use the engine's validated request origins, including nested API and Referer targets.
        Targets = string.Join("、", client.Targets);
        CanEnable = client.CanExecute;
    }

    public static RuleDraft? TryRead(string input)
    {
        try { return Read(input); }
        catch (InvalidDataException) { return null; }
    }

    public static RuleDraft Read(string input)
    {
        try
        {
            if (input == null || Encoding.UTF8.GetByteCount(input) > MaxInputBytes)
                throw new InvalidDataException("规则文件过大或内容为空。");
            using var doc = JsonDocument.Parse(input, new JsonDocumentOptions { MaxDepth = 32 });
            return new RuleDraft(doc.RootElement);
        }
        catch (Exception ex) when (ex is JsonException or InvalidOperationException or KeyNotFoundException or FormatException or ArgumentException or OverflowException)
        { throw new InvalidDataException("规则格式无效，请检查字段、域名和 JSON 语法。", ex); }
    }

    public static List<RuleDraft> Import(IEnumerable<string> inputs)
    {
        var entries = new Dictionary<string, RuleDraft>(StringComparer.OrdinalIgnoreCase);
        int size = 0, count = 0;
        void Add(string text)
        {
            if (++count > 200) throw new InvalidDataException("每次最多导入 200 条规则。");
            var rule = Read(text);
            if (entries.TryGetValue(rule.Name, out var previous))
            {
                if (!JsonElement.DeepEquals(JsonSerializer.Deserialize<JsonElement>(previous.Json), JsonSerializer.Deserialize<JsonElement>(rule.Json)))
                    throw new InvalidDataException($"多条规则名为「{rule.Name}」且内容不同，请分开导入。");
                return;
            }
            entries.Add(rule.Name, rule);
        }
        try
        {
            foreach (string source in inputs)
            {
                var input = source.Trim().TrimStart('\uFEFF').Trim();
                if ((size += Encoding.UTF8.GetByteCount(source)) > MaxInputBytes)
                    throw new InvalidDataException("每批规则合计不能超过 2 MiB。");
                if (input.StartsWith('{')) Add(input);
                else if (input.StartsWith('['))
                {
                    using var doc = JsonDocument.Parse(input, new JsonDocumentOptions { MaxDepth = 32 });
                    foreach (var row in doc.RootElement.EnumerateArray()) Add(row.GetRawText());
                }
                else
                {
                    var links = Regex.Split(input, @"kazumi:(?://)?", RegexOptions.IgnoreCase | RegexOptions.CultureInvariant);
                    if (links.Length == 1) throw new InvalidDataException("请提供 JSON 或 kazumi:// 分享链接。");
                    foreach (string segment in links.Skip(1))
                    {
                        var code = Uri.UnescapeDataString(segment.Trim()).Replace('-', '+').Replace('_', '/');
                        code = string.Concat(code.Where(c => !char.IsWhiteSpace(c)));
                        code = code.PadRight((code.Length + 3) / 4 * 4, '=');
                        Add(Utf8.GetString(Convert.FromBase64String(code)));
                    }
                }
            }
        }
        catch (Exception e) when (e is JsonException or ArgumentException or FormatException or InvalidOperationException)
        { throw new InvalidDataException("规则 JSON 或分享链接无效。", e); }
        if (entries.Count == 0) throw new InvalidDataException("没有找到可导入的规则。");
        return [.. entries.Values];
    }
}
