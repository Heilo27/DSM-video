import UIKit
import XCTest

@MainActor
final class DetailArtworkUITests: XCTestCase {

  private var server: StubServer!

  override func setUp() async throws {
    try await super.setUp()
    continueAfterFailure = false
    server = try StubServer.withProfiles([StubProfile(id: "p-only", name: "Dana", isOwner: true)])
    server.setRoute("/api/v1/items/m1", .init(
      #"{"id":"m1","type":"movie","title":"Stub Movie","year":2020,"durationSeconds":7200,"#
        + #""summary":"A stub.","ageLevel":1,"changeSeq":1,"images":{"backdrop":{"id":"b1"}}}"#))
    let format = UIGraphicsImageRendererFormat()
    format.scale = 1
    let picture = UIGraphicsImageRenderer(size: CGSize(width: 1280, height: 720), format: format).pngData { context in
      UIColor.darkGray.setFill()
      context.fill(CGRect(x: 0, y: 0, width: 1280, height: 720))
      UIColor.red.setFill()
      context.fill(CGRect(x: 0, y: 0, width: 100, height: 720))
      UIColor.blue.setFill()
      context.fill(CGRect(x: 1180, y: 0, width: 100, height: 720))
      UIColor.green.setFill()
      context.cgContext.fillEllipse(in: CGRect(x: 490, y: 210, width: 300, height: 300))
    }
    server.setHandler { request in
      request.path.hasPrefix("/api/v1/images/") ? .init(picture, contentType: "image/png") : nil
    }
  }

  override func tearDown() async throws {
    server?.stop()
    server = nil
    try await super.tearDown()
  }

  func testTheMoviePageShowsBothSidesOfThePicture() throws {
    try openMoviePageAndCheckBothSides()
  }

  func testTheMoviePageOnItsSideShowsBothSidesOfThePicture() throws {
    try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .pad, "The app is upright only on iPhone")
    XCUIDevice.shared.orientation = .landscapeLeft
    defer { XCUIDevice.shared.orientation = .portrait }
    try openMoviePageAndCheckBothSides()
  }

  private func openMoviePageAndCheckBothSides() throws {
    let app = UITest.launchAgainst(server)
    requireExists(app.staticTexts["Stub Movie"].firstMatch, "Home", timeout: UITest.launchTimeout)
    app.open(URL(string: "dsvideo://item/m1")!)
    requireExists(app.buttons[UIID.Detail.playButton], "Play", timeout: UITest.launchTimeout)
    RunLoop.current.run(until: Date().addingTimeInterval(3))
    capture(app, "movie page")
    let image = try XCTUnwrap(XCUIScreen.main.screenshot().image.cgImage)
    let sides = try sharpSides(of: image)
    XCTAssertTrue(sides.left, "The left side of the picture is off the screen")
    XCTAssertTrue(sides.right, "The right side of the picture is off the screen")
  }

  private func sharpSides(of image: CGImage) throws -> (left: Bool, right: Bool) {
    let width = 200
    let height = 200 * image.height / image.width
    var pixels = [UInt8](repeating: 0, count: width * height * 4)
    let context = try XCTUnwrap(CGContext(
      data: &pixels, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
    context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
    var red = 0
    var blue = 0
    for start in stride(from: 0, to: pixels.count, by: 4) {
      if pixels[start] > 220, pixels[start + 1] < 60, pixels[start + 2] < 60 { red += 1 }
      if pixels[start] < 60, pixels[start + 1] < 60, pixels[start + 2] > 220 { blue += 1 }
    }
    return (red > 200, blue > 200)
  }
}
