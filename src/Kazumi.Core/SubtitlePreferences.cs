using System.Text.Json.Serialization;
using System.Text.RegularExpressions;

namespace Kazumi.Core;

public sealed partial class Episode
{
    // This is a generated file name inside the managed store. Subtitle still points to the original sibling file.
    [JsonIgnore(Condition = JsonIgnoreCondition.WhenWritingNull)]
    public string? ManualSubtitle { get; set; }
    [JsonIgnore(Condition = JsonIgnoreCondition.WhenWritingDefault)]
    public int SubtitleDelayMs { get; set; }
}

public sealed partial class Library
{
    public bool ImportSubtitles { get; set; } = true;
    public bool RestoreSubtitles { get; set; } = true;
    public string SubtitleEncoding { get; set; } = "Auto";
    public string AudioLanguage { get; set; } = "Auto";
    public string SubtitleLanguage { get; set; } = "Auto";
    public int SubtitleSize { get; set; } = 100;
    public bool SubtitleBackground { get; set; }
}

public sealed record SubtitleTrackInfo(int Id, string? Language, string? Name);

public static class SubtitlePreferences
{
    public static readonly (string Key, string Name)[] Audio =
    [
        ("Auto","跟随视频"), ("Original","原声"), ("ja","日语"), ("zh","中文"), ("en","英语"), ("ko","韩语")
    ];
    public static readonly (string Key, string Name)[] Captions =
    [
        ("Auto","跟随视频"), ("Off","关闭"), ("zh-Hans","简体中文"), ("zh-Hant","繁體中文"),
        ("ja","日语"), ("en","英语"), ("ko","韩语")
    ];
    public static readonly (string Key, string Name)[] Encodings =
    [
        ("Auto","自动识别"), ("UTF-8","UTF-8"), ("GB18030","GB18030 / GBK"), ("Big5","Big5"),
        ("Shift_JIS","Shift JIS"), ("EUC-KR","EUC-KR"), ("Windows-1252","西欧文字")
    ];
    public static readonly int[] Sizes = [75, 90, 100, 115, 130, 150, 175, 200];

    public static string Label((string Key, string Name)[] choices, string key) =>
        choices.FirstOrDefault(c => c.Key == key).Name ?? choices[0].Name;

    // Keep the currently playing track on ties. An absent preference must not silence a useful fallback.
    public static int? Choose(IEnumerable<SubtitleTrackInfo> candidates, string preference, int current)
    {
        if (preference == "Off") return -1;
        if (string.IsNullOrEmpty(preference) || preference == "Auto") return null;
        int best = 0;
        int? selected = null;
        foreach (var track in candidates)
        {
            if (track.Id < 0) continue;
            string value = $"{track.Language} {track.Name}".ToLowerInvariant();
            if (Regex.IsMatch(value, @"commentary|audio description|forced|解说|解說|评论|評論|副音声|强制|強制")) continue;
            bool Match(string pattern) => Regex.IsMatch(value, pattern, RegexOptions.CultureInvariant);
            bool hans = Match(@"简体|简中|簡中|簡体|\b(hans|chs|zhcn)\b|zh[-_]cn");
            bool hant = Match(@"繁体|繁體|繁中|\b(hant|cht|zhtw)\b|zh[-_](tw|hk|mo)");
            bool zh = hans || hant || Match(@"中文|汉语|漢語|国语|國語|普通话|普通話|\b(zh|zho|chi|chinese|mandarin)\b");
            int rank = preference switch
            {
                "Original" when Match(@"原声|原聲|原音|原版|\boriginal\b") => 2,
                "ja" when Match(@"日语|日語|日本語|\b(ja|jpn|japanese)\b") => 2,
                "zh" when zh => 2,
                "zh-Hans" when hans => 2,
                "zh-Hant" when hant => 2,
                "zh-Hans" or "zh-Hant" when zh && !hans && !hant => 1,
                "en" when Match(@"英语|英語|英文|\b(en|eng|english)\b") => 2,
                "ko" when Match(@"韩语|韓語|한국어|\b(ko|kor|korean)\b") => 2,
                _ => 0
            };
            if (rank > best || rank > 0 && rank == best && track.Id == current)
                (best, selected) = (rank, track.Id);
        }
        return selected;
    }
}
