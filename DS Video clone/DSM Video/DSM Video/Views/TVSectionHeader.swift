#if os(tvOS)
import SwiftUI

struct TVSectionHeader: View {
    let title: String

    var body: some View {
        Text(title)
            .font(.dsTVHeadline)
            .foregroundStyle(Color.dsTextPrimary.opacity(0.85))
            .accessibilityAddTraits(.isHeader)
    }
}
#endif
