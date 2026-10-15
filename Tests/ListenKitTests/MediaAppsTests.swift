import Testing
@testable import ListenKit

// The label checks that decide which Pause (or Play) control Listen may press, and whether
// a pressed control's label can later say if the music is still paused. The suite's other
// tests are in ListenKitTests.swift.
extension MediaAppsTests {
    @Test func recognisesMediaPlayerLabels() {
        #expect(MediaApps.isMediaLabel("Pause", .pause))
        #expect(MediaApps.isMediaLabel("pause", .pause))
        #expect(MediaApps.isMediaLabel(" Pause ", .pause))
        #expect(MediaApps.isMediaLabel("Pause (k)", .pause))
        #expect(MediaApps.isMediaLabel("Pause keyboard shortcut k", .pause))
        #expect(MediaApps.isMediaLabel("Play", .play))
        #expect(MediaApps.isMediaLabel("Play (k)", .play))
        #expect(MediaApps.isMediaLabel("Play keyboard shortcut k", .play))
    }

    @Test func ignoresOtherPauseAndPlayButtons() {
        #expect(!MediaApps.isMediaLabel("Pause slideshow", .pause))
        #expect(!MediaApps.isMediaLabel("Pause download", .pause))
        #expect(!MediaApps.isMediaLabel("Pause current", .pause))
        #expect(!MediaApps.isMediaLabel("Paused", .pause))
        #expect(!MediaApps.isMediaLabel("", .pause))
        #expect(!MediaApps.isMediaLabel("Playlist", .play))
        #expect(!MediaApps.isMediaLabel("Play next", .play))
    }

    @Test func pauseAndPlayAreNotInterchangeable() {
        #expect(!MediaApps.isMediaLabel("Play", .pause))
        #expect(!MediaApps.isMediaLabel("Pause", .play))
        #expect(!MediaApps.isMediaLabel("Play (k)", .pause))
    }
}
