using System.Text.Json.Serialization;

namespace Kazumi.Core;

public sealed partial class Entry
{
    private int catalogStart = 1;
    public int CatalogStart
    {
        get => catalogStart;
        set => catalogStart = value is >= 1 and <= 100000 ? value : 1;
    }

    [JsonIgnore(Condition = JsonIgnoreCondition.WhenWritingNull)]
    public string? MatchedTitle { get; set; }

    // A previous metadata request may finish after the user changes or removes a match.
    public bool ApplyCatalogMetadata(Show fresh)
    {
        if (fresh.Id <= 0 || fresh.Id != Show.Id) return false;
        Show = Private && !string.IsNullOrEmpty(MatchedTitle) ? fresh with { Title = MatchedTitle } : fresh;
        return true;
    }
}

public sealed partial class Library
{
    public bool RenamePersonal(Entry local, string title)
    {
        title = title.Trim();
        if (!local.Private || !Entries.Contains(local) || title.Length is 0 or > 180 || title.Any(char.IsControl)) return false;
        if (local.Personal != null) local.MatchedTitle = title;
        local.Show = local.Show with { Title = title };
        Store(local);
        return true;
    }

    public bool AdjustMatch(Entry local, int first)
    {
        if (!local.Private || local.Personal == null || !Entries.Contains(local) || first is < 1 or > 100000) return false;
        local.CatalogStart = first;
        Store(local);
        return true;
    }

    public bool Unmatch(Entry local)
    {
        if (local.Personal is not { Id: < 0 } personal || !Entries.Contains(local)) return false;
        local.Show = personal;
        local.Personal = null;
        local.MatchedTitle = null;
        local.CatalogStart = 1;
        Store(local);
        return true;
    }

    public void SavePersonalEdit(Entry local, Func<bool> edit, Action<Library> save)
    {
        var before = (local.Show, local.Personal, local.MatchedTitle, local.CatalogStart, local.Modified);
        var order = Entries.ToArray();
        try
        {
            if (!edit()) throw new InvalidDataException("本地作品或匹配信息已变化，请核对后重试。");
            save(this);
        }
        catch
        {
            (local.Show, local.Personal, local.MatchedTitle, local.CatalogStart, local.Modified) = before;
            Entries.Clear();
            Entries.AddRange(order);
            throw;
        }
    }
}
