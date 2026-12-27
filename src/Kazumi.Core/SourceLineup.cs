using System.Text;
using System.Text.RegularExpressions;

namespace Kazumi.Core;

public sealed record LineItem(int Index, SourceEpisode Source, int? Label, bool Special);
public sealed record SourceMapping(int Number, LineItem Item);
public sealed record RuleHit(RuleClient Client, MatchResult Match);
public sealed record ResolvedLine(RuleHit Hit, SourceLineup Line, IReadOnlyList<SourceMapping> Map)
{
    public List<Episode> Episodes(bool automatic = false)
    {
        var rule = Hit.Client;
        var result = new List<Episode>();
        foreach (var (number, item) in Map)
        {
            var label = item.Label;
            var link = new RuleBinding(rule.Name, rule.Host, Hit.Match.Key, Line.Name, label,
                item.Source.Title, rule.UseWebView, (label ?? item.Index + 1) - number, !Line.IsUnique(item));
            var ep = new Episode(number, item.Source.Title, "");
            ep.Add(new(item.Source.Url, rule.Name, link) { AutoMatched = automatic }, true);
            result.Add(ep);
        }
        return result;
    }
}

/// <summary>One numbering policy per provider line. Positional guesses are never used for automatic playback.</summary>
public sealed partial class SourceLineup
{
    [GeneratedRegex(@"预告|預告|特典|花絮|片花|番外|先导|先導|总集篇|總集篇|制作幕后|(?:^|\W)(?:SP|PV|OP|ED|OVA|OAD|TRAILER|PREVIEW)(?:\W|\d|$)", RegexOptions.IgnoreCase | RegexOptions.CultureInvariant)]
    private static partial Regex SpecialLabel();

    [GeneratedRegex(@"^(?:(?:第\s*|EP(?:ISODE)?[ ._-]*|E)\s*)?0*(?<n>[0-9]{1,5})(?:\s*[集话話回]|$|[ \-:：_](?!\d))", RegexOptions.IgnoreCase | RegexOptions.CultureInvariant)]
    private static partial Regex NumberLabel();

    public string Name { get; }
    public IReadOnlyList<LineItem> Items { get; }
    private readonly Dictionary<int, LineItem> unique;
    public bool OrderOnly { get; }
    public SourceLineup(SourceLine line)
    {
        Name = line.Title;
        Items = line.Episodes.Select((source, i) =>
        {
            var label = source.Title.Normalize(NormalizationForm.FormKC).Trim();
            bool special = SpecialLabel().IsMatch(label);
            int? number = null;
            if (!special && !source.Inferred && int.TryParse(NumberLabel().Match(label).Groups["n"].Value, out int n)
                && n is > 0 and <= 99999) number = n;
            return new LineItem(i, source, number, special);
        }).ToList();
        OrderOnly = Items.All(i => i.Label == null && !i.Special);
        unique = Items.Where(i => i.Label.HasValue).GroupBy(x => x.Label!.Value)
            .Where(g => g.Count() == 1).ToDictionary(g => g.Key, g => g.Single());
    }

    public bool IsUnique(LineItem item) => item.Label is int n && unique.GetValueOrDefault(n) == item;
    public LineItem? Find(int number) => unique.GetValueOrDefault(number);

    public List<SourceMapping> Select(LineItem anchor, int number, bool single)
    {
        if (number is < 1 or > 99999 || !Items.Contains(anchor))
            throw new InvalidDataException("请选择本线路的剧集，并填写有效的目标集号。");
        if (single || (!OrderOnly && !IsUnique(anchor))) return [new(number, anchor)];
        int offset = (anchor.Label ?? anchor.Index + 1) - number;
        return Items.Where(x => OrderOnly || IsUnique(x))
            .Select(x => new SourceMapping((x.Label ?? x.Index + 1) - offset, x))
            .Where(x => x.Number is > 0 and <= 99999).OrderBy(x => x.Number).ToList();
    }

    public static PlaySource? Restore(PlaySource saved, IEnumerable<SourceLine> lines, int target)
    {
        if (saved.Rule is not { } rule) return null;
        var named = lines.Where(l => l.Title == rule.Line).Take(2).ToList();
        if (named.Count != 1) return null;
        var current = new SourceLineup(named.Single());
        LineItem? found = null;
        if (rule.Manual)
        {
            var exact = current.Items.Where(i => i.Source.Title == rule.Label).Take(2).ToList();
            if (exact.Count == 1 && exact[0].Index + 1 == target + rule.Offset && rule.Number == null)
                found = exact[0];
            else if (exact.Count == 1 && rule.Number != null && exact[0].Label == rule.Number) found = exact[0];
        }
        else if (rule.Number == target + rule.Offset) found = current.Find(target + rule.Offset);
        return found == null ? null : saved with { Address = found.Source.Url };
    }

    public static MatchResult? UniqueMatch(Show show, IEnumerable<MatchResult> candidates)
    {
        if (show.Id <= 0) return null;
        static string Key(string s) => string.Concat(s.Normalize(NormalizationForm.FormKC)
            .Where(c => !char.IsWhiteSpace(c))).ToUpperInvariant();
        var names = new HashSet<string> { Key(show.Title), Key(show.Original) };
        names.Remove("");
        var exact = candidates.Where(x => names.Contains(Key(x.Title))).DistinctBy(x => x.Key).Take(2).ToList();
        return exact.Count == 1 ? exact.Single() : null;
    }
}
