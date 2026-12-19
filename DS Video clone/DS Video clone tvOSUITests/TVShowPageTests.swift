import XCTest

final class TVShowPageTests: XCTestCase {

  private let resumeID = "showPage.resume"
  private let seasonOneTabID = "showPage.season.0"
  private let seasonTwoTabID = "showPage.season.1"
  private let moreID = "showPage.more"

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

  private func waitForFocusInside(_ id: String, in app: XCUIApplication, timeout: TimeInterval = 10) -> Bool {
    let target = element(app, id)
    let focused = app.descendants(matching: .any).matching(NSPredicate(format: "hasFocus == true"))
    let deadline = Date().addingTimeInterval(timeout)
    while Date() < deadline {
      if target.exists, focused.count > 0 {
        let frame = target.frame
        let focusedFrame = focused.element(boundBy: 0).frame
        if frame.contains(focusedFrame) && focusedFrame.width > 0 { return true }
      }
      Thread.sleep(forTimeInterval: 0.3)
    }
    return false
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

  func testSynopsisIsOnThePage() {
    let app = launchShowPage()
    let synopsis = element(app, "showPage.synopsis")
    XCTAssertTrue(synopsis.waitForExistence(timeout: 30), "The show's synopsis is not on the page")
    XCTAssertFalse(synopsis.label.isEmpty, "The synopsis element has no text")
  }

  func testMoreControlIsReachableAndOffersFixShowInfo() {
    let app = launchShowPage()
    XCTAssertTrue(element(app, resumeID).waitForExistence(timeout: 30), "Resume button never appeared")
    XCTAssertTrue(waitForFocus(resumeID, in: app))

    XCUIRemote.shared.press(.right)
    XCTAssertTrue(waitForFocusInside(moreID, in: app), "Right from Resume should reach More; focused=\(focusedIdentifier(app))")
    XCUIRemote.shared.press(.select)

    let fixInfo = app.buttons["Fix Show Info"]
    XCTAssertTrue(
      fixInfo.waitForExistence(timeout: 10) || element(app, "showPage.fixInfo").exists,
      "Fix Show Info is not offered behind More"
    )
  }

  func testUpFromTheShelfLandsOnTheSelectedSeasonTab() {
    let app = launchShowPage()
    XCTAssertTrue(element(app, resumeID).waitForExistence(timeout: 30), "Resume button never appeared")
    XCTAssertTrue(waitForFocus(resumeID, in: app))

    XCUIRemote.shared.press(.down)
    Thread.sleep(forTimeInterval: 0.8)
    XCUIRemote.shared.press(.up)
    XCTAssertTrue(
      waitForFocus(seasonOneTabID, in: app),
      "Up from the shelf with season 1 selected should land on its tab; focused=\(focusedIdentifier(app))"
    )

    XCUIRemote.shared.press(.right)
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

    XCUIRemote.shared.press(.down)
    Thread.sleep(forTimeInterval: 0.8)
    XCUIRemote.shared.press(.up)
    XCTAssertTrue(
      waitForFocus(seasonTwoTabID, in: app),
      "Up from the shelf with season 2 selected should land on its tab, not a neighbor; focused=\(focusedIdentifier(app))"
    )
  }
}
