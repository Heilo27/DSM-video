import XCTest

@MainActor
final class NotConvertedFilesUITests: XCTestCase {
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

  func testSettingsListsEachFileWithItsReason() throws {
    server.setRoute("/api/v1/admin/normalize/status", .init(
      #"{"enabled":true,"retired":["#
        + #"{"itemId":"1","code":"duplicate","reason":"x","path":"/v/Stub Show S01E01.mkv"},"#
        + #"{"itemId":"2","code":"picture_subtitles","reason":"x","path":"/v/Stub Film (1999).mkv"},"#
        + #"{"itemId":"3","code":"check_failed","reason":"x","path":"/v/Another Stub Film (2017) with a long name 1080p BluRay.mkv"}]}"#))
    let app = UITest.launchAgainst(server)
    requireExists(app.staticTexts["Stub Movie"].firstMatch, "Home", timeout: UITest.launchTimeout)
    app.buttons["Settings"].firstMatch.tap()
    let row = app.buttons["settings.notConverted"]
    for _ in 0..<6 where !(row.exists && row.isHittable) { app.swipeUp() }
    requireExists(row, "the Files Not Converted row")
    capture(app, "settings-row")
    row.tap()
    requireExists(app.staticTexts["Stub Film (1999).mkv"], "the file name")
    requireExists(app.staticTexts["Stub Show S01E01.mkv"], "the duplicate")
    capture(app, "files-not-converted")
  }
}
