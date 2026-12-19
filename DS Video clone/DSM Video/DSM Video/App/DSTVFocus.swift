import SwiftUI

#if os(tvOS)

enum DSTVFocusKind {
    case row
    case control
    case primary
    case card
}

enum DSTVFocusLook {
    static let platter = Color.white
    static let selectedFill = Color.white.opacity(0.3)
    static let ink = Color(red: 0.07, green: 0.07, blue: 0.08)
    static let controlHeight: CGFloat = 72
    static let rowHeight: CGFloat = 84
    static let cornerRadius: CGFloat = 18
    static let controlScale: CGFloat = 1.06
    static let rowScale: CGFloat = 1.03
    static let cardScale: CGFloat = 1.07
    static let cardOutline: CGFloat = 6
    static let horizontalInset: CGFloat = 28
    static let focusHeadroom: CGFloat = 24
}

private struct DSTVFocusedKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    var dsTVFocused: Bool {
        get { self[DSTVFocusedKey.self] }
        set { self[DSTVFocusedKey.self] = newValue }
    }
}

struct DSTVFocusBody: View {
    let configuration: ButtonStyleConfiguration
    let kind: DSTVFocusKind
    var fillsWidth: Bool = false
    var minWidth: CGFloat?
    var selected: Bool = false

    @Environment(\.isFocused) private var isFocused
    @Environment(\.isEnabled) private var isEnabled

    private var focused: Bool { isEnabled && isFocused }

    private var shape: RoundedRectangle {
        RoundedRectangle(cornerRadius: DSTVFocusLook.cornerRadius, style: .continuous)
    }

    private var fill: Color {
        if focused { return DSTVFocusLook.platter }
        if !isEnabled { return Color.dsSurface }
        if selected { return DSTVFocusLook.selectedFill }
        return kind == .primary ? Color.dsAccent : Color.dsSurfaceRaised.opacity(0.9)
    }

    private var foreground: Color {
        if focused { return DSTVFocusLook.ink }
        if !isEnabled { return Color.dsTextMuted }
        return kind == .primary ? Color.dsAccentOn : Color.dsTextPrimary
    }

    var body: some View {
        switch kind {
        case .card:
            configuration.label
                .clipShape(shape)
                .overlay {
                    shape.strokeBorder(DSTVFocusLook.platter, lineWidth: focused ? DSTVFocusLook.cardOutline : 0)
                }
                .scaleEffect(focused ? DSTVFocusLook.cardScale : 1.0)
                .shadow(color: .black.opacity(focused ? 0.55 : 0), radius: 24, x: 0, y: 14)
                .zIndex(focused ? 1 : 0)
                .modifier(DSPressFeedback(pressed: configuration.isPressed, dimsWhenDisabled: true))
                .animation(.easeOut(duration: 0.15), value: focused)
                .contentShape(shape)
                .environment(\.dsTVFocused, focused)
        case .row:
            chrome(minHeight: DSTVFocusLook.rowHeight, scale: DSTVFocusLook.rowScale)
                .frame(maxWidth: .infinity, alignment: .leading)
        case .control, .primary:
            chrome(minHeight: DSTVFocusLook.controlHeight, scale: DSTVFocusLook.controlScale)
                .frame(maxWidth: fillsWidth ? .infinity : nil)
        }
    }

    private func chrome(minHeight: CGFloat, scale: CGFloat) -> some View {
        configuration.label
            .font(.dsTVHeadline)
            .foregroundStyle(foreground)
            .padding(.horizontal, DSTVFocusLook.horizontalInset)
            .frame(minWidth: minWidth, minHeight: minHeight, alignment: kind == .row ? .leading : .center)
            .frame(maxWidth: kind == .row || fillsWidth ? .infinity : nil, alignment: kind == .row ? .leading : .center)
            .background {
                shape.fill(fill)
                    .shadow(color: .black.opacity(focused ? 0.5 : 0), radius: 20, x: 0, y: 12)
            }
            .modifier(DSPressFeedback(pressed: configuration.isPressed, dimsWhenDisabled: false))
            .scaleEffect(focused ? scale : 1.0)
            .zIndex(focused ? 1 : 0)
            .animation(.easeOut(duration: 0.15), value: focused)
            .contentShape(shape)
            .environment(\.dsTVFocused, focused)
    }
}

struct DSTVFocusStyle: ButtonStyle {
    let kind: DSTVFocusKind
    var fillsWidth: Bool = false
    var minWidth: CGFloat?
    var selected: Bool = false

    func makeBody(configuration: Configuration) -> some View {
        DSTVFocusBody(configuration: configuration, kind: kind, fillsWidth: fillsWidth, minWidth: minWidth, selected: selected)
    }
}

extension View {
    func dsTVRow() -> some View {
        buttonStyle(DSTVFocusStyle(kind: .row))
    }

    func dsTVControl(fillsWidth: Bool = false, minWidth: CGFloat? = nil, selected: Bool = false) -> some View {
        buttonStyle(DSTVFocusStyle(kind: .control, fillsWidth: fillsWidth, minWidth: minWidth, selected: selected))
    }

    func dsTVCard() -> some View {
        buttonStyle(DSTVFocusStyle(kind: .card))
    }
}

#endif
