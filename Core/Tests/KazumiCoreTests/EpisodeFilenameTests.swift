import Testing
@testable import KazumiCore

@Test func missingEpisodeRangesRequireTwoIncreasingNumbers() {
    #expect(EpisodeGap(after: 1, before: 2) == nil)
    #expect(EpisodeGap(after: 4, before: 3) == nil)
    #expect(EpisodeGap(after: 0, before: 8) == nil)
    #expect(EpisodeGap(after: Int.max, before: Int.min) == nil)
    #expect(EpisodeGap(after: 4, before: 6)?.label == "第 5 集")
    #expect(EpisodeGap(after: 2, before: 10)?.label == "第 3–9 集")
    #expect(EpisodeGap(after: 1, before: 100_000)?.range == 2...99_999)
}

@Test func commonEpisodeNumbersInMovieNames() {
    for (filename, number) in [
        ("第 18 話.mp4", 18), ("ep.09.mp4", 9), ("EP_03.mkv", 3), ("E014.m4v", 14),
        ("第２話 - 夜行列車.mov", 2), ("01.mkv", 1), ("暮色湖畔 10.mp4", 10),
        ("暮色湖畔 02 · 末班车.mkv", 2), ("两座城 - 013 - 归家.mp4", 13),
        ("[制作组] 暮色湖畔 [08] [1080p].mkv", 8), ("Rivers.S03E010.1080p.mkv", 10),
        ("一场雨 S2 E9 - 归鸟.mp4", 9), ("海边 第1006集.mp4", 1006),
    ] {
        #expect(EpisodeFilename(filename)?.number == number, "\(filename)")
    }
    #expect(EpisodeFilename("暮色湖畔 02 · 末班车.mkv")?.title == "末班车")
    #expect(EpisodeFilename("Rivers.S03E010.1080p.mkv")?.season == 3)
    #expect(EpisodeFilename("Rivers.S03E010.1080p.mkv")?.title == nil)
    let item = SavedFile(name: "local.mp4", displayName: "暮色湖畔 02 · 末班车.mkv", bytes: 400, downloaded: false)
    #expect(item.episodeTitle(for: 2) == "末班车")
    #expect(item.episodeTitle(for: 1) == item.displayName)
    #expect(EpisodeFilename("E01.000.mp4") == nil)
    #expect(EpisodeFilename("EP11.720p.mp4")?.number == 11)
}

@Test func preferOriginalFilenameOverVideoTags() {
    #expect(EpisodeFilename("第 9 集 夏天的第一天.mp4")?.title == "夏天的第一天")
    #expect(EpisodeFilename("S04E34 — Final Train.mkv")?.title == "Final Train")
    #expect(EpisodeFilename("S04E34 - A Trip to the Sun.mkv")?.title == "A Trip to the Sun")
    for name in [
        "S01E07.HEVC.mkv", "第7集 HEVC.mkv", "E07 - BDRip x265.mp4",
        "S01E07 - 红叶 [1080p].mkv", "第7集 WEB-DL 1080p.mkv", "E7 - Rip x265.mkv",
    ] {
        let hint = EpisodeFilename(name)
        #expect(hint?.number == 7)
        #expect(hint?.title == nil)
        let file = SavedFile(name: "movie.mp4", displayName: name, bytes: 100, downloaded: false)
        #expect(file.episodeTitle(for: 7) == name)
    }
}

@Test func rejectAmbiguousMovieNames() {
    for filename in [
        "番外.mp4", "E1.5.mp4", "EP01-03.mkv", "E01-E02.mkv", "S02E01E03.mp4", "第0集.mp4",
        "电影 2025.mp4", "电影 [720].mp4", "1920x1080.mkv", "2026-12-26.mov", "2025 11 21.m4v",
        "片尾 1080p.mp4", "轨道 2.1.mkv", "CODE02.mp4", "S02E01 [03].mp4", "e33", "E0.mkv", "../第3集.mp4",
    ] {
        #expect(EpisodeFilename(filename) == nil, "\(filename)")
    }
}
