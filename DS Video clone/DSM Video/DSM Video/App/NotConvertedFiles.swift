import Foundation

enum NotConvertedText {
  static let title = "Files Not Converted"
  static let intro = "The server converts these files while you watch, so they can take longer to start."
  static let loadFailed = "Couldn't load the list"
  static let retry = "Try Again"
}

enum NotConvertedReason: String, CaseIterable, Identifiable {
  case pictureSubtitles = "picture_subtitles"
  case duplicate
  case checkFailed = "check_failed"
  case unreadable
  case noFreeName = "no_free_name"
  case other

  var id: String { rawValue }

  init(code: String?) {
    self = code.flatMap(Self.init(rawValue:)) ?? .other
  }

  var title: String {
    switch self {
    case .pictureSubtitles: "Picture Subtitles"
    case .duplicate: "Duplicate Files"
    case .checkFailed: "Conversion Failed"
    case .unreadable: "Unreadable Files"
    case .noFreeName: "Too Many Versions"
    case .other: "Other"
    }
  }

  var explanation: String {
    switch self {
    case .pictureSubtitles: "The subtitles are pictures. A converted file would lose them, so the server keeps the original."
    case .duplicate: "The folder already has a converted copy of the same video. Keep the MP4. You can delete the other file."
    case .checkFailed: "The server could not make a complete copy, so it kept the original."
    case .unreadable: "The server could not read the video, so it does not play. The file may be damaged."
    case .noFreeName: "The folder already has too many versions of this video with the same name."
    case .other: "The server kept the original file."
    }
  }
}

struct NotConvertedGroup: Identifiable, Equatable {
  let reason: NotConvertedReason
  let files: [NormalizeStatusResponse.Entry]

  var id: String { reason.id }

  static func groups(from entries: [NormalizeStatusResponse.Entry]) -> [NotConvertedGroup] {
    let byReason = Dictionary(grouping: entries) { NotConvertedReason(code: $0.code) }
    return NotConvertedReason.allCases.compactMap { reason in
      guard let files = byReason[reason] else { return nil }
      return NotConvertedGroup(
        reason: reason,
        files: files.sorted { $0.fileName.localizedStandardCompare($1.fileName) == .orderedAscending })
    }
  }
}
