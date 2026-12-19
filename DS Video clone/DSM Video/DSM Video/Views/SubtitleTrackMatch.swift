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
