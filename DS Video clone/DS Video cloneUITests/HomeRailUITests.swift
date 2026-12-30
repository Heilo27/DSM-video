import XCTest

@MainActor
final class HomeRailUITests: XCTestCase {

  private var server: StubServer!

  override func setUp() async throws {
    try await super.setUp()
    continueAfterFailure = false
    server = try StubServer.withProfiles([StubProfile(id: "p-only", name: "Dana", isOwner: true)])
    let films = (1...9).map { number in
      #"{"id":"m\#(number)","type":"movie","title":"Film \#(number)","year":2020,"durationSeconds":7200,"#
        + #""addedAt":"2026-01-01T00:00:00Z","ageLevel":1,"libraryId":"lib1","changeSeq":1}"#
    }.joined(separator: ",")
    server.setRoute("/api/v1/just-added", .init(#"{"items":[\#(films)]}"#))
  }

  override func tearDown() async throws {
    server?.stop()
    server = nil
    try await super.tearDown()
  }

  func testASmallSwipeLeavesACardAtTheLeftMargin() throws {
    let app = UITest.launchAgainst(server)
    let title = app.staticTexts["Just Added"].firstMatch
    requireExists(title, "Just Added", timeout: UITest.launchTimeout)
    let cards = app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH 'Film '"))
    requireExists(cards.firstMatch, "the first card")
    let margin = title.frame.minX
    XCTAssertEqual(cards.firstMatch.frame.minX, margin, accuracy: 1)
    for distance in [15.0, 45.0] {
      let start = cards.element(boundBy: 1).coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
      start.press(forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: -distance, dy: 0)),
                  withVelocity: .slow, thenHoldForDuration: 0.3)
      RunLoop.current.run(until: Date().addingTimeInterval(1.5))
      let edges = cards.allElementsBoundByIndex.map(\.frame.minX)
      XCTAssertTrue(edges.contains { abs($0 - margin) <= 1 }, "No card is at the margin \(margin): \(edges)")
    }
    capture(app, "home rails")
  }
}
