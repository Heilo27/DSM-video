import XCTest

@MainActor
final class ServerUpdateNoticeUITests: XCTestCase {

  private static let oldestPublishedServer = "0.3.0-0043"
  private static let newerThanAnyServer = "99.0.0-0001"
  private static let neverDismissed = ["-dsReel.serverUpdateDismissedFor", "never"]

  private var server: StubServer!

  override func setUp() async throws {
    try await super.setUp()
    continueAfterFailure = false
    server = try StubServer.withProfiles([StubProfile(id: "p-only", name: "Dana", isOwner: true)])
  }

  override func tearDown() async throws {
    server?.stop()
    server = nil
    try await super.tearDown()
  }

  private func serverReports(_ version: String) {
    server.setRoute("/api/v1/version", .init(
      #"{"serverVersion":"\#(version)","minClientVersion":"1.0.0","capabilities":["profiles"]}"#))
  }

  private func title(_ app: XCUIApplication) -> XCUIElement {
    app.staticTexts[UIID.Shared.serverUpdateTitle]
  }

  private func waitUntilVersionWasRead(after earlierReads: Int) {
    let deadline = Date().addingTimeInterval(UITest.launchTimeout)
    while Date() < deadline {
      if server.requests(path: "/api/v1/version").count > earlierReads { return }
      RunLoop.current.run(until: Date().addingTimeInterval(0.2))
    }
    XCTFail("the app never read the server version")
  }

  private func chooseNotNow(_ app: XCUIApplication) {
    let notNow = app.buttons[UIID.Shared.serverUpdateDismiss]
    requireExists(notNow, "Not Now")
    #if os(tvOS)
    let topRowThenDown: [XCUIRemote.Button] = [.up, .up, .up, .down, .down]
    for button in topRowThenDown where !notNow.hasFocus {
      XCUIRemote.shared.press(button)
      RunLoop.current.run(until: Date().addingTimeInterval(0.6))
    }
    XCTAssertTrue(notNow.hasFocus, "the remote cannot reach Not Now")
    capture(app, "server-update-focused")
    XCUIRemote.shared.press(.select)
    #else
    requireHittable(app.buttons[UIID.Shared.serverUpdateDownload], "Download Update")
    requireHittable(notNow, "Not Now")
    notNow.tap()
    #endif
  }

  func testOldServerSuggestsTheUpdateUntilNotNowIsChosen() throws {
    serverReports(Self.oldestPublishedServer)
    let first = UITest.launchAgainst(server, extraArguments: Self.neverDismissed)
    requireExists(title(first), "the server update notice", timeout: UITest.launchTimeout)
    let message = first.staticTexts.matching(
      NSPredicate(format: "label CONTAINS %@", Self.oldestPublishedServer)).firstMatch
    requireExists(message, "the version that the server runs")
    RunLoop.current.run(until: Date().addingTimeInterval(1))
    capture(first, "server-update")
    chooseNotNow(first)
    requireDisappears(title(first), "the server update notice")
    first.terminate()

    let readsBefore = server.requests(path: "/api/v1/version").count
    let second = UITest.launchAgainst(server, resetState: false)
    waitUntilVersionWasRead(after: readsBefore)
    XCTAssertFalse(title(second).waitForExistence(timeout: 5), "Not Now was not remembered")
  }

  func testServerThatIsNotOlderShowsNoNotice() throws {
    serverReports(Self.newerThanAnyServer)
    let app = UITest.launchAgainst(server, extraArguments: Self.neverDismissed)
    waitUntilVersionWasRead(after: 0)
    XCTAssertFalse(title(app).waitForExistence(timeout: 5), "a newer server was called old")
  }
}
