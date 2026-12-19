import XCTest

final class TVDetailLoadErrorTests: XCTestCase {

  override func setUp() {
    super.setUp()
    continueAfterFailure = false
  }

  private func openFailingDetail() -> XCUIApplication {
    let app = XCUIApplication()
    app.launchArguments += [
      "-UITestDemoMode", "-UITestResetState", "-DSShotScreen", "movieDetail",
      "-UITestDetailLoadFailsOnce",
    ]
    app.launch()
    XCTAssertTrue(app.wait(for: .runningForeground, timeout: 60), "the tvOS app did not launch")
    return app
  }

  private func waitForFocus(_ element: XCUIElement, timeout: TimeInterval = 15) -> Bool {
    let focused = XCTNSPredicateExpectation(
      predicate: NSPredicate(format: "hasFocus == true"), object: element)
    return XCTWaiter.wait(for: [focused], timeout: timeout) == .completed
  }

  func testFailedLoadShowsMessageAndRetryThatHoldsFocusThenRecovers() {
    let app = openFailingDetail()
    let retry = app.buttons["detail.retry"]
    XCTAssertTrue(retry.waitForExistence(timeout: 30), "A failed detail load offers no Retry button")
    XCTAssertTrue(
      app.staticTexts["Couldn't reach the server."].exists,
      "A failed detail load shows no message")
    XCTAssertTrue(waitForFocus(retry), "Retry did not take focus")

    XCUIRemote.shared.press(.select)

    let play = app.buttons["detail.play"]
    XCTAssertTrue(play.waitForExistence(timeout: 30), "Retry did not load the page")
    XCTAssertFalse(retry.exists, "Retry is still showing after the page loaded")
    XCTAssertTrue(waitForFocus(play), "Play did not take focus after the page loaded")
  }
}
