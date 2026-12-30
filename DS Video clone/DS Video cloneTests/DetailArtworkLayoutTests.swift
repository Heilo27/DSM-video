import CoreGraphics
import Testing

@testable import DSM_Video

struct DetailArtworkLayoutTests {

  @Test func aPortraitPhoneShowsTheWholePictureAtFullWidth() {
    #expect(DetailArtworkLayout.artHeight(in: CGSize(width: 402, height: 690)) == 402 * 9.0 / 16)
  }

  @Test func aPortraitTabletShowsTheWholePictureAtFullWidth() {
    #expect(DetailArtworkLayout.artHeight(in: CGSize(width: 834, height: 1090)) == 834 * 9.0 / 16)
  }

  @Test(arguments: [CGSize(width: 1210, height: 740), CGSize(width: 874, height: 320)])
  func aWideScreenKeepsRoomForTheDetails(size: CGSize) {
    let art = DetailArtworkLayout.artHeight(in: size)
    #expect(art > 0)
    #expect(size.height - art >= min(260, size.height * 0.6))
  }
}
