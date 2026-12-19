import XCTest

final class TVPlayerControlsTests: XCTestCase {

  override func setUp() {
    super.setUp()
    continueAfterFailure = false
  }

  private func openPlayer() -> XCUIApplication {
    let app = XCUIApplication()
    app.launchArguments += ["-UITestDemoMode", "-UITestResetState", "-DSShotScreen", "showDetail"]
    app.launch()
    XCTAssertTrue(app.wait(for: .runningForeground, timeout: 60), "the tvOS app did not launch")
    Thread.sleep(forTimeInterval: 6)
    XCUIRemote.shared.press(.select)
    Thread.sleep(forTimeInterval: 8)
    tap(.up, settle: 1)
    return app
  }

  private func focusedElement(_ app: XCUIApplication) -> XCUIElement? {
    let matches = app.descendants(matching: .any)
      .matching(NSPredicate(format: "hasFocus == true"))
    return matches.count > 0 ? matches.element(boundBy: 0) : nil
  }

  private func seconds(of position: String) -> Int? {
    guard let head = position.components(separatedBy: " of ").first else { return nil }
    let parts = head.split(separator: ":").compactMap { Int($0) }
    guard !parts.isEmpty else { return nil }
    return parts.reduce(0) { $0 * 60 + $1 }
  }

  private func tap(_ button: XCUIRemote.Button, settle: TimeInterval = 0.8) {
    XCUIRemote.shared.press(button)
    Thread.sleep(forTimeInterval: settle)
  }

  func testScrubberIsDefaultAndRightAdvancesPosition() {
    let app = openPlayer()
    let scrubber = app.buttons["Playback position"]
    XCTAssertTrue(scrubber.waitForExistence(timeout: 20), "the scrubber is not on screen with the controls up")
    let before = seconds(of: (scrubber.value as? String) ?? "")
    XCTAssertNotNil(before, "the scrubber exposed no readable position")
    tap(.right)
    let after = seconds(of: (scrubber.value as? String) ?? "")
    XCTAssertNotNil(after)
    if let before, let after {
      XCTAssertGreaterThanOrEqual(after - before, 12, "Right must skip 15 seconds, not just play on")
    }
  }

  func testDownThenRightReachesSubtitlesAndAudioAndSelectOpensThePanel() {
    let app = openPlayer()
    XCTAssertTrue(app.buttons["Playback position"].waitForExistence(timeout: 20))
    tap(.down)
    for _ in 0..<3 { tap(.right, settle: 0.5) }
    XCTAssertEqual(
      focusedElement(app)?.label, "Subtitles and Audio",
      "three steps right of Pause must land on Subtitles and Audio: one press is one step")
    tap(.select, settle: 2)
    XCTAssertTrue(
      app.staticTexts["player.tracksPanel"].waitForExistence(timeout: 10),
      "Select on Subtitles and Audio did not open the panel")
    XCTAssertFalse(app.buttons["Done"].exists, "the panel must not carry a Done button")
    XCTAssertTrue(
      app.staticTexts["Subtitles"].waitForExistence(timeout: 5),
      "the panel must always show a Subtitles section")
    XCTAssertTrue(app.staticTexts["Audio"].exists, "the panel must always show an Audio section")
    XCTAssertFalse(
      app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS[c] 'Unknown language'")).firstMatch.exists,
      "an untagged track must read Track N, never Unknown language")
  }

  func testPlayerControlsAreGoneWhileThePanelIsOpenAndBackWhenItCloses() {
    let app = openPlayer()
    XCTAssertTrue(app.buttons["Playback position"].waitForExistence(timeout: 20))
    tap(.down)
    for _ in 0..<3 { tap(.right, settle: 0.5) }
    tap(.select, settle: 2)
    XCTAssertTrue(app.staticTexts["player.tracksPanel"].waitForExistence(timeout: 10))
    XCTAssertFalse(
      app.buttons["Playback position"].isHittable,
      "the controls must be hidden while the panel is open")
    XCTAssertFalse(
      app.buttons["Subtitles and Audio"].isHittable,
      "the button row must be hidden while the panel is open")

    tap(.menu, settle: 1.5)
    XCTAssertFalse(app.staticTexts["player.tracksPanel"].exists, "Back must close the panel")
    XCTAssertTrue(
      app.buttons["Playback position"].waitForExistence(timeout: 5),
      "the controls must return when the panel closes")
    XCTAssertTrue(app.buttons["Playback position"].isHittable, "the returned controls must be usable")
  }

  func testBackClosesThePanelThenTheControlsThenThePlayer() {
    let app = openPlayer()
    XCTAssertTrue(app.buttons["Playback position"].waitForExistence(timeout: 20))
    tap(.down)
    for _ in 0..<3 { tap(.right, settle: 0.5) }
    tap(.select, settle: 2)
    XCTAssertTrue(app.staticTexts["player.tracksPanel"].waitForExistence(timeout: 10))

    tap(.menu, settle: 1.5)
    XCTAssertFalse(app.staticTexts["player.tracksPanel"].exists, "Back must close the panel first")
    XCTAssertTrue(app.buttons["Playback position"].exists, "closing the panel must leave the controls up")

    tap(.menu, settle: 1.5)
    XCTAssertFalse(
      app.buttons["Playback position"].isHittable,
      "Back with the controls up and the panel closed must hide the controls")

    tap(.menu, settle: 3)
    XCTAssertFalse(app.buttons["Playback position"].exists, "Back with the controls hidden must leave the player")
  }
}
