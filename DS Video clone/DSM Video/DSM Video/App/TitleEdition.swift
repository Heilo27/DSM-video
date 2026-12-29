import SwiftUI

enum TitleEdition {
  nonisolated static let known = ["TV Edit"]

  nonisolated static func split(_ title: String) -> (title: String, edition: String?) {
    for edition in known {
      let suffix = " (\(edition))"
      if title.hasSuffix(suffix), title.count > suffix.count {
        return (String(title.dropLast(suffix.count)), edition)
      }
    }
    return (title, nil)
  }
}

enum EpisodeVersions {
  enum Next: Equatable {
    case episode(Int)
    case seasonEnd
    case none
  }

  static func next(after index: Int, in episodes: [ItemSummary]) -> Next {
    guard episodes.indices.contains(index) else { return .none }
    let current = episodes[index]
    guard let following = episodes.indices.first(where: {
      $0 > index && !isSameEpisode(episodes[$0], current)
    }) else { return .seasonEnd }
    return version(of: following, edition: edition(of: current), in: episodes).map(Next.episode) ?? .none
  }

  static func first(in episodes: [ItemSummary], sameVersionAs current: ItemSummary?) -> Int? {
    episodes.isEmpty ? nil : version(of: 0, edition: current.flatMap(edition(of:)), in: episodes)
  }

  static func oneVersionOfEach(_ episodes: [ItemSummary]) -> [Int] {
    guard episodes.contains(where: { edition(of: $0) != nil }) else { return Array(episodes.indices) }
    let latest = episodes
      .filter { ($0.progress?.positionSeconds ?? 0) > 0 }
      .max { ($0.progress?.updatedAt ?? "") < ($1.progress?.updatedAt ?? "") }
    let wanted = latest.flatMap(edition(of:))
    return episodes.indices.filter { version(of: $0, edition: wanted, in: episodes) == $0 }
  }

  private static func edition(of episode: ItemSummary) -> String? {
    TitleEdition.split(episode.title).edition
  }

  private static func isSameEpisode(_ a: ItemSummary, _ b: ItemSummary) -> Bool {
    if a.id == b.id { return true }
    guard let number = a.episodeNumber else { return false }
    return number == b.episodeNumber && a.seasonNumber == b.seasonNumber
  }

  private static func version(of index: Int, edition wanted: String?, in episodes: [ItemSummary]) -> Int? {
    let versions = episodes.indices.filter { isSameEpisode(episodes[$0], episodes[index]) }
    return versions.first { edition(of: episodes[$0]) == wanted } ?? (wanted == nil ? versions.first : nil)
  }
}

struct EditionBadge: View {
  let edition: String

  #if os(tvOS)
  private let font = Font.dsTVCaptionEmphasis
  private let inset: CGFloat = 10
  #else
  private let font = Font.caption2.weight(.bold)
  private let inset: CGFloat = 6
  #endif

  var body: some View {
    Text(edition)
      .font(font)
      .foregroundStyle(Color.black)
      .lineLimit(1)
      .fixedSize()
      .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
      .padding(.horizontal, inset)
      .padding(.vertical, 3)
      .background(Capsule().fill(Color.white))
      .accessibilityHidden(true)
  }
}

extension View {
  func editionBadge(for title: String, alignment: Alignment = .topLeading) -> some View {
    overlay(alignment: alignment) {
      if let edition = TitleEdition.split(title).edition {
        EditionBadge(edition: edition).padding(8)
      }
    }
  }
}
