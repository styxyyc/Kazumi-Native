using System.Text.RegularExpressions;

namespace Kazumi.Core;

public enum CacheArea { Artwork, Catalog, Search }
public readonly record struct CacheRemoval(int Removed, long Bytes, int Skipped);

/// <summary>Only the application's known, flat cache entries. No traversal of arbitrary child folders or links.</summary>
public sealed partial class CacheInventory
{
    [GeneratedRegex(@"\A(?:rules-index|public-titles|ranking|popular|calendar|(?:subject|persons|characters|related)-[0-9]+|episodes-[0-9]+-(?:[0-9]+|legacy)|season-(?:month-)?[0-9]{4}-[0-9]{1,2}|banner-[0-9]+)\.json\z", RegexOptions.CultureInvariant)]
    private static partial Regex MetadataName();
    [GeneratedRegex(@"\Asearch-[A-F0-9]{64}(?:-[A-F0-9]{64})?(?:-legacy)?\.json\z", RegexOptions.CultureInvariant)]
    private static partial Regex SearchName();

    public static bool Managed(CacheArea area, FileInfo file)
    {
        if (file.Attributes.HasFlag(FileAttributes.ReparsePoint)) return false;
        string name = file.Name;
        return area switch
        {
            CacheArea.Artwork => name.Length == 68 && name.EndsWith(".img", StringComparison.Ordinal) && name[..64].All(char.IsAsciiHexDigit),
            CacheArea.Catalog => MetadataName().IsMatch(name),
            CacheArea.Search => SearchName().IsMatch(name),
            _ => false
        };
    }

    private sealed record Item(CacheArea Area, string Name, long Length, DateTime Modified);
    private readonly string root;
    private readonly List<Item> items = [];
    private CacheInventory(string root) => this.root = Path.GetFullPath(root);
    private DirectoryInfo Folder(CacheArea area) => new(Path.Combine(root, area == CacheArea.Artwork ? "artwork" : "bangumi"));
    private static bool Safe(DirectoryInfo folder) => folder.Exists &&
        !folder.Attributes.HasFlag(FileAttributes.ReparsePoint) && folder.Parent != null &&
        !folder.Parent.Attributes.HasFlag(FileAttributes.ReparsePoint);

    public static CacheInventory Read(string root, CancellationToken ct = default)
    {
        var snapshot = new CacheInventory(root);
        foreach (var area in Enum.GetValues<CacheArea>())
        {
            var folder = snapshot.Folder(area);
            if (!Safe(folder)) continue;
            foreach (var file in folder.EnumerateFiles())
            {
                ct.ThrowIfCancellationRequested();
                if (Managed(area, file))
                    snapshot.items.Add(new(area, file.Name, file.Length, file.LastWriteTimeUtc));
            }
        }
        return snapshot;
    }

    public (int Count, long Bytes) Size(CacheArea? area = null)
    {
        var matches = items.Where(x => !area.HasValue || x.Area == area);
        return (matches.Count(), matches.Sum(x => x.Length));
    }

    public CacheRemoval Clear(CacheArea? area, CancellationToken ct = default)
    {
        int skipped = 0, count = 0;
        long bytes = 0;
        foreach (var record in items)
        {
            ct.ThrowIfCancellationRequested();
            if (area.HasValue && area != record.Area) continue;
            try
            {
                var folder = Folder(record.Area);
                var file = new FileInfo(Path.Combine(folder.FullName, record.Name));
                if (!Safe(folder) || !file.Exists || !Managed(record.Area, file) ||
                    file.Length != record.Length || file.LastWriteTimeUtc != record.Modified)
                { skipped++; continue; }
                file.Delete();
                count++;
                bytes += record.Length;
            }
            catch (Exception e) when (e is UnauthorizedAccessException or IOException) { skipped++; }
        }
        return new(count, bytes, skipped);
    }
}
