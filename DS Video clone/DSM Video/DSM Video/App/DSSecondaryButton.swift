import SwiftUI

// MARK: - Secondary action button

/// The one secondary-action look (design-spec, `dsSecondaryButton`). The quieter action that sits
/// beside a primary one (Sign Out beside Retry, Generate New Code beside a live code, Done on the
/// profile screens), drawn from tokens only so it reads on every theme.
///
/// - Idle: `dsSurfaceRaised` fill, 1pt `dsBorderSubtle` stroke, `dsTextPrimary` label, no glow.
/// - Pressed: the shared press feedback (`DSPressFeedback`): scale on Cinematic, dim elsewhere.
/// - Focused (tvOS): the shared white platter with a dark label (`DSTVFocusBody`). The call site still owns
///   `.focused($state, equals:)`; this style only draws the result. A custom style replaces the
///   system tvOS focus effect, so an unbound one is unreachable (`fastlane check_focus`).
/// - Disabled: `dsSurface` fill with a `dsTextMuted` label, same as the primary.
///
/// The label supplies content, and any accessibility-size wrapping it needs; the style supplies
/// the font, colors and box, using the same height and padding as `dsPrimaryButton(.card)` so the
/// two sit together at one size.
private struct DSSecondaryButtonStyle: ButtonStyle {
    let fillsWidth: Bool
    let minWidth: CGFloat?

    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.isFocused) private var isFocused

    private var minHeight: CGFloat { 52 }

    private var horizontalPadding: CGFloat { 16 }

    @ViewBuilder
    func makeBody(configuration: Configuration) -> some View {
        #if os(tvOS)
        DSTVFocusBody(configuration: configuration, kind: .control, fillsWidth: fillsWidth, minWidth: minWidth)
        #else
        let theme = ThemeHolder.shared.current
        let outline = RoundedRectangle(cornerRadius: theme.radiusMd, style: .continuous)
        let focused = isEnabled && isFocused
        let fill: Color = isEnabled ? Color.dsSurfaceRaised : Color.dsSurface
        let stroke: Color = focused ? Color.dsBorderStrong : Color.dsBorderSubtle
        configuration.label
            .font(.headline.weight(.semibold))
            .foregroundStyle(isEnabled ? Color.dsTextPrimary : Color.dsTextMuted)
            .padding(.horizontal, horizontalPadding)
            .frame(minWidth: minWidth, minHeight: minHeight)
            .frame(maxWidth: fillsWidth ? .infinity : nil)
            .background { outline.fill(fill).brightness(focused ? 0.12 : 0) }
            .overlay { outline.strokeBorder(stroke, lineWidth: focused ? 2 : 1) }
            .modifier(DSPressFeedback(pressed: configuration.isPressed, dimsWhenDisabled: false))
            .scaleEffect(focused ? 1.04 : 1.0)
            .animation(.easeInOut(duration: 0.15), value: focused)
            .contentShape(outline)
        #endif
    }
}

extension View {
    /// Draws a Button as the quieter action beside a screen's primary one. Apply it in place of
    /// `.buttonStyle(.bordered)` / `.borderedProminent` plus a tint.
    ///
    /// - Parameters:
    ///   - fillsWidth: stretch to the available width.
    ///   - minWidth: a floor on the width; the button still grows to fit its label.
    ///
    /// Every tvOS use must also carry `.focused()`; this style only draws the focus look.
    func dsSecondaryButton(fillsWidth: Bool = false,
                           minWidth: CGFloat? = nil) -> some View {
        buttonStyle(DSSecondaryButtonStyle(fillsWidth: fillsWidth, minWidth: minWidth))
    }
}
