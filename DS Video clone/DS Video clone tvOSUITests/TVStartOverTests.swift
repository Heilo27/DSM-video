import XCTest

final class TVStartOverTests: XCTestCase {

  private static let savedPosition = 30

  override func setUp() {
    super.setUp()
    continueAfterFailure = false
  }

  private func openMovieDetail() -> XCUIApplication {
    let app = XCUIApplication()
    app.launchArguments += [
      "-UITestDemoMode", "-UITestResetState", "-DSShotScreen", "movieDetail",
      "-UITestSavedPosition", "\(Self.savedPosition)",
    ]
    app.launch()
    XCTAssertTrue(app.wait(for: .runningForeground, timeout: 60), "the tvOS app did not launch")
    XCTAssertTrue(
      app.buttons["detail.fromBeginning"].waitForExistence(timeout: 30),
      "a title with a saved position must offer Start Over")
    waitForFocus(app.buttons["detail.play"])
    return app
  }

  private func waitForFocus(_ element: XCUIElement) {
    let focused = XCTNSPredicateExpectation(
      predicate: NSPredicate(format: "hasFocus == true"), object: element)
    XCTAssertEqual(
      XCTWaiter.wait(for: [focused], timeout: 15), .completed, "\(element) never took focus")
  }

  private func openedPosition(_ app: XCUIApplication) -> Int {
    let scrubber = app.buttons["Playback position"]
    if !scrubber.waitForExistence(timeout: 10) { XCUIRemote.shared.press(.up) }
    XCTAssertTrue(scrubber.waitForExistence(timeout: 10), "the player did not open")
    Thread.sleep(forTimeInterval: 2)
    let value = (scrubber.value as? String) ?? ""
    let parts = (value.components(separatedBy: " of ").first ?? "")
      .split(separator: ":").compactMap { Int($0) }
    XCTAssertFalse(parts.isEmpty, "the scrubber exposed no readable position: \(value)")
    return parts.reduce(0) { $0 * 60 + $1 }
  }

  private func leavePlayer(_ app: XCUIApplication) {
    let scrubber = app.buttons["Playback position"]
    for _ in 0..<3 where scrubber.exists {
      XCUIRemote.shared.press(.menu)
      Thread.sleep(forTimeInterval: 2)
    }
    XCTAssertFalse(scrubber.exists, "Back did not leave the player")
  }

  private func selectStartOver(_ app: XCUIApplication) {
    let startOver = app.buttons["detail.fromBeginning"]
    XCTAssertTrue(startOver.waitForExistence(timeout: 15), "Start Over is not on the page")
    let settled = XCTNSPredicateExpectation(
      predicate: NSPredicate { _, _ in startOver.hasFocus || app.buttons["detail.play"].hasFocus },
      object: nil)
    XCTAssertEqual(
      XCTWaiter.wait(for: [settled], timeout: 15), .completed,
      "neither Play nor Start Over holds the focus")
    if !startOver.hasFocus { XCUIRemote.shared.press(.right) }
    waitForFocus(startOver)
    XCUIRemote.shared.press(.select)
  }

  func testStartOverOpensAtZeroTheFirstTimeAndEveryTime() {
    let app = openMovieDetail()
    selectStartOver(app)
    XCTAssertLessThan(
      openedPosition(app), Self.savedPosition,
      "the first Start Over opened at the saved position")
    leavePlayer(app)
    selectStartOver(app)
    XCTAssertLessThan(
      openedPosition(app), Self.savedPosition,
      "the second Start Over opened at the saved position")
  }

  func testResumeOpensAtTheSavedPositionAndStartOverThenOpensAtZero() {
    let app = openMovieDetail()
    XCUIRemote.shared.press(.select)
    XCTAssertGreaterThanOrEqual(
      openedPosition(app), Self.savedPosition, "Resume did not open at the saved position")
    leavePlayer(app)
    selectStartOver(app)
    XCTAssertLessThan(
      openedPosition(app), Self.savedPosition,
      "Start Over after Resume opened at the saved position")
  }
}
