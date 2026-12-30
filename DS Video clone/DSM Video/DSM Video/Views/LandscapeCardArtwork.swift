import SwiftUI

struct LandscapeCardArtwork: View {
  @Environment(AppState.self) private var appState
  let item: ItemSummary
  let width: CGFloat
  let height: CGFloat
  let placeholderIcon: String

  private static let requestWidth = 780

  private var demoPoster: String? {
    appState.isDemoMode ? DemoData.posterAssetNames[item.id] : nil
  }

  var body: some View {
    Group {
      if let demoPoster {
        wholePoster(Image(demoPoster).resizable().scaledToFill(), Image(demoPoster).resizable().scaledToFit())
      } else if let backdropID = item.backdropImageId {
        image(backdropID, kind: .backdrop, whole: false).scaledToFill()
      } else if let posterID = item.posterImageId {
        wholePoster(
          image(posterID, kind: .poster, whole: false).scaledToFill(),
          image(posterID, kind: .poster, whole: true).aspectRatio(2.0 / 3.0, contentMode: .fit))
      } else {
        Rectangle()
          .fill(Color.dsSurfaceHigh)
          .overlay(
            Image(systemName: placeholderIcon)
              .font(.system(size: height / 4))
              .foregroundStyle(.white.opacity(0.3))
          )
      }
    }
    .frame(width: width, height: height)
    .clipped()
    .accessibilityHidden(true)
  }

  private func image(_ id: String, kind: APIClient.ImageKind, whole: Bool) -> AuthenticatedImage {
    AuthenticatedImage(
      url: appState.api.imageURL(id: id, width: Self.requestWidth, kind: kind),
      token: appState.sessionToken,
      usesTunnelCookie: appState.api.usesTunnelCookie,
      showsWholeImage: whole
    )
  }

  private func wholePoster(_ background: some View, _ poster: some View) -> some View {
    ZStack {
      background
        .frame(width: width, height: height)
        .clipped()
        .blur(radius: 24)
        .overlay(Color.black.opacity(0.35))
      poster
        .frame(height: height)
    }
  }
}
