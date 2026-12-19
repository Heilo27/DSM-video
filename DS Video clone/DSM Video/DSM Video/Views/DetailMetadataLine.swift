import Foundation

enum RunLength {
  static func text(seconds: Int) -> String {
    let hours = seconds / 3600
    let minutes = (seconds % 3600) / 60
    if hours > 0 { return "\(hours)h \(minutes)m" }
    if minutes > 0 { return "\(minutes)m" }
    return "\(seconds)s"
  }
}

enum DetailMetadataLine {
  static let separator = " \u{00B7} "

  static func kicker(forType type: String?) -> String {
    switch type {
    case "tvshow": return "SERIES"
    case "episode": return "EPISODE"
    default: return "FEATURE"
    }
  }

  static func text(for detail: ItemDetail) -> String? {
    var parts: [String] = []
    if let year = detail.year { parts.append(String(year)) }
    if let seconds = detail.durationSeconds, seconds > 0 { parts.append(RunLength.text(seconds: seconds)) }
    if let contentRating = detail.contentRating, !contentRating.isEmpty { parts.append(contentRating) }
    if let starRating = detail.rating, starRating > 0 { parts.append("\u{2605} " + String(format: "%.1f", starRating)) }
    if !detail.qualityBadges.isEmpty { parts.append(detail.qualityBadges.joined(separator: " ")) }
    let genres = detail.genres ?? []
    if !genres.isEmpty { parts.append(genres.prefix(3).joined(separator: ", ")) }
    return parts.isEmpty ? nil : parts.joined(separator: separator)
  }

  static func accessibilityLabel(for detail: ItemDetail) -> String? {
    let genres = detail.genres ?? []
    let badges = detail.qualityBadges
    let label = [
      detail.year.map { String($0) },
      detail.durationSeconds.flatMap { $0 > 0 ? RunLength.text(seconds: $0) : nil },
      detail.contentRating.flatMap { $0.isEmpty ? nil : $0 },
      detail.rating.flatMap { $0 > 0 ? "Rating \(String(format: "%.1f", $0)) out of 10" : nil },
      badges.isEmpty ? nil : badges.joined(separator: ", "),
      genres.isEmpty ? nil : genres.joined(separator: ", ")
    ].compactMap { $0 }.joined(separator: ", ")
    return label.isEmpty ? nil : label
  }
}
