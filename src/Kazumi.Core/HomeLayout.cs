using System.Globalization;
using System.Text;
using System.Text.Json.Serialization;

namespace Kazumi.Core;

public enum ShelfKind { Featured, Continue, Recent, Today, Following, Season, Recommended, Local, Popular, Favorites, Ranking }
public sealed record Highlight(Show Show, string Caption);

public sealed class HomeLayout
{
    public static ShelfKind[] Standard => Enum.GetValues<ShelfKind>();
    public List<ShelfKind> Order { get; set; } = [.. Standard];
    public HashSet<ShelfKind> Hidden { get; set; } = [];
    public int Batch { get; set; }
    [JsonIgnore] public IEnumerable<ShelfKind> Visible => Order.Where(s => !Hidden.Contains(s));

    public void Normalize()
    {
        Order = (Order ?? []).Concat(Standard).Where(Enum.IsDefined).Distinct().ToList();
        Hidden = (Hidden ?? []).Where(Enum.IsDefined).ToHashSet();
        Batch = Math.Max(0, Batch);
    }

    public void Move(ShelfKind shelf, int index)
    {
        if (index < 0 || index >= Order.Count || !Order.Remove(shelf)) return;
        Order.Insert(index, shelf);
    }

    public void ChangeBatch() => Batch = Batch is < 0 or int.MaxValue ? 0 : Batch + 1;

    public List<Show> Spotlight(params IReadOnlyList<Show>[] charts)
    {
        var list = new List<Show>();
        HashSet<int> seen = [];
        for (int i = 0; i < charts.Select(x => x.Count).DefaultIfEmpty().Max(); i++)
            foreach (var chart in charts)
                if (i < chart.Count && !string.IsNullOrWhiteSpace(chart[i].Image) && seen.Add(chart[i].Id)) list.Add(chart[i]);
        return Rotate(list).Take(6).ToList();
    }

    public static List<Show> TopRated(IEnumerable<Show> popular, IEnumerable<Show> season) =>
        popular.Concat(season).Where(s => s.Rating > 0 && s.Votes >= 10).DistinctBy(s => s.Id)
            .OrderByDescending(s => s.Rating).ThenByDescending(s => s.Votes).Take(20).ToList();

    public List<Show> Preview(IEnumerable<Show> items, IReadOnlySet<int> seen)
    {
        var all = items.DistinctBy(s => s.Id).ToList();
        var first = all.Where(s => !seen.Contains(s.Id)).ToList();
        return first.Count < 2 ? Rotate(all).ToList() :
            Rotate(first).Concat(Rotate(all.Where(s => seen.Contains(s.Id)).ToList())).ToList();
    }

    private IEnumerable<Show> Rotate(List<Show> values)
    {
        if (values.Count <= 1) return values;
        int step = values.Count <= 6 ? 1 : Math.Min(6, values.Count / 2);
        int offset = (int)((long)Math.Max(0, Batch) * step % values.Count);
        return values.Skip(offset).Concat(values.Take(offset));
    }
}

public sealed partial class Library
{
    public List<Highlight> SuggestedShows(IEnumerable<Show> catalog)
    {
        static string Key(string text) => text.Trim().Normalize(NormalizationForm.FormKC).ToLowerInvariant();
        HashSet<string> common = ["tv","ova","ona","web","日本","动画","动画片","日本动画","日本动漫","剧场版",
            "tv动画","短片","动漫","电影","连载中","系列","中国","国创"];
        IEnumerable<string> Tags(Show show) => (show.Tags ?? []).Where(t => !string.IsNullOrWhiteSpace(t))
            .Select(Key).Where(t => t.Length >= 2 && !common.Contains(t) && !t.Any(char.IsDigit)).Distinct();
        var blocked = Entries.Select(e => e.Show.Id).ToHashSet();
        var liked = Entries.Where(e => e.Favorite && !e.Private && e.Status != WatchStatus.Dropped).Select(e => e.Show).ToList();
        if (liked.Count == 0) return [];
        var studios = liked.Where(s => !string.IsNullOrWhiteSpace(s.Studio)).CountBy(s => Key(s.Studio)).ToDictionary();
        var interests = liked.SelectMany(Tags).CountBy(t => t).ToDictionary();
        var scores = new List<(int Score, Highlight Item)>();
        foreach (var candidate in catalog.Where(s => s.Id > 0 && !blocked.Contains(s.Id)).DistinctBy(s => s.Id))
        {
            int studio = studios.GetValueOrDefault(Key(candidate.Studio ?? ""));
            var tags = Tags(candidate).Where(interests.ContainsKey).OrderByDescending(t => interests[t]).ThenBy(t => t).Take(4).ToList();
            if (studio == 0 && tags.Count == 0) continue;
            int points = tags.Sum(t => 3 + Math.Min(4, interests[t])) + (studio > 0 ? 6 + Math.Min(3, studio) : 0);
            scores.Add((points, new(candidate, studio > 0 ? $"{candidate.Studio} 制作" : string.Join(" · ", tags.Take(2)))));
        }
        return scores.OrderByDescending(x => x.Score).ThenByDescending(x => x.Item.Show.Rating)
            .ThenBy(x => x.Item.Show.Id).Select(x => x.Item).Take(18).ToList();
    }

    public List<Highlight> RecentBroadcasts(IReadOnlyDictionary<int, List<CatalogEpisode>> directories, DateOnly today)
    {
        var aired = new List<(DateOnly Day, Highlight Item)>();
        foreach (var item in Entries.Where(x => x.LibraryId > 0 && x.Status == WatchStatus.Watching))
        {
            if (!directories.TryGetValue(item.Show.Id, out var episodes)) continue;
            var completed = item.Items.Where(e => e.Finished).Select(e => e.Number).ToHashSet();
            DateOnly day = today.AddDays(-13);
            CatalogEpisode? last = null;
            foreach (var row in episodes)
            {
                if (row.Number <= 0 || completed.Contains(row.Number) ||
                    !DateOnly.TryParseExact(row.AirDate, "yyyy-MM-dd", CultureInfo.InvariantCulture, DateTimeStyles.None, out var date)
                    || date < day || date > today || date == day && last?.Number >= row.Number) continue;
                day = date;
                last = row;
            }
            if (last != null)
                aired.Add((day, new(item.Show, (day == today ? "今日" : $"{day.Month}月{day.Day}日") + $" · {last.Label}")));
        }
        return aired.OrderByDescending(v => v.Day).ThenBy(v => v.Item.Show.Id).Select(v => v.Item).ToList();
    }
}
