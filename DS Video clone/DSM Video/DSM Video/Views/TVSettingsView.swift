import SwiftUI

#if os(tvOS)

enum TVSettingsRow: String, CaseIterable, Hashable, Identifiable {
  case theme
  case quality
  case speed
  case textSize
  case textColor
  case background
  case switchProfile
  case manageProfiles
  case diagnosticLog
  case signOut

  var id: String { rawValue }

  var title: String {
    switch self {
    case .theme: SettingsText.theme
    case .quality: SettingsText.videoQuality
    case .speed: SettingsText.playbackSpeed
    case .textSize: SettingsText.textSize
    case .textColor: SettingsText.textColor
    case .background: SettingsText.subtitleBackground
    case .switchProfile: SettingsText.switchProfile
    case .manageProfiles: SettingsText.manageProfiles
    case .diagnosticLog: SettingsText.diagnosticLog
    case .signOut: SettingsText.signOut
    }
  }

  var icon: String {
    switch self {
    case .theme: "paintpalette"
    case .quality: "sparkles.tv"
    case .speed: "speedometer"
    case .textSize: "textformat.size"
    case .textColor: "paintbrush"
    case .background: "rectangle.fill.on.rectangle.fill"
    case .switchProfile: "person.2"
    case .manageProfiles: "person.crop.circle.badge.plus"
    case .diagnosticLog: "stethoscope"
    case .signOut: "rectangle.portrait.and.arrow.right"
    }
  }

  var summary: String {
    switch self {
    case .theme: "Choose the colors and style of the app."
    case .quality: "The highest picture quality used when streaming. Auto picks the best your connection allows."
    case .speed: "How fast videos play when they start. You can also change it while watching."
    case .textSize: "How large subtitles appear on screen."
    case .textColor: "The color of the subtitle text."
    case .background: "A dark band behind subtitles that keeps them readable over bright scenes."
    case .switchProfile: "Go back to the profile picker to watch as someone else."
    case .manageProfiles: "Add, edit or remove profiles. Needs the owner's PIN."
    case .diagnosticLog: "Recent activity, for troubleshooting sign-in and loading problems."
    case .signOut: "Sign out of this account on this Apple TV. You will need to sign in again."
    }
  }

  var isChoice: Bool {
    switch self {
    case .theme, .quality, .speed, .textSize, .textColor, .background: true
    case .switchProfile, .manageProfiles, .diagnosticLog, .signOut: false
    }
  }

  var showsSubtitleSample: Bool {
    switch self {
    case .textSize, .textColor, .background: true
    default: false
    }
  }

  var identifier: String {
    switch self {
    case .switchProfile: "settings.switchProfile"
    case .manageProfiles: A11y.Profile.manageProfilesRow
    case .diagnosticLog: A11y.Diagnostics.settingsRow
    case .signOut: "settings.signOut"
    default: "settings.row.\(rawValue)"
    }
  }

  var options: [TVSettingOption] {
    switch self {
    case .theme:
      ThemeID.allCases.map { TVSettingOption(raw: $0.rawValue, label: $0.displayName) }
    case .quality:
      [("auto", "Auto"), ("1080p", "1080p"), ("720p", "720p"), ("480p", "480p")]
        .map { TVSettingOption(raw: $0.0, label: $0.1) }
    case .speed:
      [(0.5, "0.5×"), (0.75, "0.75×"), (1.0, "Normal"), (1.25, "1.25×"), (1.5, "1.5×"), (2.0, "2×")]
        .map { TVSettingOption(number: $0.0, label: $0.1) }
    case .textSize:
      [(0.8, "Small"), (1.0, "Default"), (1.3, "Large"), (1.6, "Extra Large")]
        .map { TVSettingOption(number: $0.0, label: $0.1) }
    case .textColor:
      SubtitleStyle.textColorPresets.map { TVSettingOption(raw: $0.hex, label: $0.name) }
    case .background:
      [(0.0, "None"), (0.4, "Light"), (0.7, "Medium"), (1.0, "Solid")]
        .map { TVSettingOption(number: $0.0, label: $0.1) }
    case .switchProfile, .manageProfiles, .diagnosticLog, .signOut:
      []
    }
  }
}

struct TVSettingOption: Hashable, Identifiable {
  let raw: String
  let label: String

  var id: String { raw }

  init(raw: String, label: String) {
    self.raw = raw
    self.label = label
  }

  init(number: Double, label: String) {
    self.raw = String(number)
    self.label = label
  }

  func matches(_ number: Double) -> Bool {
    guard let mine = Double(raw) else { return false }
    return abs(mine - number) < 0.001
  }
}

struct TVSettingsView: View {
  @Environment(AppState.self) private var appState
  @Environment(\.dismiss) private var dismiss

  @AppStorage("dsReel.playbackRate") private var playbackRate: Double = 1.0
  @AppStorage(SubtitleStyle.scaleKey) private var subtitleScale: Double = 1.0
  @AppStorage(SubtitleStyle.textColorKey) private var subtitleTextColor: String = "#FFFFFF"
  @AppStorage(SubtitleStyle.backgroundOpacityKey) private var subtitleBackgroundOpacity: Double = 0.0
  @AppStorage(ThemeID.storageKey) private var themeIDRaw: String = ThemeID.defaultRaw

  @FocusState private var focusedRow: TVSettingsRow?
  @FocusState private var focusedOption: String?
  @State private var choosing: TVSettingsRow?
  @State private var lastChoice: TVSettingsRow?
  @State private var management: ManagementEntry?
  @State private var showLog = false
  @State private var confirmSignOut = false

  private var activeRow: TVSettingsRow {
    choosing ?? focusedRow ?? lastChoice ?? .theme
  }

  var body: some View {
    page
      .ignoresSafeArea()
      .onExitCommand(perform: exitAction)
      .fullScreenCover(item: $management) { entry in
        ProfileManagementView(startWithAdd: entry == .add) { management = nil }
          .environment(appState)
      }
      .fullScreenCover(isPresented: $showLog) {
        DiagnosticLogView()
      }
      .alert(SettingsText.signOutConfirmTitle, isPresented: $confirmSignOut) {
        Button(SettingsText.signOut, role: .destructive) {
          appState.logout()
          dismiss()
        }
        Button("Cancel", role: .cancel) {}
      } message: {
        Text("You will need to sign in again to watch on this Apple TV.")
      }
  }

  private var exitAction: (() -> Void)? {
    guard choosing != nil else { return nil }
    return { leaveChoice() }
  }

  private var page: some View {
    ZStack {
      Color.dsBackground.ignoresSafeArea()
      HStack(alignment: .top, spacing: 60) {
        leftColumn
          .frame(width: 600, alignment: .topLeading)
        rightColumn
          .frame(maxWidth: .infinity)
      }
      .padding(.horizontal, 80)
    }
  }

  @ViewBuilder
  private var rightColumn: some View {
    if let choosing {
      optionList(for: choosing)
    } else {
      settingsList
    }
  }

  private var leftColumn: some View {
    ZStack(alignment: .topLeading) {
      VStack(alignment: .leading, spacing: .dsSpaceXL) {
        Image(systemName: activeRow.icon)
          .font(.system(size: 96, weight: .regular))
          .foregroundStyle(Color.dsAccent)
          .frame(height: 108, alignment: .leading)
        Text(activeRow.title)
          .font(.dsTVLargeTitle)
          .foregroundStyle(Color.dsTextPrimary)
          .fixedSize(horizontal: false, vertical: true)
        Text(summary(for: activeRow))
          .font(.dsTVSectionTitle)
          .foregroundStyle(Color.dsTextSecondary)
          .fixedSize(horizontal: false, vertical: true)
        if activeRow.showsSubtitleSample {
          subtitleSample
        }
      }
      .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)

      Text(SettingsText.screenTitle)
        .font(.dsTVLargeTitle)
        .foregroundStyle(Color.dsTextPrimary)
    }
    .padding(.vertical, 60)
  }

  private var subtitleSample: some View {
    let rgb = SubtitleStyle.rgb(fromHex: sampleValue(.textColor) ?? subtitleTextColor) ?? (r: 1, g: 1, b: 1)
    let scale = sampleValue(.textSize).flatMap(Double.init) ?? subtitleScale
    let band = sampleValue(.background).flatMap(Double.init) ?? subtitleBackgroundOpacity
    return ZStack {
      LinearGradient(
        colors: [Color(white: 0.55), Color(white: 0.3)],
        startPoint: .top,
        endPoint: .bottom)
      Text("This is how subtitles will look.")
        .font(.system(size: 34 * scale, weight: .semibold))
        .foregroundStyle(Color(.sRGB, red: rgb.r, green: rgb.g, blue: rgb.b))
        .multilineTextAlignment(.center)
        .padding(.horizontal, 14)
        .padding(.vertical, 6)
        .background(Color.black.opacity(band))
        .padding(20)
    }
    .frame(maxWidth: .infinity)
    .frame(height: 260)
    .clipShape(RoundedRectangle(cornerRadius: .dsRadiusMd, style: .continuous))
    .accessibilityElement(children: .ignore)
    .accessibilityLabel("Subtitle sample")
    .accessibilityIdentifier("settings.subtitleSample")
  }

  private func sampleValue(_ row: TVSettingsRow) -> String? {
    choosing == row ? focusedOption : nil
  }

  private var settingsList: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: .dsSpaceMD) {
        section(SettingsText.appearance, rows: [.theme])
        section(SettingsText.playback, rows: [.quality, .speed])
        section(SettingsText.subtitles, rows: [.textSize, .textColor, .background])
        if appState.profiles.count > 1 || appState.canManageProfiles {
          section(SettingsText.profile, rows: profileRows) {
            if appState.profiles.count > 1, let profile = appState.activeProfile {
              infoLine(SettingsText.watchingAs, profile.name)
            }
          }
        }
        section(SettingsText.server, rows: [.diagnosticLog]) {
          infoLine(SettingsText.connectedTo, serverStateText)
          infoLine(SettingsText.signedInAs, appState.username)
        }
        row(.signOut)
          .padding(.top, .dsSpaceXXXL)
      }
      .padding(.horizontal, DSTVFocusLook.horizontalInset)
    }
    .tvEdgeFaded()
    .focusSection()
    .defaultFocus($focusedRow, lastChoice ?? .theme)
    .task {
      guard let lastChoice else { return }
      focusedRow = lastChoice
    }
  }

  private var profileRows: [TVSettingsRow] {
    var rows: [TVSettingsRow] = []
    if appState.profiles.count > 1 { rows.append(.switchProfile) }
    if appState.canManageProfiles { rows.append(.manageProfiles) }
    return rows
  }

  private func section<Extra: View>(
    _ title: String,
    rows: [TVSettingsRow],
    @ViewBuilder extra: () -> Extra = { EmptyView() }
  ) -> some View {
    VStack(alignment: .leading, spacing: .dsSpaceMD) {
      TVSectionHeader(title: title)
        .padding(.leading, DSTVFocusLook.horizontalInset)
        .padding(.top, .dsSpaceXL)
      extra()
      ForEach(rows) { row($0) }
    }
  }

  private func infoLine(_ label: String, _ value: String) -> some View {
    HStack(spacing: .dsSpaceXL) {
      Text(label)
        .font(.dsTVLabel)
        .foregroundStyle(Color.dsTextSecondary)
      Spacer(minLength: 0)
      Text(value)
        .font(.dsTVLabel)
        .foregroundStyle(Color.dsTextPrimary)
        .lineLimit(1)
        .truncationMode(.middle)
    }
    .padding(.horizontal, DSTVFocusLook.horizontalInset)
    .padding(.vertical, .dsSpaceSM)
    .accessibilityElement(children: .combine)
  }

  private func row(_ row: TVSettingsRow) -> some View {
    Button {
      activate(row)
    } label: {
      rowLabel(row)
    }
    .dsTVRow()
    .focused($focusedRow, equals: row)
    .accessibilityIdentifier(row.identifier)
    .accessibilityLabel(row.isChoice ? "\(row.title), \(valueLabel(row))" : row.title)
    .accessibilityHint(row.summary)
  }

  private func rowLabel(_ row: TVSettingsRow) -> some View {
    TVSettingsRowLabel(row: row, value: row.isChoice ? valueLabel(row) : nil)
  }

  private func optionList(for setting: TVSettingsRow) -> some View {
    let current = currentRaw(setting)
    return ScrollView {
      VStack(alignment: .leading, spacing: .dsSpaceMD) {
        TVSectionHeader(title: setting.title)
          .padding(.leading, DSTVFocusLook.horizontalInset)
          .padding(.top, .dsSpaceXL)
        ForEach(setting.options) { option in
          Button {
            apply(option, to: setting)
            leaveChoice()
          } label: {
            HStack(spacing: .dsSpaceXL) {
              Text(option.label)
              Spacer(minLength: 0)
              if option.raw == current {
                Image(systemName: "checkmark")
                  .accessibilityHidden(true)
              }
            }
          }
          .dsTVRow()
          .focused($focusedOption, equals: option.raw)
          .accessibilityIdentifier("settings.option.\(option.raw)")
          .accessibilityLabel(option.label)
          .accessibilityAddTraits(option.raw == current ? .isSelected : [])
        }
      }
      .padding(.horizontal, DSTVFocusLook.horizontalInset)
    }
    .tvEdgeFaded()
    .focusSection()
    .defaultFocus($focusedOption, current)
    .task { focusedOption = current }
  }

  private func activate(_ row: TVSettingsRow) {
    switch row {
    case .theme, .quality, .speed, .textSize, .textColor, .background:
      lastChoice = row
      choosing = row
    case .switchProfile:
      dismiss()
      appState.notePickerTrigger(.switchRequested)
    case .manageProfiles:
      management = .manage
    case .diagnosticLog:
      showLog = true
    case .signOut:
      confirmSignOut = true
    }
  }

  private func leaveChoice() {
    choosing = nil
  }

  private var serverStateText: String {
    if appState.isDemoMode { return "Demo library, no server" }
    if appState.baseURL.isEmpty { return "No server address saved" }
    return appState.baseURL
  }

  private func summary(for row: TVSettingsRow) -> String {
    guard row == .switchProfile, appState.profiles.count > 1, let profile = appState.activeProfile else {
      return row.summary
    }
    return "\(row.summary) You are watching as \(profile.name)."
  }

  private func currentRaw(_ row: TVSettingsRow) -> String? {
    switch row {
    case .theme: themeIDRaw
    case .quality: appState.qualityCap
    case .speed: row.options.first { $0.matches(playbackRate) }?.raw
    case .textSize: row.options.first { $0.matches(subtitleScale) }?.raw
    case .textColor: subtitleTextColor
    case .background: row.options.first { $0.matches(subtitleBackgroundOpacity) }?.raw
    case .switchProfile, .manageProfiles, .diagnosticLog, .signOut: nil
    }
  }

  private func valueLabel(_ row: TVSettingsRow) -> String {
    if let raw = currentRaw(row), let option = row.options.first(where: { $0.raw == raw }) {
      return option.label
    }
    switch row {
    case .textSize: return "\(Int((subtitleScale * 100).rounded()))%"
    case .background: return "\(Int((subtitleBackgroundOpacity * 100).rounded()))%"
    case .speed: return "\(playbackRate)×"
    default: return "Custom"
    }
  }

  private func apply(_ option: TVSettingOption, to row: TVSettingsRow) {
    switch row {
    case .theme: themeIDRaw = option.raw
    case .quality: appState.qualityCap = option.raw
    case .speed: playbackRate = Double(option.raw) ?? playbackRate
    case .textSize: subtitleScale = Double(option.raw) ?? subtitleScale
    case .textColor: subtitleTextColor = option.raw
    case .background: subtitleBackgroundOpacity = Double(option.raw) ?? subtitleBackgroundOpacity
    case .switchProfile, .manageProfiles, .diagnosticLog, .signOut: break
    }
  }
}

private struct TVEdgeFade: ViewModifier {
  func body(content: Content) -> some View {
    content
      .contentMargins(.vertical, 60, for: .scrollContent)
      .scrollClipDisabled()
      .mask {
        VStack(spacing: 0) {
          LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom)
            .frame(height: 60)
          Rectangle()
          LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom)
            .frame(height: 60)
        }
        .padding(.horizontal, -60)
      }
  }
}

private extension View {
  func tvEdgeFaded() -> some View { modifier(TVEdgeFade()) }
}

private struct TVSettingsRowLabel: View {
  let row: TVSettingsRow
  let value: String?

  @Environment(\.dsTVFocused) private var focused

  private var destructiveInk: Color {
    focused ? Color(red: 0.62, green: 0.08, blue: 0.08) : Color.dsError
  }

  var body: some View {
    if row == .signOut {
      content.foregroundStyle(destructiveInk)
    } else {
      content
    }
  }

  private var content: some View {
    HStack(spacing: .dsSpaceXL) {
      Image(systemName: row.icon)
        .frame(width: 48)
        .accessibilityHidden(true)
      Text(row.title)
      Spacer(minLength: 0)
      if let value {
        Text(value)
          .font(.dsTVLabel)
          .opacity(0.72)
      }
      if value != nil || row == .diagnosticLog {
        Image(systemName: "chevron.right")
          .font(.dsTVCaption)
          .opacity(0.72)
          .accessibilityHidden(true)
      }
    }
  }
}

#endif
