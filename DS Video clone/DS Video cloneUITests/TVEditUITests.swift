import UIKit
import XCTest

@MainActor
final class TVEditUITests: XCTestCase {

  private var server: StubServer!

  override func setUp() async throws {
    try await super.setUp()
    continueAfterFailure = false
    server = try StubServer.withProfiles([StubProfile(id: "p-only", name: "Dana", isOwner: true)])
    let films = [("m1", "Stub Movie"), ("m2", "Stub Movie (TV Edit)")].map { id, title in
      #"{"id":"\#(id)","type":"movie","title":"\#(title)","year":2020,"durationSeconds":7200,"#
        + #""addedAt":"2026-01-01T00:00:00Z","posterImageId":"\#(id)","ageLevel":1,"libraryId":"lib1","changeSeq":1}"#
    }.joined(separator: ",")
    server.setRoute("/api/v1/items", .init(#"{"total":2,"items":[\#(films)]}"#))
    server.setRoute("/api/v1/just-added", .init(#"{"items":[\#(films)]}"#))
    server.setRoute("/api/v1/sync/items",
      .init(#"{"items":[\#(films)],"nextSeq":1,"hasMore":false,"nextAfterRowid":null}"#))
    server.setRoute("/api/v1/items/m2", .init(
      #"{"id":"m2","type":"movie","title":"Stub Movie (TV Edit)","year":2020,"durationSeconds":7200,"#
        + #""summary":"A stub.","ageLevel":1,"changeSeq":1}"#))
    let poster = UIGraphicsImageRenderer(size: CGSize(width: 342, height: 513)).pngData { context in
      UIColor.systemTeal.setFill()
      context.fill(CGRect(x: 0, y: 0, width: 342, height: 513))
    }
    server.setHandler { request in
      request.path.hasPrefix("/api/v1/images/") ? .init(poster, contentType: "image/png") : nil
    }
  }

  override func tearDown() async throws {
    server?.stop()
    server = nil
    try await super.tearDown()
  }

  private func card(_ app: XCUIApplication, _ label: String) -> XCUIElement {
    app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", label)).firstMatch
  }

  func testTheTVEditStandsBesideTheOriginalAndOpensItsOwnPage() throws {
    let app = UITest.launchAgainst(server)
    let original = card(app, "Stub Movie, 2020")
    let edit = card(app, "Stub Movie (TV Edit), 2020")
    requireExists(original, "the original", timeout: UITest.launchTimeout)
    requireExists(edit, "the TV Edit")
    XCTAssertEqual(original.frame.midY, edit.frame.midY, accuracy: 1)
    RunLoop.current.run(until: Date().addingTimeInterval(2))
    capture(app, "side by side")
    edit.tap()
    requireExists(app.staticTexts["Stub Movie (TV Edit)"].firstMatch, "the TV Edit page")
    capture(app, "TV Edit page")
  }
}
