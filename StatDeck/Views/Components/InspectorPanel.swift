import SwiftUI

/// The Macloving side-inspector geometry: one inset, flat, rounded panel with a quiet,
/// theme-aware fill. No glass, border or floating shadow, and the same shape in light and dark.
enum InspectorMetrics {
    static let cornerRadius: CGFloat = 18
    /// Space between the inspector and the content beside it.
    static let gutter: CGFloat = 12
    static let padding: CGFloat = 16
}

struct InspectorPanel<Content: View>: View {
    @Environment(\.colorSchemeContrast) private var contrast
    @ViewBuilder var content: Content

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: InspectorMetrics.cornerRadius, style: .continuous)
        content
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(Color(nsColor: .quaternaryLabelColor).opacity(0.6), in: shape)
            .overlay {
                // Increased contrast gets an edge; the default look stays a flat fill.
                if contrast == .increased { shape.strokeBorder(Color(nsColor: .separatorColor), lineWidth: 1) }
            }
            .clipShape(shape)
    }
}
