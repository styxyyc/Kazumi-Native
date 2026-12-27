namespace Kazumi.Core;

public sealed partial class Library
{
    public bool ShowEpisodeDescriptions { get; set; } = true;
}

public sealed partial class Entry
{
    // A manual mark is per episode. It does not imply the whole work is finished.
    public bool MarkWatched(int number, bool watched)
    {
        if (Show.Id == 0 || number is < 1 or > 100000) return false;
        var item = Find(number);
        if (watched)
        {
            if (item?.Finished == true) return false;
            if (item == null)
            {
                item = new(number, $"第 {number} 集", "");
                Items.Add(item);
                Items.Sort((a, b) => a.Number.CompareTo(b.Number));
            }
            Record(item, Math.Max(0, item.Duration), item.Duration, ended: true);
        }
        else
        {
            if (item == null || (!item.Finished && item.Position == 0 && item.Updated == null)) return false;
            item.Position = 0;
            item.Finished = false;
            item.Updated = null;
            if (!item.HasSource && item.Subtitle == null && item.ManualSubtitle == null && item.DanmakuCache == null &&
                item.DanmakuOffset == 0 && item.SubtitleDelayMs == 0) Items.Remove(item);

            var previous = Items.Where(x => x.Updated.HasValue).MaxBy(x => x.Updated);
            LastNumber = previous?.Number ?? 0;
            Watched = previous?.Updated;
            Modified = DateTimeOffset.UtcNow;
        }
        return true;
    }

    public int PreferredNumber(IReadOnlyList<CatalogEpisode> directory)
    {
        var preferred = Suggested;
        if (preferred == null) return directory.FirstOrDefault()?.Number ?? 1;
        // Manually completed rows may be the only entries bound in the library.
        if (preferred.Finished && !Private)
        {
            var seen = Items.Where(x => x.Finished).Select(x => x.Number).ToHashSet();
            var next = directory.FirstOrDefault(x => x.Number > preferred.Number && !seen.Contains(x.Number));
            if (next != null) return next.Number;
        }
        return preferred.Number;
    }
}
