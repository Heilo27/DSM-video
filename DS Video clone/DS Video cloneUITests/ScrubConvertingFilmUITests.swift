import XCTest

@MainActor
final class ScrubConvertingFilmUITests: XCTestCase {

  nonisolated private static let filmSeconds = 3600
  nonisolated private static let convertedSegments = 4
  nonisolated private static let playbackPath = "/api/v1/items/m1/playback"

  private var server: StubServer!

  override func setUp() async throws {
    try await super.setUp()
    continueAfterFailure = false
    server = try StubServer.withProfiles([StubProfile(id: "p-only", name: "Dana", isOwner: true)])
    server.setRoute("/api/v1/items/m1", .init(
      #"{"id":"m1","type":"movie","title":"Stub Movie","year":2020,"durationSeconds":3600,"#
        + #""summary":"A stub.","ageLevel":1,"changeSeq":1}"#))
  }

  override func tearDown() async throws {
    server?.stop()
    server = nil
    try await super.tearDown()
  }

  private func serveConvertingFilm(savedPosition: Int) {
    let base = server.baseURL
    server.setHandler { request in
      if request.path == Self.playbackPath {
        let start = Self.requestedStart(request)
        let session = "sess_\(Int(start))"
        return .init(
          #"{"kind":"hls","sessionId":"\#(session)","startSeconds":\#(start),"#
            + #""hlsMasterUrl":"\#(base)/api/v1/playback/\#(session)/master.m3u8","#
            + #""resumePositionSeconds":\#(savedPosition),"durationSeconds":\#(Self.filmSeconds)}"#)
      }
      guard request.path.hasPrefix("/api/v1/playback/sess_") else { return nil }
      let file = request.path.split(separator: "/").last.map(String.init) ?? ""
      if file == "master.m3u8" {
        return .init(Data(ConvertingFilmFixture.playlist(segmentCount: Self.convertedSegments).utf8),
                     contentType: "application/vnd.apple.mpegurl")
      }
      if file == "init.mp4" {
        return .init(ConvertingFilmFixture.initSegment, contentType: "video/mp4")
      }
      if file.hasPrefix("segment_"), let index = Int(file.dropFirst(8).dropLast(4)),
         ConvertingFilmFixture.segments.indices.contains(index) {
        return .init(ConvertingFilmFixture.segments[index], contentType: "video/mp4")
      }
      return nil
    }
  }

  nonisolated private static func requestedStart(_ request: StubServer.Request) -> Double {
    request.query.split(separator: "&").first { $0.hasPrefix("start=") }
      .flatMap { Double($0.dropFirst(6)) } ?? 0
  }

  private var requestedStarts: [Double] {
    server.requests(path: Self.playbackPath).map(Self.requestedStart)
  }

  private func openPlayer() -> XCUIApplication {
    let app = UITest.launchAgainst(server)
    requireExists(app.staticTexts["Stub Movie"].firstMatch, "Home", timeout: UITest.launchTimeout)
    app.open(URL(string: "dsvideo://item/m1")!)
    let play = app.buttons[UIID.Detail.playButton]
    requireExists(play, "Play", timeout: UITest.launchTimeout)
    play.tap()
    return app
  }

  private func slider(_ app: XCUIApplication) -> XCUIElement {
    let slider = app.sliders["Playback position"]
    if !slider.waitForExistence(timeout: 2) || !slider.isHittable {
      app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.25)).tap()
    }
    requireExists(slider, "the playback slider")
    return slider
  }

  private func shownSeconds(_ app: XCUIApplication) -> Int {
    let value = slider(app).value as? String ?? ""
    let clock = value.components(separatedBy: " of ").first ?? ""
    return clock.split(separator: ":").compactMap { Int($0) }.reduce(0) { $0 * 60 + $1 }
  }

  private func waitForShownSeconds(_ app: XCUIApplication, atLeast floor: Int, _ what: String) {
    let deadline = Date().addingTimeInterval(20)
    var shown = -1
    while Date() < deadline {
      shown = shownSeconds(app)
      if shown >= floor { return }
      RunLoop.current.run(until: Date().addingTimeInterval(0.5))
    }
    XCTFail("\(what): the player shows \(shown) s, expected at least \(floor) s")
  }

  func testScrubPastTheConvertedPartPlaysFromThatPoint() throws {
    serveConvertingFilm(savedPosition: 0)
    let app = openPlayer()
    waitForShownSeconds(app, atLeast: 2, "playback did not start")
    slider(app).adjust(toNormalizedSliderPosition: 0.5)
    RunLoop.current.run(until: Date().addingTimeInterval(4))
    let start = try XCTUnwrap(requestedStarts.last)
    XCTAssertGreaterThan(start, 1200, "the server was not asked for the scrub point: \(requestedStarts)")
    waitForShownSeconds(app, atLeast: Int(start) + 3, "the film did not play from the scrub point")
    capture(app, "scrubbed")
    XCTAssertEqual(requestedStarts.count, 2, "one scrub makes one new stream: \(requestedStarts)")
  }

  func testSavedPlaceOpensThereWhileTheFilmConverts() throws {
    serveConvertingFilm(savedPosition: 900)
    let app = openPlayer()
    waitForShownSeconds(app, atLeast: 903, "the film did not open at the saved place")
    XCTAssertEqual(requestedStarts, [0, 900])
  }
}
