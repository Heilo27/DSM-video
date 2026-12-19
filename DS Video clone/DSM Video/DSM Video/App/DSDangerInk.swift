import SwiftUI

private struct DSDangerInk: ViewModifier {
    #if os(tvOS)
    @Environment(\.dsTVFocused) private var focused
    #endif

    private var ink: Color {
        #if os(tvOS)
        return focused ? Color.dsErrorOnLight : Color.dsError
        #else
        return Color.dsError
        #endif
    }

    func body(content: Content) -> some View {
        content.foregroundStyle(ink)
    }
}

extension View {
    func dsDangerInk() -> some View {
        modifier(DSDangerInk())
    }
}
