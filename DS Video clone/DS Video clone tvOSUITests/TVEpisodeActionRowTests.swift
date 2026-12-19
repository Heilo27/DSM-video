import XCTest

final class TVEpisodeActionRowTests: XCTestCase {

  override func setUp() {
    super.setUp()
    continueAfterFailure = false
  }

  private func launched() -> XCUIApplication {
    let app = XCUIApplication()
    app.launchArguments += ["-UITestDemoMode", "-UITestResetState", "-DSShotScreen", "showDetail"]
    app.launch()
    XCTAssertTrue(app.wait(for: .runningForeground, timeout: 60), "the tvOS app did not launch")
    return app
  }

  private func focusedElement(_ app: XCUIApplication) -> XCUIElement? {
    let matches = app.descendants(matching: .any)
      .matching(NSPredicate(format: "hasFocus == true"))
    return matches.count > 0 ? matches.element(boundBy: 0) : nil
  }

  private func press(_ button: XCUIRemote.Button, limit: Int, app: XCUIApplication,
                     until reached: (XCUIElement) -> Bool) -> Bool {
    for _ in 0..<limit {
      if let element = focusedElement(app), reached(element) { return true }
      XCUIRemote.shared.press(button)
      Thread.sleep(forTimeInterval: 0.6)
    }
    return focusedElement(app).map(reached) ?? false
  }

  private func openEpisodeDetail(_ app: XCUIApplication) {
    Thread.sleep(forTimeInterval: 6)
    let onShelf = press(.down, limit: 4, app: app) { $0.label.contains("The Crossing") }
    XCTAssertTrue(onShelf, "Down from Resume never reached the episode shelf.")
    let onEpisode = press(.right, limit: 8, app: app) { $0.label.contains("Northern Route") }
    XCTAssertTrue(onEpisode, "The episode row is unreachable from the show page.")
    XCUIRemote.shared.press(.select)
    Thread.sleep(forTimeInterval: 4)
  }

  func testRemoteReachesEveryActionInTheRowFromPlay() {
    let app = launched()
    openEpisodeDetail(app)

    let play = app.buttons[UITVID.EpisodeRow.play]
    XCTAssertTrue(play.waitForExistence(timeout: 20), "The episode page never showed Play.")
    let deadline = Date().addingTimeInterval(5)
    while !play.hasFocus && Date() < deadline {
      Thread.sleep(forTimeInterval: 0.1)
    }
    XCTAssertTrue(play.hasFocus, "Play does not hold focus within 5 seconds of the episode page opening.")

    let required = [
      UITVID.EpisodeRow.nextEpisode,
      UITVID.EpisodeRow.watchlist,
      UITVID.EpisodeRow.watched,
    ]
    var remaining = Set(required)
    var reached = [String]()
    for _ in 0..<8 where !remaining.isEmpty {
      XCUIRemote.shared.press(.right)
      Thread.sleep(forTimeInterval: 0.6)
      for id in UITVID.EpisodeRow.all where app.buttons[id].exists && app.buttons[id].hasFocus {
        reached.append(id)
        remaining.remove(id)
      }
    }
    XCTAssertTrue(
      remaining.isEmpty,
      "The remote moving right from Play never reached \(remaining.sorted()); it did reach \(reached)."
    )

    for _ in 0..<8 where !play.hasFocus {
      XCUIRemote.shared.press(.left)
      Thread.sleep(forTimeInterval: 0.6)
    }
    XCTAssertTrue(play.hasFocus, "The remote moving left could not return to Play.")
  }
}

extension UITVID {
  enum EpisodeRow {
    static let play = "detail.play"
    static let startOver = "detail.fromBeginning"
    static let nextEpisode = "detail.nextEpisode"
    static let watchlist = "detail.watchlist"
    static let watched = "detail.markWatched"
    static let all = [play, startOver, nextEpisode, watchlist, watched]
  }
}
