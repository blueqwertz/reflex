import AIComputerDriverKit
import Testing
@testable import ReflexCore

@Suite struct SearchPolicyTests {
  let request = "Öffne Spotify, suche nach Bob Marley und starte noch keine Wiedergabe"
  let spotify = AppRef(pid: 700, bundleId: "com.spotify.client", name: "Spotify")

  // MARK: Query and no-playback

  @Test func extractsQueryAndNoPlaybackFromGermanRequest() throws {
    let policy = try #require(SearchPolicy(request))
    #expect(policy.query == "Bob Marley")
    #expect(policy.noPlayback)
  }

  @Test func extractsQueryAndNoPlaybackFromEnglishRequest() throws {
    let policy = try #require(SearchPolicy("Open Spotify and search for Bob Marley, don't start playback yet"))
    #expect(policy.query == "Bob Marley")
    #expect(policy.noPlayback)
  }

  @Test(arguments: [
    "Öffne Spotify, suche nach „Bob Marley“ und starte noch keine Wiedergabe",
    "Suche in Spotify nach Bob Marley, ohne Wiedergabe",
    "Spotify: suche Bob Marley, nicht abspielen",
    "Open Spotify, search Spotify for Bob Marley and do not play",
  ])
  func quotesFillersAndNegationVariants(request: String) throws {
    let policy = try #require(SearchPolicy(request))
    #expect(policy.query == "Bob Marley")
    #expect(policy.noPlayback)
  }

  @Test func playbackWordingIsNotNoPlayback() throws {
    let positive = try #require(SearchPolicy("Öffne Spotify, suche nach Bob Marley und spiel ihn ab"))
    #expect(positive.query == "Bob Marley")
    #expect(!positive.noPlayback)

    let english = try #require(SearchPolicy("Search Spotify for Bob Marley and play the first song"))
    #expect(english.query == "Bob Marley")
    #expect(!english.noPlayback)
  }

  @Test func keepsOwnOnWhenPhraseIsSearchFor() throws {
    let policy = try #require(SearchPolicy("Search Spotify for On the Road, don't play"))
    #expect(policy.query == "On the Road")
  }

  @Test func negationWithoutQueryStillBuildsPolicy() throws {
    let policy = try #require(SearchPolicy("Öffne Spotify und starte keine Wiedergabe"))
    #expect(policy.query == nil)
    #expect(policy.noPlayback)
  }

  @Test func rejectsRequestsWithoutSpotifyOrRelevantWording() {
    #expect(SearchPolicy("Suche nach Bob Marley in Notes") == nil)
    #expect(SearchPolicy("Öffne Spotify und spiel Bob Marley ab") == nil)
    #expect(SearchPolicy("Öffne Spotify und versuche etwas") == nil)
  }

  @Test func failsClosedOnEmptyOrOverlongQuery() throws {
    #expect(SearchPolicy("Öffne Spotify und suche nach ,, und starte") == nil)
    let long = String(repeating: "x", count: 90)
    let policy = try #require(SearchPolicy("Öffne Spotify, suche nach \(long) und starte keine Wiedergabe"))
    #expect(policy.query == nil)
    #expect(policy.noPlayback)
  }

  // MARK: Committed

  @Test func committedWhenWindowTitleMatchesExactly() throws {
    let policy = try #require(SearchPolicy(request))
    let view = AppObservation(app: spotify, windowId: 9, windowTitle: "Search for bob+marley | Spotify")
    #expect(policy.committed(in: view))
  }

  @Test func committedAcceptsSnapshotTitleWhenWindowTitleIsAbsent() throws {
    let policy = try #require(SearchPolicy(request))
    let snapshot = DriverSnapshotResult(
      snapshotId: "s1", target: DriverTarget(pid: 700, windowId: 9),
      windowTitle: "Search for bob+marley | Spotify", elements: [])
    #expect(policy.committed(in: AppObservation(app: spotify, snapshot: snapshot)))
  }

  @Test func notCommittedForInputOrSuggestionsOrOtherTitles() throws {
    let policy = try #require(SearchPolicy(request))
    let typed = DriverElement(index: 1, role: "AXTextField", label: "Search", value: "Bob Marley")
    let suggestion = DriverElement(index: 2, role: "AXButton", label: "Bob Marley")
    let snapshot = DriverSnapshotResult(
      snapshotId: "s2", target: DriverTarget(pid: 700, windowId: 9), windowTitle: "Spotify",
      elements: [typed, suggestion])
    #expect(!policy.committed(in: AppObservation(app: spotify, windowTitle: "Spotify", snapshot: snapshot)))

    for title in ["Search for bob+mar | Spotify", "Search for bob+marley", "Bob Marley – Spotify",
                  "Search for bob+marley and more | Spotify", "Spotify"] {
      #expect(!policy.committed(in: AppObservation(app: spotify, windowTitle: title)), "\(title)")
    }
  }

  @Test func notCommittedWhenEvidenceConflictsOrAppIsWrong() throws {
    let policy = try #require(SearchPolicy(request))
    let conflicting = DriverSnapshotResult(
      snapshotId: "s3", target: DriverTarget(pid: 700, windowId: 9), windowTitle: "Spotify", elements: [])
    #expect(!policy.committed(in: AppObservation(
      app: spotify, windowTitle: "Search for bob+marley | Spotify", snapshot: conflicting)))

    let notes = AppRef(pid: 800, bundleId: "com.apple.Notes", name: "Notes")
    #expect(!policy.committed(in: AppObservation(app: notes, windowTitle: "Search for bob+marley | Spotify")))
    #expect(!policy.committed(in: AppObservation(
      app: spotify, windowTitle: "Search for bob+marley | Spotify", blocked: true)))

    let queryless = try #require(SearchPolicy("Öffne Spotify und starte keine Wiedergabe"))
    #expect(!queryless.committed(in: AppObservation(app: spotify, windowTitle: "Search for bob+marley | Spotify")))
  }

  // MARK: Playback

  private func view(_ elements: [DriverElement]) -> AppObservation {
    let snapshot = DriverSnapshotResult(
      snapshotId: "p", target: DriverTarget(pid: 700, windowId: 9), elements: elements)
    return AppObservation(app: spotify, snapshot: snapshot)
  }

  @Test func playbackFromTaggedPlayPauseButton() {
    let playing = DriverElement(index: 0, role: "AXButton", identifier: "control-button-playpause", label: "Pause")
    let paused = DriverElement(index: 0, role: "AXButton", identifier: "control-button-playpause", label: "Play")
    #expect(SearchPolicy.playback(in: view([playing])) == .playing)
    #expect(SearchPolicy.playback(in: view([paused])) == .paused)
    #expect(SearchPolicy.playback(in: view([DriverElement(index: 0, role: "AXButton", label: "Wiedergeben")])) == .paused)
  }

  @Test func playbackUnknownWhenAmbiguousOrMissing() {
    let play = DriverElement(index: 0, role: "AXButton", label: "Play")
    let rowPlay = DriverElement(index: 1, role: "AXButton", label: "Play")
    #expect(SearchPolicy.playback(in: view([play, rowPlay])) == .unknown)
    #expect(SearchPolicy.playback(in: view([DriverElement(index: 0, role: "AXStaticText", label: "Play")])) == .unknown)
    #expect(SearchPolicy.playback(in: AppObservation(app: spotify)) == .unknown)
    #expect(SearchPolicy.playback(in: AppObservation(
      app: spotify, snapshot: nil, blocked: true)) == .unknown)
  }
}
