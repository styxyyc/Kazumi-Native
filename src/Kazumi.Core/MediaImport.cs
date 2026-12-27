using System.Globalization;
using System.Text.RegularExpressions;

namespace Kazumi.Core;

public sealed record ImportItem(string Path, int Number, string Name, string? Subtitle = null)
{
    public IReadOnlyList<string> SubtitleOptions { get; init; } = Subtitle == null ? [] : [Subtitle];
    // Number is the legacy best-effort placement. Review must see the original hints, including duplicates.
    public int OriginalNumber { get; init; } = Number;
    public int? Season { get; init; }
    public int FileOrder { get; init; }
}

public static class MediaImport
{
    private static readonly StringComparer FileNames = StringComparer.OrdinalIgnoreCase;
    private static readonly StringComparer Natural = StringComparer.Create(
        CultureInfo.InvariantCulture, CompareOptions.NumericOrdering | CompareOptions.IgnoreCase);
    private static readonly HashSet<string> VideoExtensions = new(FileNames)
    {
        ".mp4", ".m4v", ".mkv", ".webm", ".mov", ".avi", ".ts", ".m2ts",
        ".mts", ".mpg", ".mpeg", ".wmv", ".flv", ".ogv", ".3gp", ".vob", ".m2v", ".rmvb"
    };
    private static readonly HashSet<string> SubtitleExtensions = new(FileNames)
        { ".srt", ".ass", ".ssa", ".vtt" };

    private const RegexOptions Options = RegexOptions.IgnoreCase | RegexOptions.CultureInvariant;
    private static readonly Regex Language = new(
        @"(?:\.(?:[a-z]{2,3}(?:[-_&][a-z]{2,8})*|zhcn|zhtw|简体(?:中文)?|繁体(?:中文)?|forced|default))+$", Options);
    private static readonly Regex ReleaseDate = new(
        @"(?<![0-9])(?:19|20)[0-9]{2}[-.](?:0?[1-9]|1[0-2])[-.](?:0?[1-9]|[12][0-9]|3[01])(?![0-9])");
    private static readonly Regex ExplicitEpisode = new(
        @"(?:(?:S[0-9]{1,2}[ ._-]*|(?<![a-z0-9]))E(?:P(?:ISODE)?)?[ ._-]*(?<n>[0-9]{1,4})(?![0-9])|第\s*(?<n>[0-9]{1,4})\s*[集话話回]|(?<![a-z0-9])\d{1,2}x(?<n>\d{1,3})(?![0-9]))(?:v[0-9]+)?", Options);
    private static readonly Regex SeasonHint = new(
        @"s(?<s>\d{1,2})(?=[ ._-]*ep?[ ._-]*\d)|(?<![a-z0-9])s(?:eason)?[ ._-]*(?<s>\d{1,3})(?=[^a-z0-9]|$)|(?<![a-z0-9])(?<s>\d{1,2})x\d{1,3}(?!\d)|第\s*(?<s>\d{1,3}|[零〇一二三四五六七八九十]{1,3})\s*季", Options);
    private const string NumberToken = @"(?<n>[0-9]{1,4})(?:v[0-9]+)?(?=$|[ _.\-–—·\[【(（])";
    private static readonly Regex[] EpisodePatterns =
    [
        ExplicitEpisode,
        new(@"[-–—]\s*" + NumberToken, Options),
        new(@"[\[【（(]\s*(?<n>[0-9]{1,4})(?:v[0-9]+)?\s*[\]】）)]", Options),
        new(@"(?:^|[ _\.·])" + NumberToken, Options)
    ];
    private static readonly Regex TechnicalSuffix = new(
        @"(?:^|[ ._-])(?:[0-9]{3,4}p|[0-9]{3,4}x[0-9]{3,4}|[hx]\.?26[45]|HEVC|BDRip|WEB-?DL|BluRay|AV1|AAC|FLAC|10bit|CHS|CHT)(?:$|[ ._-].*)", Options);
    private static readonly char[] Separators = [' ', '.', '_', '-', '–', '—', '·', '：', ':'];

    public static bool IsVideo(string path) => VideoExtensions.Contains(Path.GetExtension(path));

    // Inspect just the selected directories. Selecting a file also permits sibling
    // subtitles to be matched, but never pulls in unselected videos beside it.
    public static List<ImportItem> Scan(IEnumerable<string> paths, CancellationToken ct = default)
    {
        ct.ThrowIfCancellationRequested();
        var videos = new HashSet<string>(FileNames);
        var folders = new HashSet<string>(FileNames);
        var directories = new HashSet<string>(FileNames);
        const FileAttributes skip = FileAttributes.ReparsePoint | FileAttributes.Hidden | FileAttributes.System;
        foreach (var input in paths)
        {
            ct.ThrowIfCancellationRequested();
            if (string.IsNullOrWhiteSpace(input)) continue;
            try
            {
                var path = Path.TrimEndingDirectorySeparator(Path.GetFullPath(input));
                var attributes = File.GetAttributes(path);
                if ((attributes & skip) != 0 || Path.GetFileName(path).StartsWith('.')) continue;
                bool folder = (attributes & FileAttributes.Directory) != 0;
                if (!folder && !IsVideo(path)) continue;
                var directory = folder ? path : Path.GetDirectoryName(path)!;
                if (!directories.Contains(directory) && HasLinkedAncestor(directory)) continue;
                directories.Add(directory);
                if (folder) folders.Add(directory);
                else videos.Add(path);
            }
            catch (Exception e) when (e is IOException or UnauthorizedAccessException or ArgumentException or NotSupportedException) { }
        }

        var subtitles = new List<string>();
        var options = new EnumerationOptions { AttributesToSkip = skip, IgnoreInaccessible = true };
        foreach (var directory in directories)
        {
            ct.ThrowIfCancellationRequested();
            try
            {
                foreach (var path in Directory.EnumerateFiles(directory, "*", options))
                {
                    ct.ThrowIfCancellationRequested();
                    if (Path.GetFileName(path).StartsWith('.')) continue;
                    if (SubtitleExtensions.Contains(Path.GetExtension(path))) subtitles.Add(path);
                    else if (folders.Contains(directory) && IsVideo(path)) videos.Add(path);
                }
            }
            catch (Exception e) when (e is IOException or UnauthorizedAccessException) { }
        }

        var byStem = new Dictionary<string, List<string>>(FileNames);
        foreach (var path in subtitles.OrderBy(p => !IsChinese(p)).ThenBy(p => p, FileNames))
        {
            ct.ThrowIfCancellationRequested();
            string stem = Path.ChangeExtension(path, null)!;
            for (;;)
            {
                if (!byStem.TryGetValue(stem, out var list)) byStem.Add(stem, list = []);
                list.Add(path);
                // Keep intermediate names too, e.g. E01.ja.mp4 paired with E01.ja.zh.srt.
                var tag = Path.GetExtension(stem);
                if (!Language.IsMatch(tag)) break;
                stem = stem[..^tag.Length];
            }
        }

        // Reserve every distinct episode number first, so extras and duplicate
        // encodes cannot displace a later file that has its own explicit number.
        var used = new HashSet<int>();
        var result = new List<ImportItem>(videos.Count);
        foreach (var path in videos.OrderBy(Path.GetFileName, Natural).ThenBy(p => p, FileNames))
        {
            ct.ThrowIfCancellationRequested();
            var (number, _, name) = Parse(path);
            string stem = Path.ChangeExtension(path, null)!;
            var matches = byStem.TryGetValue(stem, out var candidates)
                ? candidates.OrderBy(p => !FileNames.Equals(Path.ChangeExtension(p, null), stem)).ToArray() : [];
            result.Add(new ImportItem(path, used.Add(number) ? number : 0, name, matches.FirstOrDefault())
                { SubtitleOptions = matches, OriginalNumber = number, Season = SeasonFor(path), FileOrder = result.Count });
        }
        int next = 1;
        for (int i = 0; i < result.Count; ++i)
        {
            if (result[i].Number != 0) continue;
            while (used.Contains(next)) ++next;
            result[i] = result[i] with { Number = next++ };
        }
        result.Sort((a, b) => a.Number.CompareTo(b.Number));
        return result;
    }

    public static string SuggestTitle(IReadOnlyList<ImportItem> items)
    {
        if (items.Count == 0) return "本地视频";
        var first = items[0].Path;
        var (number, series, _) = Parse(first);
        if (series.Length > 0 && items.All(item => FileNames.Equals(series, Parse(item.Path).Series)))
            return series;
        var folder = Path.GetFileName(Path.GetDirectoryName(first));
        if (!string.IsNullOrWhiteSpace(folder) && (items.Count > 1 || number > 0))
            return folder;
        return Path.GetFileNameWithoutExtension(first);
    }

    private static bool HasLinkedAncestor(string directory)
    {
        for (DirectoryInfo? current = new(directory); current != null; current = current.Parent)
            if ((current.Attributes & FileAttributes.ReparsePoint) != 0) return true;
        return false;
    }

    private static bool IsChinese(string path) =>
        Regex.IsMatch(Path.GetFileName(path), @"\.(?:zh|chs|cht|简体|繁体)", Options);

    internal static int? SeasonFor(string path)
    {
        var hint = SeasonHint.Match(Path.GetFileNameWithoutExtension(path));
        if (!hint.Success) hint = SeasonHint.Match(Path.GetFileName(Path.GetDirectoryName(path)) ?? "");
        if (!hint.Success) return null;
        string value = hint.Groups["s"].Value.Replace('〇', '零');
        if (int.TryParse(value, out var number)) return number;
        const string digits = "零一二三四五六七八九";
        int ten = value.IndexOf('十');
        if (ten < 0) return value.Length == 1 ? digits.IndexOf(value[0]) : null;
        int tens = ten == 0 ? 1 : digits.IndexOf(value[0]);
        int ones = ten == value.Length - 1 ? 0 : digits.IndexOf(value[^1]);
        return tens > 0 && ones >= 0 ? tens * 10 + ones : null;
    }

    private static (int Number, string Series, string Name) Parse(string path)
    {
        var stem = Path.GetFileNameWithoutExtension(path);
        // Ignore complete dates and prefer explicit separators to a numeric series title.
        var clean = ReleaseDate.Replace(stem, " ").Trim(Separators);
        foreach (var pattern in EpisodePatterns)
        foreach (Match match in pattern.Matches(clean))
        {
            int number = int.Parse(match.Groups["n"].Value, CultureInfo.InvariantCulture);
            if (number == 0) continue;
            if (pattern != ExplicitEpisode &&
                number is >= 1900 and <= 2099 or 240 or 360 or 480 or 540 or 576 or 720 or 1080 or 1440 or 2160 or 4320)
                continue;
            var series = clean[..match.Index].Trim(Separators);
            var title = clean[(match.Index + match.Length)..].Trim(Separators);
            series = Regex.Replace(series, @"^(?:\[[^\]]+\]\s*)+(?=\S)", "").Trim(Separators);
            title = Regex.Replace(title, @"[\[【].*", "");
            title = TechnicalSuffix.Replace(title, "").Trim(Separators);
            return (number, series.Trim('[', ']', '【', '】'), title.Length > 0 ? title : stem);
        }
        return (0, "", stem);
    }
}
