import Foundation
import SwiftUI
import Testing
@testable import DSM_Video

#if canImport(UIKit)
import UIKit

private func rgb(_ color: Color) -> (r: Double, g: Double, b: Double) {
  var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
  UIColor(color).getRed(&r, green: &g, blue: &b, alpha: &a)
  return (Double(r), Double(g), Double(b))
}

private func luminance(_ color: Color) -> Double {
  let c = rgb(color)
  func channel(_ v: Double) -> Double { v <= 0.03928 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
  return 0.2126 * channel(c.r) + 0.7152 * channel(c.g) + 0.0722 * channel(c.b)
}

private func flattened(_ color: Color, on background: Color) -> Color {
  var a: CGFloat = 0
  UIColor(color).getRed(nil, green: nil, blue: nil, alpha: &a)
  let f = rgb(color), b = rgb(background), alpha = Double(a)
  return Color(red: f.r * alpha + b.r * (1 - alpha),
               green: f.g * alpha + b.g * (1 - alpha),
               blue: f.b * alpha + b.b * (1 - alpha))
}

private func contrast(_ a: Color, _ b: Color) -> Double {
  let la = luminance(a), lb = luminance(b)
  return (max(la, lb) + 0.05) / (min(la, lb) + 0.05)
}

@MainActor
@Suite("FR-315 color roles: contrast")
struct ColorRoleContrastTests {
  private let themes: [(name: String, theme: Theme)] = [
    ("classic", .classic), ("nitrate", .redesign), ("cinematic", .cinematic),
  ]

  @Test func everyThemeIsCovered() {
    #expect(Set(themes.map(\.theme.id)) == Set(ThemeID.allCases))
  }

  @Test func actionLabelsReadOnTheActionFill() {
    for (name, t) in themes {
      #expect(contrast(t.accentOn, t.accent) >= 4.5, "\(name): accentOn on accent")
    }
  }

  @Test func accentTextReadsOnBothSurfaces() {
    for (name, t) in themes {
      #expect(contrast(t.accentText, t.background) >= 4.5, "\(name): accentText on background")
      #expect(contrast(t.accentText, t.surfaceRaised) >= 4.5, "\(name): accentText on surfaceRaised")
    }
  }

  @Test func quietTextReadsOnBothSurfaces() {
    for (name, t) in themes {
      for (role, color) in [("muted", t.textMuted), ("tertiary", t.textTertiary)] {
        #expect(contrast(flattened(color, on: t.background), t.background) >= 4.5, "\(name): \(role) on background")
        #expect(contrast(flattened(color, on: t.surfaceRaised), t.surfaceRaised) >= 4.5, "\(name): \(role) on surfaceRaised")
      }
    }
  }

  @Test func errorTextReadsOnBothSurfaces() {
    for (name, t) in themes {
      #expect(contrast(t.error, t.background) >= 4.5, "\(name): error on background")
      #expect(contrast(t.error, t.surfaceRaised) >= 4.5, "\(name): error on surfaceRaised")
    }
  }

  @Test func progressIsVisibleOnBothSurfaces() {
    for (name, t) in themes {
      #expect(contrast(t.progress, t.background) >= 3.0, "\(name): progress on background")
      #expect(contrast(t.progress, t.surfaceRaised) >= 3.0, "\(name): progress on surfaceRaised")
    }
  }

  @Test func dangerInkReadsOnTheWhiteFocusPlatter() {
    for (name, t) in themes {
      #expect(contrast(t.errorOnLight, .white) >= 4.5, "\(name): errorOnLight on white")
    }
  }

  @Test func theWidgetsFixedProgressColorIsTheClassicProgressColor() throws {
    let source = try ColorRoleSource.read("../../ContinueWatchingWidget/ContinueWatchingWidgetView.swift")
    let pattern = #"static let progressColor = Color\(red: (\d+)\.0 / 255, green: (\d+)\.0 / 255, blue: (\d+)\.0 / 255\)"#
    let regex = try NSRegularExpression(pattern: pattern)
    let whole = NSRange(source.startIndex..., in: source)
    let match = try #require(regex.firstMatch(in: source, range: whole), "the widget declares progressColor")
    let channels = try (1...3).map { i -> Double in
      let range = try #require(Range(match.range(at: i), in: source))
      return try #require(Double(source[range])) / 255
    }
    let theme = rgb(Theme.classic.progress)
    #expect(abs(channels[0] - theme.r) < 0.002)
    #expect(abs(channels[1] - theme.g) < 0.002)
    #expect(abs(channels[2] - theme.b) < 0.002)
    let cinematic = rgb(Theme.cinematic.progress)
    #expect(theme.r == cinematic.r && theme.g == cinematic.g && theme.b == cinematic.b)
  }
}
#endif

enum ColorRoleSource {
  static func read(_ relative: String) throws -> String {
    var url = URL(fileURLWithPath: #filePath)
    for _ in 0..<2 { url.deleteLastPathComponent() }
    url.appendPathComponent("DSM Video/DSM Video/\(relative)")
    return try String(contentsOf: url.standardizedFileURL, encoding: .utf8)
  }

  static func swiftFiles(under relative: String) throws -> [String] {
    var base = URL(fileURLWithPath: #filePath)
    for _ in 0..<2 { base.deleteLastPathComponent() }
    base.appendPathComponent(relative)
    let root = base.standardizedFileURL
    let walker = try #require(FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil))
    return walker.compactMap { ($0 as? URL)?.path }
      .filter { $0.hasSuffix(".swift") }
      .map { String($0.dropFirst(root.path.count + 1)) }
      .sorted()
  }
}

@Suite("FR-315 color roles: sources")
struct ColorRoleSourceTests {
  private static let dangerWords =
    "error|\\berr\\b|fail|couldn.t|delete|trash|logout|sign ?out|change server|destructive|exclamationmark|invalid|\\bover\\b|warn|retry|unable|wrong"

  private func appSources() throws -> [(file: String, lines: [String])] {
    let views = try ColorRoleSource.swiftFiles(under: "DSM Video/DSM Video/Views").map { "Views/\($0)" }
    let app = try ColorRoleSource.swiftFiles(under: "DSM Video/DSM Video/App").map { "App/\($0)" }
    var all = (views + app + ["../ContentView.swift"])
    all.removeAll { $0 == "App/Theme.swift" || $0 == "App/DSReelDesignTokens.swift" }
    #expect(all.count > 40, "the scan found the app sources")
    return try all.map { ($0, try ColorRoleSource.read($0).components(separatedBy: "\n")) }
  }

  @Test func noViewDrawsAHardCodedRedOrWarmHue() throws {
    let forbidden = ["Color.red", ".foregroundStyle(.red", ".foregroundColor(.red", ".tint(.red", ".fill(.red",
                     ".background(.red", "Color.orange", "Color.yellow", ".foregroundStyle(.yellow",
                     ".foregroundStyle(.orange", "UIColor.red", "UIColor.systemRed", "Color.pink", "Color(.systemRed"]
    for (file, lines) in try appSources() {
      for (n, line) in lines.enumerated() where !line.trimmingCharacters(in: .whitespaces).hasPrefix("//") {
        for token in forbidden {
          #expect(!line.contains(token), "\(file):\(n + 1) draws a hard-coded colour: \(token)")
        }
      }
    }
  }

  @Test func noViewBuildsAnRgbLiteralOutsideTheFocusInk() throws {
    for (file, lines) in try appSources() where file != "App/DSTVFocus.swift" {
      for (n, line) in lines.enumerated() {
        #expect(!line.contains("Color(red:"), "\(file):\(n + 1) builds an RGB colour by hand")
      }
    }
  }

  @Test func dsErrorAppearsOnlyBesideAnErrorOrADestructiveAction() throws {
    for (file, lines) in try appSources() where file != "App/DSDangerInk.swift" {
      for (n, line) in lines.enumerated() where line.contains("dsError") || line.contains("dsDangerInk") {
        let from = max(0, n - 8), to = min(lines.count - 1, n + 2)
        let window = lines[from...to].joined(separator: "\n")
        let hit = window.range(of: Self.dangerWords, options: [.regularExpression, .caseInsensitive]) != nil
        #expect(hit, "\(file):\(n + 1) uses the danger color away from an error or a destructive action")
      }
    }
  }

  @Test func noViewTintsOrFillsWithTheActionColorForDecoration() throws {
    let banned = ["Color.dsAccent.opacity", "Color.dsAccent.gradient", "foregroundStyle(Color.dsAccent)",
                  "foregroundColor(Color.dsAccent)", "stroke(Color.dsAccent", "tint(Color.dsAccent)"]
    for (file, lines) in try appSources() {
      for (n, line) in lines.enumerated() {
        for token in banned {
          #expect(!line.contains(token), "\(file):\(n + 1) uses the action fill as text or a stroke: \(token)")
        }
      }
    }
  }

  @Test func ratingStarsAreNeutralNotWarning() throws {
    let detail = try ColorRoleSource.read("Views/ItemDetailView.swift")
    let lines = detail.components(separatedBy: "\n")
    for (n, line) in lines.enumerated() where line.contains("\"star.fill\"") {
      let window = lines[n...min(lines.count - 1, n + 4)].joined(separator: "\n")
      #expect(!window.contains("dsWarning"), "ItemDetailView.swift:\(n + 1) star uses the warning color")
    }
  }

  @Test func theDeleteProfileLabelAndSignOutRowShareOneDangerInk() throws {
    #expect(try ColorRoleSource.read("Views/ProfileEditorActions.swift").contains(".dsDangerInk()"))
    #expect(try ColorRoleSource.read("Views/TVSettingsView.swift").contains(".dsDangerInk()"))
    let settings = try ColorRoleSource.read("Views/TVSettingsView.swift")
    #expect(!settings.contains("destructiveInk"))
  }

  @Test func theSelectedChipCarriesACheckmarkAsWellAsAFill() throws {
    let chip = try ColorRoleSource.read("Views/SortChip.swift")
    #expect(chip.components(separatedBy: "\"checkmark\"").count - 1 >= 2, "iOS and tvOS chips both draw a checkmark")
  }
}
