import XCTest

final class TVShowPageTests: XCTestCase {

  private let resumeID = "showPage.resume"
  private let seasonOneTabID = "showPage.season.0"
  private let seasonTwoTabID = "showPage.season.1"

  override func setUpWithError() throws {
    try super.setUpWithError()
    continueAfterFailure = false
  }

  private func launchShowPage() -> XCUIApplication {
    let app = XCUIApplication()
    app.launchArguments += ["-UITestDemoMode", "-UITestResetState", "-DSShotScreen", "showDetail"]
    app.launch()
    XCTAssertTrue(app.wait(for: .runningForeground, timeout: 60))
    return app
  }

  private func element(_ app: XCUIApplication, _ id: String) -> XCUIElement {
    app.descendants(matching: .any).matching(identifier: id).firstMatch
  }

  private func focusedIdentifier(_ app: XCUIApplication) -> String {
    let matches = app.descendants(matching: .any).matching(NSPredicate(format: "hasFocus == true"))
    return matches.count > 0 ? matches.element(boundBy: 0).identifier : ""
  }

  private func waitForFocus(_ id: String, in app: XCUIApplication, timeout: TimeInterval = 10) -> Bool {
    let deadline = Date().addingTimeInterval(timeout)
    while Date() < deadline {
      if focusedIdentifier(app) == id { return true }
      Thread.sleep(forTimeInterval: 0.3)
    }
    return focusedIdentifier(app) == id
  }

  private func resumeEpisodeCardID(_ resume: XCUIElement) -> String? {
    let label = resume.label
    guard let range = label.range(of: #"E(\d+)"#, options: .regularExpression),
          let number = Int(label[range].dropFirst()) else { return nil }
    return "showPage.episode.\(number - 1)"
  }

  func testResumeHoldsFocusAndDownLandsOnResumeEpisode() throws {
    let app = launchShowPage()
    let resume = element(app, resumeID)
    XCTAssertTrue(resume.waitForExistence(timeout: 30), "Resume button never appeared")
    XCTAssertTrue(waitForFocus(resumeID, in: app), "Resume does not hold focus; focused=\(focusedIdentifier(app))")

    let expected = try XCTUnwrap(resumeEpisodeCardID(resume), "Resume label has no episode number: \(resume.label)")
    XCUIRemote.shared.press(.down)
    XCTAssertTrue(
      waitForFocus(expected, in: app),
      "Down from Resume should land on \(expected); focused=\(focusedIdentifier(app))"
    )
  }

  func testAnotherSeasonCanBeSelectedWithTheRemote() {
    let app = launchShowPage()
    XCTAssertTrue(element(app, resumeID).waitForExistence(timeout: 30), "Resume button never appeared")
    XCTAssertTrue(waitForFocus(resumeID, in: app))

    XCUIRemote.shared.press(.down)
    Thread.sleep(forTimeInterval: 0.8)
    XCUIRemote.shared.press(.up)
    var landedOnTabs = false
    let landing = Date().addingTimeInterval(10)
    while Date() < landing, !landedOnTabs {
      landedOnTabs = [seasonOneTabID, seasonTwoTabID].contains(focusedIdentifier(app))
      if !landedOnTabs { Thread.sleep(forTimeInterval: 0.3) }
    }
    XCTAssertTrue(landedOnTabs, "Up from the episode shelf should land on the season tabs; focused=\(focusedIdentifier(app))")

    if focusedIdentifier(app) == seasonOneTabID {
      XCUIRemote.shared.press(.right)
    }
    XCTAssertTrue(waitForFocus(seasonTwoTabID, in: app), "Season 2 tab should be reachable; focused=\(focusedIdentifier(app))")
    XCUIRemote.shared.press(.select)

    let fourth = element(app, "showPage.episode.3")
    let fifth = element(app, "showPage.episode.4")
    let deadline = Date().addingTimeInterval(10)
    while Date() < deadline, !(fourth.exists && !fifth.exists) {
      Thread.sleep(forTimeInterval: 0.3)
    }
    XCTAssertTrue(fourth.exists, "Season 2's fourth episode never appeared")
    XCTAssertFalse(fifth.exists, "Season 2 has four episodes, but a fifth card is still showing")
  }
}
