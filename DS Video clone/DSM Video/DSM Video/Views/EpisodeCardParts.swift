import SwiftUI

enum EpisodeText {
  static func number(for episode: ItemSummary, fallback: Int) -> Int {
    episode.episodeNumber ?? fallback
  }

  static func progressDescription(for episode: ItemSummary) -> String? {
    switch PlaybackProgress.cardIndicator(for: episode.progress) {
    case .watchedBadge: return "Watched"
    case .bar(let fraction): return "\(Int(fraction * 100)) percent watched"
    case .none: return nil
    }
  }

  static func accessibilityLabel(for episode: ItemSummary, fallbackNumber: Int) -> String {
    var parts = ["Episode \(number(for: episode, fallback: fallbackNumber))", episode.title]
    if let seconds = episode.durationSeconds, seconds > 0 { parts.append(RunLength.text(seconds: seconds)) }
    if let progress = progressDescription(for: episode) { parts.append(progress) }
    return parts.joined(separator: ", ")
  }
}

enum ShowSynopsis {
  static func text(_ raw: String?) -> String? {
    guard let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else { return nil }
    return trimmed
  }
}

struct EpisodeArtwork: View {
  @Environment(AppState.self) private var appState
  let episode: ItemSummary
  let placeholderSize: CGFloat

  var body: some View {
    if appState.isDemoMode, let assetName = DemoData.posterAssetNames[episode.id] {
      Image(assetName)
        .resizable()
        .scaledToFill()
    } else if let posterID = episode.posterImageId {
      AuthenticatedImage(
        url: appState.api.imageURL(id: posterID, width: 640),
        token: appState.sessionToken,
        usesTunnelCookie: appState.api.usesTunnelCookie
      )
      .scaledToFill()
    } else {
      Image(systemName: "play.fill")
        .font(.system(size: placeholderSize))
        .foregroundStyle(Color.dsTextMuted)
    }
  }
}

#if !os(tvOS)
struct EpisodeThumbnail: View {
  let episode: ItemSummary
  let fallbackNumber: Int

  private var indicator: PlaybackProgress.CardIndicator {
    PlaybackProgress.cardIndicator(for: episode.progress)
  }

  var body: some View {
    Color.dsSurfaceHigh
      .aspectRatio(16.0 / 9.0, contentMode: .fit)
      .overlay { EpisodeArtwork(episode: episode, placeholderSize: 24) }
      .overlay(alignment: .topLeading) {
        Text("E\(EpisodeText.number(for: episode, fallback: fallbackNumber))")
          .font(.caption2.weight(.semibold).monospacedDigit())
          .foregroundStyle(Color.white)
          .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
          .padding(.horizontal, 6)
          .padding(.vertical, 2)
          .background(Capsule().fill(Color.black.opacity(0.8)))
          .padding(6)
      }
      .editionBadge(for: episode.title, alignment: .bottomLeading)
      .overlay(alignment: .bottom) {
        if case .bar(let fraction) = indicator {
          Rectangle()
            .fill(Color.dsBackground.opacity(0.7))
            .frame(height: 4)
            .overlay(alignment: .leading) {
              GeometryReader { proxy in
                Rectangle()
                  .fill(Color.dsProgress)
                  .frame(width: proxy.size.width * fraction)
              }
            }
        }
      }
      .clipShape(RoundedRectangle(cornerRadius: .dsRadiusMd, style: .continuous))
      .cardWatchedBadge(indicator, size: .compact)
  }
}
#endif
