import SwiftUI

#if os(tvOS)

enum TVArtworkSource: Equatable {
  case asset(String)
  case remote(URL?)
}

enum TVBackdropArt: Equatable {
  case backdrop(TVArtworkSource)
  case poster(TVArtworkSource)
  case missing
}

struct TVArtworkBackdrop: View {
  @Environment(AppState.self) private var appState
  let art: TVBackdropArt

  static let posterWidth: CGFloat = 320
  static let posterHeight: CGFloat = 480

  var body: some View {
    GeometryReader { geo in
      ZStack(alignment: .topLeading) {
        Color.black
        switch art {
        case .backdrop(let source):
          image(source)
            .frame(width: geo.size.width, height: geo.size.height, alignment: .top)
            .clipped()
          scrim
        case .poster(let source):
          image(source)
            .frame(width: geo.size.width, height: geo.size.height)
            .clipped()
            .blur(radius: 60)
            .scaleEffect(1.15)
            .clipped()
          Color.black.opacity(0.45)
          scrim
          sharpPoster(source)
            .frame(width: geo.size.width, height: geo.size.height, alignment: .topTrailing)
        case .missing:
          LinearGradient(
            colors: [Color.dsSurfaceRaised, Color.dsBackground],
            startPoint: .top,
            endPoint: .bottom
          )
          scrim
        }
      }
      .frame(width: geo.size.width, height: geo.size.height)
      .clipped()
    }
    .allowsHitTesting(false)
    .accessibilityHidden(true)
  }

  private func sharpPoster(_ source: TVArtworkSource) -> some View {
    image(source)
      .frame(width: Self.posterWidth, height: Self.posterHeight)
      .clipShape(RoundedRectangle(cornerRadius: DSTVFocusLook.cornerRadius, style: .continuous))
      .shadow(color: .black.opacity(0.55), radius: 28, x: 0, y: 14)
      .padding(.top, .dsSpaceTitleSafe)
      .padding(.trailing, .dsSpaceColossal)
  }

  @ViewBuilder
  private func image(_ source: TVArtworkSource) -> some View {
    switch source {
    case .asset(let name):
      Image(name)
        .resizable()
        .scaledToFill()
    case .remote(let url):
      AuthenticatedImage(
        url: url,
        token: appState.sessionToken,
        usesTunnelCookie: appState.api.usesTunnelCookie
      )
      .scaledToFill()
    }
  }

  private var scrim: some View {
    ZStack {
      LinearGradient(
        stops: [
          .init(color: .black.opacity(0.92), location: 0),
          .init(color: .black.opacity(0.85), location: 0.5),
          .init(color: .black.opacity(0.4), location: 0.75),
          .init(color: .black.opacity(0.1), location: 1)
        ],
        startPoint: .leading,
        endPoint: .trailing
      )
      LinearGradient(
        stops: [
          .init(color: .clear, location: 0.25),
          .init(color: .black.opacity(0.8), location: 0.55),
          .init(color: .black.opacity(0.95), location: 0.8)
        ],
        startPoint: .top,
        endPoint: .bottom
      )
    }
  }
}

#endif
