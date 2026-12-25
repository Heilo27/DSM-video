import XCTest

@MainActor
final class ChapterSkipUITests: XCTestCase {

  nonisolated private static let playbackPath = "/api/v1/items/m1/playback"

  private var server: StubServer!

  override func setUp() async throws {
    try await super.setUp()
    continueAfterFailure = false
    server = try StubServer.withProfiles([StubProfile(id: "p-only", name: "Dana", isOwner: true)])
    server.setRoute("/api/v1/items/m1", .init(
      #"{"id":"m1","type":"movie","title":"Stub Movie","year":2020,"durationSeconds":3600,"#
        + #""summary":"A stub.","ageLevel":1,"changeSeq":1}"#))
    let base = server.baseURL
    server.setHandler { request in
      if request.path == Self.playbackPath {
        let start = Self.requestedStart(request)
        let session = "sess_\(Int(start))"
        return .init(
          #"{"kind":"hls","sessionId":"\#(session)","startSeconds":\#(start),"#
            + #""hlsMasterUrl":"\#(base)/api/v1/playback/\#(session)/master.m3u8","#
            + #""resumePositionSeconds":0,"durationSeconds":3600,"chapters":["#
            + #"{"id":0,"title":"One","startSecs":0,"endSecs":600},"#
            + #"{"id":1,"title":"Two","startSecs":600,"endSecs":1800},"#
            + #"{"id":2,"title":"Three","startSecs":1800,"endSecs":3600}]}"#)
      }
      guard request.path.hasPrefix("/api/v1/playback/sess_") else { return nil }
      let file = request.path.split(separator: "/").last.map(String.init) ?? ""
      if file == "master.m3u8" {
        return .init(Data(ConvertingFilmFixture.playlist(segmentCount: 4).utf8),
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

  override func tearDown() async throws {
    server?.stop()
    server = nil
    try await super.tearDown()
  }

  nonisolated private static func requestedStart(_ request: StubServer.Request) -> Double {
    request.query.split(separator: "&").first { $0.hasPrefix("start=") }
      .flatMap { Double($0.dropFirst(6)) } ?? 0
  }

  private func tapNextChapter(_ app: XCUIApplication, at point: CGVector) {
    let next = app.buttons["Next chapter"].firstMatch
    let deadline = Date().addingTimeInterval(20)
    while !(next.exists && next.isHittable), Date() < deadline {
      app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.25)).tap()
      RunLoop.current.run(until: Date().addingTimeInterval(0.6))
    }
    XCTAssertTrue(next.isHittable, "the skip next button is not on screen")
    next.coordinate(withNormalizedOffset: point).tap()
  }

  private func waitForStream(at expected: Double) {
    let deadline = Date().addingTimeInterval(20)
    while Date() < deadline {
      if server.requests(path: Self.playbackPath).map(Self.requestedStart).last == expected { return }
      RunLoop.current.run(until: Date().addingTimeInterval(0.5))
    }
    let starts = server.requests(path: Self.playbackPath).map(Self.requestedStart)
    XCTFail("expected a stream from \(expected) s, the player asked for \(starts)")
  }

  private func openPlayer() -> XCUIApplication {
    let app = UITest.launchAgainst(server)
    requireExists(app.staticTexts["Stub Movie"].firstMatch, "Home", timeout: UITest.launchTimeout)
    app.open(URL(string: "dsvideo://item/m1")!)
    let play = app.buttons[UIID.Detail.playButton]
    requireExists(play, "Play", timeout: UITest.launchTimeout)
    play.tap()
    RunLoop.current.run(until: Date().addingTimeInterval(4))
    return app
  }

  func testSkipNextGoesToEachChapterInTurn() throws {
    let app = openPlayer()
    tapNextChapter(app, at: CGVector(dx: 0.5, dy: 0.5))
    waitForStream(at: 600)
    RunLoop.current.run(until: Date().addingTimeInterval(4))
    capture(app, "second chapter")
    tapNextChapter(app, at: CGVector(dx: 0.5, dy: 0.5))
    waitForStream(at: 1800)
  }

  func testTheEdgesOfTheSkipNextButtonTakeTheTap() throws {
    let app = openPlayer()
    tapNextChapter(app, at: CGVector(dx: 0.1, dy: 0.5))
    waitForStream(at: 600)
    RunLoop.current.run(until: Date().addingTimeInterval(4))
    tapNextChapter(app, at: CGVector(dx: 0.5, dy: 0.9))
    waitForStream(at: 1800)
  }
}
