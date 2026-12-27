using System.Globalization;

namespace Kazumi.Core;

public enum SearchOrder { Match, Heat, Rank, Score }

public sealed record SearchFilters(string Keyword = "", string? Tag = null, int? Year = null,
    SearchOrder Order = SearchOrder.Match, string? Group = null)
{
    public bool HasFilters => Tag != null || Year.HasValue || Order != SearchOrder.Match || Group != null;

    public List<Entry> MatchLocal(IEnumerable<Entry> entries)
    {
        var keyword = Keyword.Trim();
        string? year = Year?.ToString(CultureInfo.InvariantCulture);
        bool Contains(string? text) => text?.Contains(keyword, StringComparison.OrdinalIgnoreCase) == true;
        var filtered = entries.Where(e =>
            (year == null || e.Show.Date.StartsWith(year, StringComparison.Ordinal)) &&
            (Tag == null || e.Show.Tags?.Contains(Tag, StringComparer.OrdinalIgnoreCase) == true) &&
            (Group == null || e.Groups.Contains(Group, StringComparer.OrdinalIgnoreCase)) &&
            (keyword.Length == 0 || Contains(e.Show.Title) || Contains(e.Show.Original) || Contains(e.Personal?.Title)
             || e.Groups.Any(Contains) || e.Items.Any(ep => Contains(ep.Name) ||
                ep.Sources.Any(s => !s.Online && Contains(Path.GetFileName(s.Address))))));
        var ordered = Order switch
        {
            SearchOrder.Heat => filtered.OrderByDescending(e => e.Show.Votes),
            SearchOrder.Score => filtered.OrderByDescending(e => e.Show.Rating),
            SearchOrder.Rank => filtered.OrderBy(e => e.Show.Rank > 0 ? e.Show.Rank : int.MaxValue),
            _ => filtered.OrderByDescending(e => e.Show.Title.Equals(keyword, StringComparison.OrdinalIgnoreCase))
                .ThenByDescending(e => e.Show.Title.StartsWith(keyword, StringComparison.OrdinalIgnoreCase))
        };
        return ordered.ToList();
    }
}

public sealed partial class Library
{
    public List<string> RecentSearches { get; set => field = value ?? []; } = [];

    public void RememberSearch(string text)
    {
        text = text.Trim();
        if (text.Length is 0 or > 180 || text.Any(char.IsControl)) return;
        RecentSearches.RemoveAll(s => string.Equals(s, text, StringComparison.OrdinalIgnoreCase));
        RecentSearches.Insert(0, text);
        if (RecentSearches.Count > 12) RecentSearches.RemoveRange(12, RecentSearches.Count - 12);
    }
}
