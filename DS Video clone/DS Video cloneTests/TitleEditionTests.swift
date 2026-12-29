import Foundation
import Testing
@testable import DSM_Video

private func episode(_ number: Int, tvEdit: Bool = false, season: Int = 1, watched: String? = nil,
                     position: Int = 1320) -> ItemSummary {
  ItemSummary(id: "s\(season)e\(number)\(tvEdit ? "-tv" : "")", type: "episode",
              title: "Part \(number)" + (tvEdit ? " (TV Edit)" : ""),
              addedAt: "2026-01-01T00:00:00Z",
              progress: watched.map { ItemProgress(positionSeconds: position, durationSeconds: 1320, updatedAt: $0) },
              seasonNumber: season, episodeNumber: number)
}

@Suite("Title editions")
@MainActor
struct TitleEditionTests {
  @Test func theLabelIsSplitFromTheTitle() {
    #expect(TitleEdition.split("Die Hard (TV Edit)") == ("Die Hard", "TV Edit"))
    #expect(TitleEdition.split("Die Hard") == ("Die Hard", nil))
    #expect(TitleEdition.split("Justified (2010)") == ("Justified (2010)", nil))
  }

  @Test func theNextEpisodeIsNeverTheOtherVersionOfTheSameEpisode() {
    let list = [episode(1), episode(1, tvEdit: true), episode(2), episode(2, tvEdit: true)]
    #expect(EpisodeVersions.next(after: 0, in: list) == .episode(2))
    #expect(EpisodeVersions.next(after: 1, in: list) == .episode(3))
    #expect(EpisodeVersions.next(after: 2, in: list) == .seasonEnd)
    #expect(EpisodeVersions.next(after: 3, in: list) == .seasonEnd)
  }

  @Test func aTVEditIsNeverFollowedByTheOriginalOfAnotherEpisode() {
    let list = [episode(1), episode(1, tvEdit: true), episode(2)]
    #expect(EpisodeVersions.next(after: 1, in: list) == .none)
    #expect(EpisodeVersions.first(in: [episode(1, season: 2)], sameVersionAs: list[1]) == nil)
    #expect(EpisodeVersions.first(in: [episode(1, season: 2)], sameVersionAs: list[0]) == 0)
  }

  @Test func anOriginalIsFollowedByTheOnlyVersionThereIs() {
    #expect(EpisodeVersions.next(after: 0, in: [episode(1), episode(2, tvEdit: true)]) == .episode(1))
  }

  @Test func episodesWithoutNumbersPlayInListOrder() {
    let list = ["a", "b"].map { ItemSummary(id: $0, type: "episode", title: $0, addedAt: "") }
    #expect(EpisodeVersions.next(after: 0, in: list) == .episode(1))
  }

  @Test func resumeFollowsTheVersionWatchedLast() {
    let original = [episode(1, watched: "2026-12-01T00:00:00Z"), episode(1, tvEdit: true), episode(2),
                    episode(2, tvEdit: true)]
    #expect(EpisodeVersions.oneVersionOfEach(original) == [0, 2])
    let edited = [episode(1), episode(1, tvEdit: true, watched: "2026-12-01T00:00:00Z"), episode(2),
                  episode(2, tvEdit: true)]
    #expect(EpisodeVersions.oneVersionOfEach(edited) == [1, 3])
    #expect(EpisodeVersions.oneVersionOfEach([episode(1), episode(2)]) == [0, 1])
  }
}
