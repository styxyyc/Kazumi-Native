import Testing
import KazumiCore

@Test func nextEpisodeCountdownUsesPlaybackClockAndChosenSpeed() {
    let policy = EpisodeTiming(duration: 1440, intro: 90, outro: 80)
    #expect(policy.transition == 1360)
    #expect(policy.secondsToNext(position: 1351.9, speed: 1) == nil)
    #expect(policy.secondsToNext(position: 1352, speed: 1) == 8)
    #expect(policy.secondsToNext(position: 1353.8, speed: 1) == 7)
    #expect(policy.secondsToNext(position: 1353.8, speed: 2) == 4)
    #expect(policy.secondsToNext(position: 1353.8, speed: 0.5) == nil)
    #expect(policy.secondsToNext(position: 1364, speed: 1) == 0)
    #expect(policy.secondsToNext(position: 1440, speed: 1) == nil)
    #expect(policy.secondsToNext(position: .nan, speed: 1) == nil)
    #expect(policy.secondsToNext(position: 1359, speed: 0) == nil)
}

@Test func shortEpisodesDoNotSkipBeyondContent() {
    let short = EpisodeTiming(duration: 40, intro: 8, outro: 33)
    #expect(short.opening == 8)
    #expect(short.closing == 0)
    #expect(short.transition == 40)
    #expect(!EpisodeTiming.limitsFit(duration: 40, intro: 8, outro: 27))
    #expect(EpisodeTiming.limitsFit(duration: 40, intro: 8, outro: 26))
    #expect(!EpisodeTiming.limitsFit(duration: 40, intro: Int.max, outro: Int.max))
    let tiny = EpisodeTiming(duration: 9, intro: 30, outro: 60)
    #expect(tiny.opening == 0 && tiny.closing == 0)
    #expect(tiny.secondsToNext(position: 1, speed: 1) == nil)
    #expect(tiny.secondsToNext(position: 6, speed: 1) == 3)
    let live = EpisodeTiming(duration: .infinity, intro: 30, outro: 90)
    #expect(live.duration == 0)
    #expect(live.secondsToNext(position: 0, speed: 1) == nil)
    #expect(EpisodeTiming.limitsFit(duration: 0, intro: 0, outro: 0))
}
