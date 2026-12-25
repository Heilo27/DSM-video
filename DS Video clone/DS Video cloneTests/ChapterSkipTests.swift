import Testing
@testable import DSM_Video

struct ChapterSkipTests {
  private let starts: [Double] = [0, 141.391, 237.779, 7639.048]
  private let duration: Double = 7928

  private func target(_ time: Double, starts: [Double]? = nil) -> Double {
    ChapterSkip.target(starts: starts ?? self.starts, currentTime: time, duration: duration)
  }

  @Test func movesToTheStartOfTheNextChapter() {
    #expect(target(0) == 141.391)
    #expect(target(60) == 141.391)
    #expect(target(200) == 237.779)
  }

  @Test func repeatedPressesMoveOneChapterEach() {
    #expect(target(141.391) == 237.779)
    #expect(target(141.39) == 237.779)
    #expect(target(237.779) == 7639.048)
  }

  @Test func theLastChapterAndATitleWithoutChaptersGoToTheEnd() {
    #expect(target(7700) == 7925)
    #expect(target(60, starts: []) == 7925)
    #expect(target(60, starts: [0]) == 7925)
  }

  @Test func theLabelFollowsTheAction() {
    #expect(ChapterSkip.hasNextChapter(starts: starts, currentTime: 60, duration: duration))
    #expect(!ChapterSkip.hasNextChapter(starts: starts, currentTime: 7700, duration: duration))
    #expect(!ChapterSkip.hasNextChapter(starts: [], currentTime: 60, duration: duration))
  }

  @Test func aChapterMarkerPastTheEndIsIgnored() {
    #expect(target(60, starts: [0, 9000]) == 7925)
  }
}
