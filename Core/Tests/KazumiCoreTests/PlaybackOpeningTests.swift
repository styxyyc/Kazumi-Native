import Testing
import KazumiCore

@Suite struct PlaybackOpeningTests {
    @Test func retryPreservesUnconfirmedIntroAndWaitDoesNotRetireDecoder() {
        var state = PlaybackOpening()
        state.begin(resume: nil, saved: 0, intro: 90)
        let first = state.generation
        state.extendWait()
        #expect(state.waitID != first && state.generation == first)
        state.advanceSource()
        #expect(state.generation != first && state.waitID == state.generation)
        #expect(state.ready(opening: 42, needsFrame: true) == 42)
        #expect(state.ready(opening: 90, needsFrame: true) == nil)
        let paused = state.confirmFrame(playing: false, displayed: true, at: 43)
        #expect(!paused)
        let hidden = state.confirmFrame(playing: true, displayed: false, at: 43)
        #expect(!hidden)
        let stationary = state.confirmFrame(playing: true, displayed: true, at: 42.01)
        #expect(!stationary)
        let visible = state.confirmFrame(playing: true, displayed: true, at: 43)
        #expect(visible)
        let duplicate = state.confirmFrame(playing: true, displayed: true, at: 44)
        #expect(!duplicate)
    }

    @Test func recoveryRetiresOldFrameButInitialPreviewKeepsGeneration() {
        var state = PlaybackOpening()
        state.begin(resume: nil, saved: 81, intro: 10)
        let initial = state.generation
        #expect(state.position == 81 && !state.needsIntro)
        state.adopted(at: 82, recovering: false)
        #expect(state.generation == initial && state.position == 82)
        _ = state.ready(opening: 10, needsFrame: true)
        state.adopted(at: 85, recovering: true)
        let recovered = state.generation
        #expect(recovered != initial && !state.awaitingFrame && state.position == 85)
        state.begin(resume: 0, saved: 99, intro: 20)
        #expect(state.generation != recovered && !state.needsIntro && state.position == 0)
    }
}
