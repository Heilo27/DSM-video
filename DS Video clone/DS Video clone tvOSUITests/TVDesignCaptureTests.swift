import XCTest

final class TVDesignCaptureTests: XCTestCase {

  override func setUpWithError() throws {
    try super.setUpWithError()
    continueAfterFailure = true
    try XCTSkipUnless(
      ProcessInfo.processInfo.environment["DSVIDEO_DESIGN_CAPTURE"] == "1",
      "set TEST_RUNNER_DSVIDEO_DESIGN_CAPTURE=1 to capture design screenshots")
  }

  private func shoot(_ name: String) {
    let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
    attachment.name = name
    attachment.lifetime = .keepAlways
    add(attachment)
  }

  private func tap(_ button: XCUIRemote.Button, times: Int = 1, settle: TimeInterval = 0.6) {
    for _ in 0..<times {
      XCUIRemote.shared.press(button)
      Thread.sleep(forTimeInterval: settle)
    }
  }

  private func focused(_ app: XCUIApplication) -> XCUIElement? {
    let matches = app.descendants(matching: .any)
      .matching(NSPredicate(format: "hasFocus == true"))
    return matches.count > 0 ? matches.element(boundBy: 0) : nil
  }

  private func press(_ button: XCUIRemote.Button, limit: Int, app: XCUIApplication,
                     until reached: (XCUIElement) -> Bool) -> Bool {
    for _ in 0..<limit {
      if let element = focused(app), reached(element) { return true }
      tap(button)
    }
    return focused(app).map(reached) ?? false
  }

  private func launch(_ extra: [String] = []) -> XCUIApplication {
    let app = XCUIApplication()
    app.launchArguments += ["-UITestDemoMode", "-UITestResetState"] + extra
    app.launch()
    XCTAssertTrue(app.wait(for: .runningForeground, timeout: 60))
    return app
  }

  func testCaptureHome() {
    let app = launch()
    XCTAssertTrue(app.buttons["Settings"].waitForExistence(timeout: 30))
    Thread.sleep(forTimeInterval: 3)
    shoot("00-home")
    tap(.down, times: 2, settle: 1.5)
    shoot("00-home-rows")
  }

  func testCaptureSettings() {
    let app = launch()
    let gear = app.buttons["Settings"]
    XCTAssertTrue(gear.waitForExistence(timeout: 30))
    _ = press(.up, limit: 6, app: app) { $0.frame.midY <= gear.frame.maxY }
    let onGear = press(.right, limit: 8, app: app) { $0.label == "Settings" }
      || press(.left, limit: 8, app: app) { $0.label == "Settings" }
    XCTAssertTrue(onGear)
    tap(.select, settle: 2)
    shoot("01-settings-top")
    tap(.down, times: 3)
    tap(.select, settle: 3)
    shoot("02-settings-choosing")
    tap(.menu, settle: 1.5)
    tap(.down, times: 12, settle: 0.4)
    Thread.sleep(forTimeInterval: 1)
    shoot("03-settings-bottom")
  }

  private func reachNorthernRoute(_ app: XCUIApplication) {
    tap(.down)
    let onEpisode = press(.right, limit: 8, app: app) { $0.label.contains("Northern Route") }
    XCTAssertTrue(onEpisode, "episode card unreachable")
  }

  func testCaptureShow() {
    let app = launch(["-DSShotScreen", "showDetail"])
    Thread.sleep(forTimeInterval: 6)
    shoot("04-show-detail")
    reachNorthernRoute(app)
    Thread.sleep(forTimeInterval: 1)
    shoot("05-show-episodes")
  }

  func testCaptureEpisode() {
    let app = launch(["-DSShotScreen", "showDetail"])
    Thread.sleep(forTimeInterval: 6)
    reachNorthernRoute(app)
    tap(.select, settle: 4)
    shoot("06-episode-detail")
  }

  func testCapturePlayer() {
    let app = launch(["-DSShotScreen", "showDetail"])
    Thread.sleep(forTimeInterval: 6)
    tap(.select, settle: 9)
    tap(.up, settle: 0.8)
    shoot("07-player-controls")
    tap(.down, settle: 0.5)
    tap(.right, times: 3, settle: 0.5)
    shoot("08-player-top-row")
    tap(.select, settle: 2)
    shoot("09-player-tracks")
  }
}
