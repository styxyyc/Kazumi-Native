using System.Text.Json.Serialization;

namespace Kazumi.Core;

public sealed partial class Entry
{
    public List<string> Groups { get; set => field = value ?? []; } = [];
    [JsonIgnore] public bool KeepInLibrary => Favorite || Following || Groups.Count > 0 || IntroSeconds > 0 || OutroSeconds > 0 || Items.Count != 0 || Watched.HasValue;
}

public sealed partial class Library
{
    public List<string> Groups { get; set => field = value ?? []; } = [];
    public HomeLayout Layout { get; set => field = value ?? new(); } = new();
    public List<WeeklyReminder> Reminders { get; set => field = value ?? []; } = [];

    public static bool ValidGroup(string? name) => !string.IsNullOrWhiteSpace(name) && name.Length <= 180 && !name.Any(char.IsControl);

    public void NormalizeLayout()
    {
        Layout.Normalize();
        Reminders = Reminders.Where(r => r is { Valid: true }).DistinctBy(r => r.Subject).ToList();
        static List<string> Normalize(List<string> names) =>
            names.Where(ValidGroup).Select(n => n.Trim()).Distinct().ToList();
        foreach (var entry in Entries) entry.Groups = Normalize(entry.Groups);
        Groups = Normalize(Groups).Concat(Entries.SelectMany(e => e.Groups)).Distinct().ToList();
    }

    public void CreateGroup(string title)
    {
        string name = title.Trim();
        if (!ValidGroup(name)) throw new InvalidDataException("请输入 1 至 180 个字符的片单名。");
        if (Groups.Contains(name)) throw new InvalidDataException("已有同名片单。");
        Groups.Add(name);
    }

    public void ChangeGroup(string original, string? title)
    {
        int index = Groups.IndexOf(original);
        if (index < 0) throw new InvalidDataException("片单不存在。");
        string? name = title?.Trim();
        if (name == original) return;
        if (name != null && (!ValidGroup(name) || Groups.Contains(name)))
            throw new InvalidDataException("请使用未重复的片单名，最多 180 个字符。");
        if (name == null) Groups.RemoveAt(index);
        else Groups[index] = name;
        foreach (var entry in Entries)
        {
            int member = entry.Groups.IndexOf(original);
            if (member < 0) continue;
            if (name == null) entry.Groups.RemoveAt(member);
            else entry.Groups[member] = name;
            entry.Modified = DateTimeOffset.UtcNow;
        }
        Entries.RemoveAll(e => !e.KeepInLibrary);
    }

    public void ToggleGroup(Entry entry, string name)
    {
        if (!Groups.Contains(name)) throw new InvalidDataException("片单不存在。");
        if (!entry.Groups.Remove(name)) entry.Groups.Add(name);
        Store(entry);
    }
}

public sealed record WeeklyReminder(int Subject, string Title, int Weekday, int Hour, int Minute)
{
    public static readonly string[] Days = ["周一", "周二", "周三", "周四", "周五", "周六", "周日"];
    public DateOnly? LastShown { get; set; }
    public DateTime Created { get; set; } = DateTime.Now;
    [JsonIgnore] public bool Valid => Subject > 0 && !string.IsNullOrWhiteSpace(Title) &&
        Weekday is >= 1 and <= 7 && Hour is >= 0 and < 24 && Minute is >= 0 and < 60;
    [JsonIgnore] public string Label => Valid ? $"{Days[Weekday - 1]} {Hour:00}:{Minute:00}" : "";

    public bool Due(DateTime now)
    {
        if (!Valid || (int)now.DayOfWeek != Weekday % 7 || LastShown >= DateOnly.FromDateTime(now)) return false;
        var when = now.Date.AddHours(Hour).AddMinutes(Minute);
        return when >= Created.AddSeconds(-60) && when <= now;
    }
}
