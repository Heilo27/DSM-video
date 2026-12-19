import XCTest

final class TVSettingsTests: XCTestCase {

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
      Thread.sleep(forTimeInterval: 0.5)
    }
    return focused(app).map(reached) ?? false
  }

  private func openSettings() -> XCUIApplication {
    let app = XCUIApplication()
    app.launchArguments += ["-UITestDemoMode", "-UITestResetState"]
    app.launch()
    let gear = app.buttons["Settings"]
    XCTAssertTrue(gear.waitForExistence(timeout: 30))
    _ = press(.up, limit: 6, app: app) { $0.frame.midY <= gear.frame.maxY }
    XCTAssertTrue(
      press(.right, limit: 8, app: app) { $0.label == "Settings" }
        || press(.left, limit: 8, app: app) { $0.label == "Settings" })
    XCUIRemote.shared.press(.select)
    XCTAssertTrue(app.buttons["settings.row.textSize"].waitForExistence(timeout: 10))
    return app
  }

  private func waitForFocus(_ identifier: String, _ app: XCUIApplication) -> Bool {
    for _ in 0..<10 {
      if focused(app)?.identifier == identifier { return true }
      Thread.sleep(forTimeInterval: 0.3)
    }
    return false
  }

  func testChangingASettingByRemoteSavesAndBackDoesNot() {
    let app = openSettings()
    let row = app.buttons["settings.row.textSize"]
    XCTAssertTrue(press(.down, limit: 10, app: app) { $0.identifier == "settings.row.textSize" })
    let before = row.label

    XCUIRemote.shared.press(.select)
    XCTAssertTrue(app.buttons["settings.option.1.3"].waitForExistence(timeout: 5), "no options shown")
    let current = app.buttons.matching(
      NSPredicate(format: "identifier BEGINSWITH 'settings.option.' AND isSelected == true")).firstMatch
    XCTAssertTrue(waitForFocus(current.identifier, app), "focus did not open on the current value")

    XCUIRemote.shared.press(.menu)
    XCTAssertTrue(waitForFocus("settings.row.textSize", app), "Back did not return to the row")
    XCTAssertEqual(row.label, before, "Back changed the value")

    XCUIRemote.shared.press(.select)
    let target = before.contains("Extra Large") ? "0.8" : "1.6"
    let name = target == "1.6" ? "Extra Large" : "Small"
    let direction: XCUIRemote.Button = target == "1.6" ? .down : .up
    XCTAssertTrue(press(direction, limit: 5, app: app) { $0.identifier == "settings.option.\(target)" })
    XCUIRemote.shared.press(.select)
    XCTAssertTrue(waitForFocus("settings.row.textSize", app))
    XCTAssertEqual(row.label, "Text Size, \(name)")
  }

  func testBackgroundRowIsNamedSubtitleBackground() {
    let app = openSettings()
    let row = app.buttons["settings.row.background"]
    XCTAssertTrue(row.waitForExistence(timeout: 5), "background row missing")
    XCTAssertTrue(row.label.hasPrefix("Subtitle Background,"), "row reads \(row.label)")
    XCTAssertFalse(app.buttons["Background"].exists)
  }

  func testSignOutAsksFirst() {
    let app = openSettings()
    XCTAssertTrue(press(.down, limit: 16, app: app) { $0.identifier == "settings.signOut" })
    XCUIRemote.shared.press(.select)
    XCTAssertTrue(app.buttons["Cancel"].waitForExistence(timeout: 5), "no confirmation")
    XCUIRemote.shared.press(.menu)
    XCTAssertTrue(app.buttons["settings.signOut"].waitForExistence(timeout: 5), "cancelling signed out")
  }
}
