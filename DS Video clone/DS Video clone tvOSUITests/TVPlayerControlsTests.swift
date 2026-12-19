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
    Thread.sleep(forTimeInterval: 6)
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
    XCTAssertTrue(scrubber.hasFocus, "the scrubber must hold focus when the controls appear")
    let before = seconds(of: (scrubber.value as? String) ?? "")
    XCTAssertNotNil(before, "the scrubber exposed no readable position")
    tap(.right)
    let after = seconds(of: (scrubber.value as? String) ?? "")
    XCTAssertNotNil(after)
    if let before, let after {
      XCTAssertGreaterThan(after, before, "Right on the scrubber must move the position forward")
    }
  }

  func testDownThenRightReachesSubtitlesAndAudioAndSelectOpensThePanel() {
    let app = openPlayer()
    XCTAssertTrue(app.buttons["Playback position"].waitForExistence(timeout: 20))
    tap(.down)
    var reached = false
    for _ in 0..<10 {
      if let element = focusedElement(app), element.label == "Subtitles and Audio" {
        reached = true
        break
      }
      tap(.right)
    }
    XCTAssertTrue(reached, "Down then Right never reached Subtitles and Audio")
    tap(.select, settle: 2)
    XCTAssertTrue(
      app.staticTexts["Subtitles and Audio"].waitForExistence(timeout: 10),
      "Select on Subtitles and Audio did not open the panel")
    XCTAssertFalse(app.buttons["Done"].exists, "the panel must not carry a Done button")
  }

  func testBackClosesThePanelThenTheControlsThenThePlayer() {
    let app = openPlayer()
    XCTAssertTrue(app.buttons["Playback position"].waitForExistence(timeout: 20))
    tap(.down)
    for _ in 0..<10 {
      if let element = focusedElement(app), element.label == "Subtitles and Audio" { break }
      tap(.right)
    }
    tap(.select, settle: 2)
    XCTAssertTrue(app.staticTexts["Subtitles and Audio"].waitForExistence(timeout: 10))

    tap(.menu, settle: 1.5)
    XCTAssertFalse(app.staticTexts["Subtitles and Audio"].exists, "Back must close the panel first")
    XCTAssertTrue(app.buttons["Playback position"].exists, "closing the panel must leave the controls up")

    tap(.menu, settle: 1.5)
    XCTAssertFalse(
      app.buttons["Playback position"].isHittable,
      "Back with the controls up and the panel closed must hide the controls")

    tap(.menu, settle: 3)
    XCTAssertFalse(app.buttons["Playback position"].exists, "Back with the controls hidden must leave the player")
  }
}
