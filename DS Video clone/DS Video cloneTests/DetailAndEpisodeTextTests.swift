import Foundation
import Testing
@testable import DSM_Video

@MainActor
struct DetailAndEpisodeTextTests {

  @Test func runLengthReadsHoursMinutesThenSeconds() {
    #expect(RunLength.text(seconds: 3000) == "50m")
    #expect(RunLength.text(seconds: 5400) == "1h 30m")
    #expect(RunLength.text(seconds: 7200) == "2h 0m")
    #expect(RunLength.text(seconds: 30) == "30s")
  }

  @Test func metadataLineIsOnePlainLineInTheTVOrder() {
    let detail = ItemDetail(id: "e", type: "episode", title: "Pilot", year: 2023, durationSeconds: 3000,
                            contentRating: "TV-14", genres: ["Drama", "Mystery"])
    #expect(DetailMetadataLine.text(for: detail) == "2023 \u{00B7} 50m \u{00B7} TV-14 \u{00B7} Drama, Mystery")
  }

  @Test func metadataLineLeavesOutWhatIsMissingAndIsNilWhenEmpty() {
    let yearOnly = ItemDetail(id: "m", type: "movie", title: "Heat", year: 1995)
    #expect(DetailMetadataLine.text(for: yearOnly) == "1995")
    let bare = ItemDetail(id: "m", type: "movie", title: "Heat")
    #expect(DetailMetadataLine.text(for: bare) == nil)
    #expect(DetailMetadataLine.accessibilityLabel(for: bare) == nil)
  }

  @Test func kickerNamesTheKindOfTitle() {
    #expect(DetailMetadataLine.kicker(forType: "episode") == "EPISODE")
    #expect(DetailMetadataLine.kicker(forType: "tvshow") == "SERIES")
    #expect(DetailMetadataLine.kicker(forType: "movie") == "FEATURE")
  }

  @Test func settingsDescribeTheServerTheSameWayOnEveryDevice() {
    #expect(SettingsText.serverDescription(isDemo: true, baseURL: "") == "Demo library, no server")
    #expect(SettingsText.serverDescription(isDemo: false, baseURL: "") == "No server address saved")
    #expect(SettingsText.serverDescription(isDemo: false, baseURL: "http://nas.local:5000") == "http://nas.local:5000")
  }

  @Test func synopsisIsTrimmedAndNilWhenBlank() {
    #expect(ShowSynopsis.text("  A quiet town.\n") == "A quiet town.")
    #expect(ShowSynopsis.text("   \n") == nil)
    #expect(ShowSynopsis.text(nil) == nil)
  }

  @Test func episodeLabelNamesNumberTitleLengthAndProgress() {
    let part = ItemSummary(id: "e1", type: "episode", title: "Pilot", durationSeconds: 3000,
                           addedAt: "2026-01-01T00:00:00Z",
                           progress: ItemProgress(positionSeconds: 1500, durationSeconds: 3000, updatedAt: "2026-01-01T00:00:00Z"),
                           episodeNumber: 4)
    let label = EpisodeText.accessibilityLabel(for: part, fallbackNumber: 9)
    #expect(label.hasPrefix("Episode 4, Pilot, 50m, "))
    #expect(label.hasSuffix("percent watched"))
    let none = ItemSummary(id: "e2", type: "episode", title: "Next", addedAt: "2026-01-01T00:00:00Z")
    #expect(EpisodeText.accessibilityLabel(for: none, fallbackNumber: 9) == "Episode 9, Next")
  }

  @Test func initialSeasonPrefersResumeThenRememberedThenLowest() {
    let id = "show_\(UUID().uuidString)"
    defer { SeasonExpansionStore.clear(showID: id) }
    #expect(SeasonExpansionStore.initialSelectionIndex(showID: id, seasonNumbers: [], highlightSeason: 1) == nil)
    #expect(SeasonExpansionStore.initialSelectionIndex(showID: id, seasonNumbers: [3, 1, 2], highlightSeason: nil) == 1)
    SeasonExpansionStore.setOnly(season: 2, showID: id)
    #expect(SeasonExpansionStore.initialSelectionIndex(showID: id, seasonNumbers: [1, 2, 3], highlightSeason: nil) == 1)
    #expect(SeasonExpansionStore.initialSelectionIndex(showID: id, seasonNumbers: [1, 2, 3], highlightSeason: 3) == 2)
  }
}
