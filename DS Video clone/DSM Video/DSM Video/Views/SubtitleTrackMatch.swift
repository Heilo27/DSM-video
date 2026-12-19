import AVFoundation

enum SubtitleTrackMatch {
    static func metadata(for option: AVMediaSelectionOption, in subtitles: [Subtitle]) -> Subtitle? {
        let optForced = option.hasMediaCharacteristic(.containsOnlyForcedSubtitles)
        let optLang = (option.extendedLanguageTag ?? option.locale?.identifier ?? "").lowercased()
        func langMatches(_ meta: Subtitle) -> Bool {
            let m = meta.language.lowercased()
            guard m != "und", !m.isEmpty, !optLang.isEmpty else { return true }
            return optLang == m || optLang.hasPrefix(m + "-") || m.hasPrefix(optLang)
        }
        if let byName = subtitles.first(where: { !$0.isImage && $0.name == option.displayName }) {
            return byName
        }
        return subtitles.first {
            !$0.isImage && $0.forced == optForced && langMatches($0)
        }
    }
}

enum TrackNaming {
    static func name(for option: AVMediaSelectionOption, position: Int) -> String {
        guard isUntagged(option) else { return option.displayName }
        return "Track \(position)"
    }

    private static func isUntagged(_ option: AVMediaSelectionOption) -> Bool {
        let tag = (option.extendedLanguageTag ?? option.locale?.identifier ?? "").lowercased()
        guard tag.isEmpty || tag == "und" else { return false }
        let titles = AVMetadataItem.metadataItems(
            from: option.commonMetadata, filteredByIdentifier: .commonIdentifierTitle)
        return titles.isEmpty
    }
}
