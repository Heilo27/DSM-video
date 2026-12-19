#if os(tvOS)
import AVFoundation
import SwiftUI

struct TVTracksPanel: View {
    let player: AVPlayer
    let chapters: [Chapter]
    let subtitles: [Subtitle]
    let initialOffset: Double
    let onOffsetChange: (Double) -> Void
    let onSeekToChapter: (Double) -> Void
    let onClose: () -> Void

    enum Row: Hashable {
        case subtitleOff
        case subtitle(Int)
        case timing
        case audio(Int)
        case noAudio
        case chapter(Int)
    }

    @FocusState private var panelFocus: Row?
    @State private var subtitleGroup: AVMediaSelectionGroup?
    @State private var audioGroup: AVMediaSelectionGroup?
    @State private var currentSelection: AVMediaSelection?
    @State private var isLoading = true
    @State private var offset: Double = 0

    private static let offsetStep = 0.5
    private static let offsetLimit = 10.0
    private static let preferredAudioKey = "dsReel.preferredAudioLanguage"

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Subtitles and Audio")
                .font(.dsTVLargeTitle)
                .foregroundStyle(Color.dsTextPrimary)
                .padding(.bottom, 28)
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("player.tracksPanel")
            if isLoading {
                ProgressView()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        subtitleSection
                        audioSection
                        chapterSection
                    }
                    .padding(.vertical, DSTVFocusLook.focusHeadroom)
                }
                .scrollClipDisabled()
            }
        }
        .padding(.horizontal, 48)
        .padding(.top, 60)
        .padding(.bottom, 60)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Color.dsSurface)
        .task { await load() }
        .accessibilityElement(children: .contain)
    }

    private var subtitleOptions: [AVMediaSelectionOption] {
        subtitleGroup?.options ?? []
    }

    private var imageSubtitles: [Subtitle] {
        subtitles.filter { $0.isImage }
    }

    private func isSelected(_ option: AVMediaSelectionOption, in group: AVMediaSelectionGroup) -> Bool {
        currentSelection?.selectedMediaOption(in: group) == option
    }

    @ViewBuilder
    private func sectionHeader(_ title: String) -> some View {
        TVSectionHeader(title: title)
            .padding(.top, 20)
            .padding(.leading, DSTVFocusLook.horizontalInset)
            .accessibilityAddTraits(.isHeader)
    }

    private func trackLabel(_ name: String, detail: String? = nil, selected: Bool) -> some View {
        HStack(spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                Text(name)
                    .lineLimit(1)
                if let detail {
                    Text(detail)
                        .font(.dsTVCaption)
                        .opacity(0.7)
                }
            }
            Spacer(minLength: 16)
            Image(systemName: "checkmark")
                .font(.dsTVHeadline)
                .opacity(selected ? 1 : 0)
                .accessibilityHidden(true)
        }
        .padding(.vertical, 10)
    }

    @ViewBuilder
    private var subtitleSection: some View {
        sectionHeader("Subtitles")
        if subtitleOptions.isEmpty && imageSubtitles.isEmpty {
            emptyLine("No subtitles for this video")
        }
        if let group = subtitleGroup {
            let noneSelected = currentSelection?.selectedMediaOption(in: group) == nil
            Button {
                player.currentItem?.select(nil, in: group)
                currentSelection = player.currentItem?.currentMediaSelection
            } label: {
                trackLabel("Off", selected: noneSelected)
            }
            .dsTVRow()
            .focused($panelFocus, equals: .subtitleOff)
            .accessibilityLabel("Subtitles off")
            .accessibilityAddTraits(noneSelected ? .isSelected : [])

            let indexed = Array(group.options.enumerated())
            let forced = indexed.filter { SubtitleTrackMatch.metadata(for: $0.element, in: subtitles)?.forced == true }
            let full = indexed.filter { SubtitleTrackMatch.metadata(for: $0.element, in: subtitles)?.forced != true }
            ForEach(forced + full, id: \.offset) { index, option in
                let isForced = forced.contains { $0.offset == index }
                let selected = isSelected(option, in: group)
                let name = TrackNaming.name(for: option, position: index + 1)
                Button {
                    player.currentItem?.select(option, in: group)
                    currentSelection = player.currentItem?.currentMediaSelection
                } label: {
                    trackLabel(name, detail: isForced ? "Translation" : nil, selected: selected)
                }
                .dsTVRow()
                .focused($panelFocus, equals: .subtitle(index))
                .accessibilityLabel(name)
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
        ForEach(imageSubtitles, id: \.self) { meta in
            VStack(alignment: .leading, spacing: 4) {
                Text(meta.name)
                    .font(.dsTVHeadline)
                Text("Image subtitles are not supported")
                    .font(.dsTVCaption)
            }
            .foregroundStyle(Color.dsTextMuted)
            .padding(.horizontal, DSTVFocusLook.horizontalInset)
            .padding(.vertical, 10)
            .accessibilityElement(children: .combine)
            .accessibilityLabel("\(meta.name), image subtitles, not supported")
        }
        if !subtitleOptions.isEmpty {
            timingRow
        }
    }

    private var offsetText: String {
        offset == 0 ? "0.0s" : String(format: "%+.1fs", offset)
    }

    private var timingRow: some View {
        Button {
            setOffset(0)
        } label: {
            HStack(spacing: 16) {
                Text("Subtitle Timing")
                Spacer(minLength: 16)
                Image(systemName: "chevron.left")
                    .font(.dsTVCaption)
                    .opacity(0.6)
                    .accessibilityHidden(true)
                Text(offsetText)
                    .monospacedDigit()
                    .frame(minWidth: 96)
                Image(systemName: "chevron.right")
                    .font(.dsTVCaption)
                    .opacity(0.6)
                    .accessibilityHidden(true)
            }
            .padding(.vertical, 10)
        }
        .dsTVRow()
        .focused($panelFocus, equals: .timing)
        .onMoveCommand { direction in
            switch direction {
            case .left: setOffset(offset - Self.offsetStep)
            case .right: setOffset(offset + Self.offsetStep)
            default: break
            }
        }
        .accessibilityLabel("Subtitle Timing, \(String(format: "%.1f", offset)) seconds")
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: setOffset(offset + Self.offsetStep)
            case .decrement: setOffset(offset - Self.offsetStep)
            @unknown default: break
            }
        }
    }

    private func setOffset(_ value: Double) {
        let clamped = min(Self.offsetLimit, max(-Self.offsetLimit, (value * 10).rounded() / 10))
        guard clamped != offset else { return }
        offset = clamped
        onOffsetChange(clamped)
    }

    @ViewBuilder
    private var audioSection: some View {
        sectionHeader("Audio")
        if let group = audioGroup, !group.options.isEmpty {
            ForEach(Array(group.options.enumerated()), id: \.offset) { index, option in
                let selected = isSelected(option, in: group)
                let name = TrackNaming.name(for: option, position: index + 1)
                Button {
                    player.currentItem?.select(option, in: group)
                    currentSelection = player.currentItem?.currentMediaSelection
                    if let lang = option.extendedLanguageTag ?? option.locale?.identifier {
                        UserDefaults.standard.set(lang, forKey: Self.preferredAudioKey)
                    }
                } label: {
                    trackLabel(name, selected: selected)
                }
                .dsTVRow()
                .focused($panelFocus, equals: .audio(index))
                .accessibilityLabel(name)
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        } else {
            emptyLine("No audio tracks for this video")
                .focusable()
                .focused($panelFocus, equals: .noAudio)
        }
    }

    private func emptyLine(_ text: String) -> some View {
        Text(text)
            .font(.dsTVBody)
            .foregroundStyle(Color.dsTextMuted)
            .padding(.horizontal, DSTVFocusLook.horizontalInset)
            .padding(.vertical, 10)
    }

    @ViewBuilder
    private var chapterSection: some View {
        if !chapters.isEmpty {
            sectionHeader("Chapters")
            ForEach(Array(chapters.enumerated()), id: \.offset) { index, chapter in
                Button {
                    onSeekToChapter(chapter.startSecs)
                    onClose()
                } label: {
                    HStack(spacing: 16) {
                        Text(chapter.title)
                            .lineLimit(1)
                        Spacer(minLength: 16)
                        Text(Self.timeText(chapter.startSecs))
                            .font(.dsTVCaption)
                            .monospacedDigit()
                            .opacity(0.7)
                    }
                    .padding(.vertical, 10)
                }
                .dsTVRow()
                .focused($panelFocus, equals: .chapter(index))
            }
        }
    }

    private static func timeText(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds >= 0 else { return "0:00" }
        let total = Int(seconds)
        let h = total / 3600
        let m = (total % 3600) / 60
        let s = total % 60
        if h > 0 { return String(format: "%d:%02d:%02d", h, m, s) }
        return String(format: "%d:%02d", m, s)
    }

    private func load() async {
        offset = initialOffset
        let asset = player.currentItem?.asset
        subtitleGroup = try? await asset?.loadMediaSelectionGroup(for: .legible)
        audioGroup = try? await asset?.loadMediaSelectionGroup(for: .audible)
        currentSelection = player.currentItem?.currentMediaSelection
        isLoading = false
        panelFocus = initialFocus()
    }

    private func initialFocus() -> Row {
        if let group = subtitleGroup,
           let selected = currentSelection?.selectedMediaOption(in: group),
           let index = group.options.firstIndex(of: selected) {
            return .subtitle(index)
        }
        if let audio = currentAudioRow() { return audio }
        return subtitleGroup != nil ? .subtitleOff : .noAudio
    }

    private func currentAudioRow() -> Row? {
        guard let group = audioGroup,
              let selected = currentSelection?.selectedMediaOption(in: group),
              let index = group.options.firstIndex(of: selected) else { return nil }
        return .audio(index)
    }
}
#endif
