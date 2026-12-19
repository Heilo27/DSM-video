import XCTest

final class TVDiagnosticLogTests: XCTestCase {

  override func setUp() {
    super.setUp()
    continueAfterFailure = false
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
      XCUIRemote.shared.press(button)
      Thread.sleep(forTimeInterval: 0.6)
    }
    return focused(app).map(reached) ?? false
  }

  func testLogOpensFullScreenAndEveryEntryIsReachable() {
    let app = XCUIApplication()
    app.launchArguments += ["-UITestDemoMode", "-UITestResetState", "-UITestDiagnosticFixture"]
    app.launch()
    XCTAssertTrue(app.wait(for: .runningForeground, timeout: 60))

    let gear = app.buttons["Settings"]
    XCTAssertTrue(gear.waitForExistence(timeout: 30), "Settings button missing")
    _ = press(.up, limit: 6, app: app) { $0.frame.midY <= gear.frame.maxY }
    let onGear = press(.right, limit: 8, app: app) { $0.label == "Settings" }
      || press(.left, limit: 8, app: app) { $0.label == "Settings" }
    XCTAssertTrue(onGear, "Settings unreachable")
    XCUIRemote.shared.press(.select)

    let row = app.descendants(matching: .any)["settings.diagnosticLog"].firstMatch
    let onRow = press(.down, limit: 20, app: app) {
      $0.identifier == "settings.diagnosticLog" || $0.label.contains("Diagnostic Log")
        || (row.exists && $0.frame.contains(CGPoint(x: row.frame.midX, y: row.frame.midY)))
    }
    XCTAssertTrue(onRow, "Diagnostic Log row unreachable")
    XCUIRemote.shared.press(.select)

    let entry = app.descendants(matching: .any)
      .matching(identifier: "diagnostics.entry").firstMatch
    XCTAssertTrue(entry.waitForExistence(timeout: 10), "log did not open")
    Thread.sleep(forTimeInterval: 1)
    let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
    shot.name = "diagnostic-log"
    shot.lifetime = .keepAlways
    add(shot)

    let screen = app.windows.firstMatch.frame.width
    XCTAssertGreaterThan(entry.frame.width, screen * 0.8, "log is confined to a panel")

    XCTAssertTrue(
      press(.down, limit: 50, app: app) {
        $0.identifier == "diagnostics.entry" && $0.label.contains("#40")
      }, "oldest entry unreachable")

    XCUIRemote.shared.press(.menu)
    XCTAssertTrue(row.waitForExistence(timeout: 10), "Back did not return to Settings")
  }
}
