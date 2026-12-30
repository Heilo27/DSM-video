import CoreGraphics

enum DetailArtworkLayout {
  nonisolated static let artAspect: CGFloat = 16.0 / 9.0

  nonisolated static func artHeight(in size: CGSize) -> CGFloat {
    min(size.width / artAspect, tallestArt(in: size))
  }

  nonisolated static func tallestArt(in size: CGSize) -> CGFloat {
    max(0, size.height - min(max(260, size.height * 0.42), size.height * 0.6))
  }
}
