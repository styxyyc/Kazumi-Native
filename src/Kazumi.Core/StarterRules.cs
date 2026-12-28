namespace Kazumi.Core;

// Vendored declarative JSON, never code. Loading the catalogue does not grant consent.
public sealed record StarterRule(RuleDraft Draft, string Repository)
{
    private const string Community = "https://raw.githubusercontent.com/JHeyzo/KazumiRules/main/";
    private static readonly Lazy<IReadOnlyList<StarterRule>> Bundled = new(() =>
        [Read("guangsu", "1.2", "api.guangsuapi.com", Community),
         Read("mdzy", "1.1", "www.mdzyapi.com", Community),
         Read("lzizy", "1.0.2", "lzizy.net", RuleBookRepository.Default)]);

    public static IReadOnlyList<StarterRule> All => Bundled.Value;

    private static StarterRule Read(string name, string version, string domain, string origin)
    {
        using var data = typeof(StarterRule).Assembly.GetManifestResourceStream($"Kazumi.Core.Rules.{name}.json")
            ?? throw new InvalidDataException("直连规则缺失，请重新安装。");
        using var reader = new StreamReader(data);
        var draft = RuleDraft.Read(reader.ReadToEnd());
        if (draft.Name != name || draft.Version != version || draft.Targets != domain || draft.Web || !draft.CanEnable)
            throw new InvalidDataException("直连规则的站点或版本不匹配。");
        return new(draft, origin);
    }

    public bool AddTo(RuleBook book)
    {
        // Preserve disabled entries, credentials, user edits and newer versions, even on bulk add.
        if (book.Find(Draft.Name) != null) return false;
        book.SetEnabled(book.Install(Draft, Repository), true);
        return true;
    }
}
