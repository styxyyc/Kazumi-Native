using System.Text.Json;
using Kazumi.Core;

namespace Kazumi.Tests;

public static class TransportTests
{
    public static Task Run()
    {
        static void Check(bool test, string name)
        {
            if (!test) throw new InvalidOperationException("Playback controls: " + name);
        }
        var show = new Entry(new Show(-3, "演示")) { IntroSeconds = 60, OutroSeconds = 45 };
        var markers = new PlaybackTiming(1_200_000, show.IntroSeconds, show.OutroSeconds);
        Check(markers.Opening == 60_000 && markers.Transition == 1_155_000, "per-work ranges");
        Check(markers.InitialPosition(0, false, false) == 60_000, "fresh playback");
        Check(markers.InitialPosition(23_000, false, false) == 23_000, "resume inside intro");
        Check(markers.InitialPosition(23_000, false, true) == 23_000 &&
              markers.InitialPosition(0, false, true) == 0, "retain switch position");
        Check(markers.InitialPosition(23_000, true, false) == 0, "explicit restart");
        Check(markers.Countdown(1_147_000, 1) == 8 && markers.Countdown(1_147_000, 2) == 4 &&
              markers.Countdown(1_147_000, .5f) is null && markers.Countdown(1_146_999, 1) is null, "speed aware countdown");
        Check(markers.Countdown(1_159_000, 1) == 0 && markers.Countdown(1_200_000, 1) is null &&
              markers.Countdown(1_150_000, float.NaN) is null, "countdown bounds");
        var special = new PlaybackTiming(9_000, 90, 60);
        Check(special.Opening == 0 && special.Transition == 9_000 &&
              special.Countdown(5999, 1) is null && special.Countdown(6000, 1) == 3, "short specials");
        var shortOutro = new PlaybackTiming(35_000, 10, 24);
        Check(shortOutro.Opening == 10_000 && shortOutro.Transition == 35_000, "reject overlapping edits");
        Check(!PlaybackTiming.Fits(35_000, 20, 10) && PlaybackTiming.Fits(35_001, 20, 10) &&
              !PlaybackTiming.Fits(long.MaxValue, int.MaxValue, int.MaxValue), "retain five seconds");
        var preferences = new Library { SkipSeconds = -12, DefaultSpeed = float.NaN };
        Check(preferences.SkipSeconds == 10 && preferences.DefaultSpeed == 1, "safe preferences");
        preferences.SkipSeconds = 15;
        preferences.DefaultSpeed = 1.75f;
        preferences.Entries.Add(show);
        var reload = JsonSerializer.Deserialize<Library>(JsonSerializer.Serialize(preferences))!;
        Check(reload.SkipSeconds == 15 && reload.DefaultSpeed == 1.75f &&
              reload.Entries.Single().IntroSeconds == 60 && reload.Entries.Single().OutroSeconds == 45, "saved preferences");

        Episode[] items = [new(1, "回家", "a.mkv"), new(3, "出发", @"D:\local\Three.mkv"),
            new(5, "回家之后", "https://video.invalid/sensitive?address=hidden")];
        var gaps = TransportQueue.Filter(items, "").ToList();
        Check(gaps.Count == 5 && gaps[1].Gap!.Contains('2') && gaps[3].Gap!.Contains('4'), "real gaps");
        foreach (var q in new[] { "ＥＰ０３", "第 3 集", "E03", "3", "出发", "three.MKV" })
            Check(TransportQueue.Filter(items, q).Single().Item == items[1], "search " + q);
        Check(TransportQueue.Filter(items, "回家").Select(x => x.Item).SequenceEqual([items[0], items[2]]),
            "no artificial gaps on filtered lists");
        Check(!TransportQueue.Filter(items, "hidden").Any(), "never search sensitive URL parameters");
        Console.WriteLine("Transport: episode search, markers, next countdown and settings passed.");
        return Task.CompletedTask;
    }
}
