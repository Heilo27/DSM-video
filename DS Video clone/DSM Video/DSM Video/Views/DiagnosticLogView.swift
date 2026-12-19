import SwiftUI

struct DiagnosticLogView: View {
  @Environment(AppState.self) private var appState
  @State private var entries: [DiagnosticLog.Entry] = []
  @State private var filter: DiagnosticLog.Category?
  @State private var errorsOnly = false

  private var visible: [DiagnosticLog.Entry] {
    entries.filter { e in
      (filter == nil || e.category == filter) && (!errorsOnly || e.level != .info)
    }
  }

  private static let timeFormatter: DateFormatter = {
    let f = DateFormatter()
    f.dateFormat = "HH:mm:ss"
    return f
  }()

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      header

      if visible.isEmpty {
        DSContentUnavailable(
            title: "No log entries",
            systemImage: "doc.text.magnifyingglass",
            description: errorsOnly
                            ? "No warnings or errors recorded."
                            : "Use the app, then return here."
          )
        .frame(maxWidth: .infinity, maxHeight: .infinity)
      } else {
        ScrollView {
          LazyVStack(alignment: .leading, spacing: 6) {
            ForEach(visible) { entry in
              row(entry)
            }
          }
          .padding(.horizontal)
          .padding(.vertical, .dsSpaceMD)
        }
      }
    }
    .onAppear(perform: reload)
    #if os(tvOS)
    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    .background(Color.dsBackground.ignoresSafeArea())
    #else
    .background(Color.dsBackground)
    .navigationTitle("Diagnostic Log")
    .toolbar {
      ToolbarItem(placement: .primaryAction) {
        Button("Refresh", action: reload)
      }
      ToolbarItem(placement: .topBarTrailing) {
        ShareLink(item: DiagnosticLog.shared.exportText()) {
          Image(systemName: "square.and.arrow.up")
              .dsToolbarIcon()
        }
      }
    }
    #endif
  }

  // MARK: - Header

  private var header: some View {
    let v = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?"
    let b = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "?"
    return VStack(alignment: .leading, spacing: Self.headerSpacing) {
      #if os(tvOS)
      Text("Diagnostic Log")
        .font(.dsTVTitle)
        .foregroundStyle(.white)
        .accessibilityAddTraits(.isHeader)
      #endif
      Text("v\(v) (\(b))  •  \(appState.baseURL)")
        .font(.system(.headline, design: .monospaced))
        .foregroundStyle(.white)
      HStack(spacing: .dsSpaceMD) {
        Button(errorsOnly ? "Errors only ✓" : "Errors only") { errorsOnly.toggle() }
          .accessibilityLabel("Errors only")
          .accessibilityValue(errorsOnly ? "On" : "Off")
          .accessibilityHint("Shows only error entries")
        Button(filter == nil ? "All" : filter!.rawValue) { cycleFilter() }
          .accessibilityLabel("Category filter")
          .accessibilityValue(filter?.rawValue ?? "All")
          .accessibilityHint("Cycles through log categories")
        Button("Clear") {
          DiagnosticLog.shared.clear()
          entries = []
        }
        .accessibilityLabel("Clear log")
        .accessibilityHint("Deletes all diagnostic entries")
        Button("Refresh", action: reload)
          .accessibilityLabel("Refresh log")
          .accessibilityHint("Reloads the newest entries")
      }
      #if os(tvOS)
      .font(.system(.title3, design: .monospaced))
      .focusSection()
      #else
      .font(.system(.caption, design: .monospaced))
      #endif
      Text("\(visible.count) entries — newest first")
      #if os(tvOS)
        .font(.system(.body, design: .monospaced))
      #else
        .font(.system(.caption2, design: .monospaced))
      #endif
        .foregroundStyle(.secondary)
    }
    .padding(.horizontal)
    .padding(.top, .dsSpaceMD)
    .padding(.bottom, .dsSpaceSM)
  }

  private func reload() {
    #if DEBUG
    if ProcessInfo.processInfo.arguments.contains("-UITestDiagnosticFixture") {
      entries = (1...40).map { n in
        DiagnosticLog.Entry(
          date: Date(), category: .network, level: .error,
          message: "GET /api/v1/version — cannot connect to host (host: 192.0.2.1:5000) #\(n)")
      }
      return
    }
    #endif
    entries = DiagnosticLog.shared.entries
  }

  private func cycleFilter() {
    let all = DiagnosticLog.Category.allCases
    guard let current = filter, let idx = all.firstIndex(of: current) else {
      filter = all.first
      return
    }
    filter = idx + 1 < all.count ? all[idx + 1] : nil
  }

  // MARK: - Row

  #if os(tvOS)
  private static let rowFont: Font = .system(.body, design: .monospaced)
  private static let tagFont: Font = .system(.callout, design: .monospaced)
  private static let tagWidth: CGFloat = 110
  private static let rowSpacing: CGFloat = 14
  private static let headerSpacing: CGFloat = .dsSpaceLG
  #else
  private static let rowFont: Font = .system(.caption, design: .monospaced)
  private static let tagFont: Font = .system(.caption2, design: .monospaced)
  private static let tagWidth: CGFloat = 62
  private static let rowSpacing: CGFloat = 8
  private static let headerSpacing: CGFloat = .dsSpaceXS
  #endif

  private func row(_ entry: DiagnosticLog.Entry) -> some View {
    HStack(alignment: .firstTextBaseline, spacing: Self.rowSpacing) {
      Text(Self.timeFormatter.string(from: entry.date))
        .font(Self.rowFont)
        .foregroundStyle(.secondary)

      Text(entry.level.symbol)
        .font(Self.rowFont.bold())
        .foregroundStyle(color(for: entry.level))

      Text(entry.category.rawValue)
        .font(Self.tagFont.bold())
        .foregroundStyle(.white.opacity(0.6))
        .frame(width: Self.tagWidth, alignment: .leading)

      Text(entry.message)
        .font(Self.rowFont)
        .foregroundStyle(entry.level == .info ? .white : color(for: entry.level))
        .fixedSize(horizontal: false, vertical: true)

      Spacer(minLength: 0)
    }
    #if os(tvOS)
    .modifier(TVLogRowFocus())
    #endif
  }

  private func color(for level: DiagnosticLog.Level) -> Color {
    switch level {
    case .info: return .white
    case .warn: return .yellow
    case .error: return .red
    }
  }
}

#if os(tvOS)
private struct TVLogRowFocus: ViewModifier {
  @FocusState private var focused: Bool

  func body(content: Content) -> some View {
    content
      .padding(.horizontal, .dsSpaceMD)
      .padding(.vertical, .dsSpaceSM)
      .background(
        focused ? Color.dsSurfaceRaised : .clear,
        in: RoundedRectangle(cornerRadius: .dsRadiusThumb, style: .continuous))
      .focusable()
      .focused($focused)
      .accessibilityElement(children: .combine)
      .accessibilityIdentifier(A11y.Diagnostics.entry)
  }
}

struct DiagnosticLogSettingsRow: View {
  @State private var showLog = false
  @FocusState private var focused: Bool

  var body: some View {
    Button {
      showLog = true
    } label: {
      Label("Diagnostic Log", systemImage: "stethoscope")
    }
    .focused($focused)
    .accessibilityLabel("Diagnostic Log")
    .accessibilityHint("Recent activity, for troubleshooting sign-in and loading problems")
    .accessibilityIdentifier(A11y.Diagnostics.settingsRow)
    .fullScreenCover(isPresented: $showLog) {
      DiagnosticLogView()
    }
  }
}
#endif
