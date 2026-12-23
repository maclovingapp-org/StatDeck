import StatDeckCore
import SwiftUI

/// The Macloving compact navigation scale, shared by the main window's sidebar and the
/// Settings window's category list: 13 pt labels, 14 pt symbols in an 18 pt column, an 8 pt
/// gap, 28 pt rows with 8 pt corners, 12 pt outer inset, 11 pt semibold headings.
enum SidebarMetrics {
    static let rowHeight: CGFloat = 28
    static let rowCornerRadius: CGFloat = 8
    static let rowInnerInset: CGFloat = 8
    static let iconColumn: CGFloat = 18
    static let iconSize: CGFloat = 14
    static let iconLabelGap: CGFloat = 8
    static let outerInset: CGFloat = 12
}

/// A section heading in a compact sidebar.
struct CompactSidebarHeading: View {
    var title: String
    var isFirst = false

    var body: some View {
        Text(title)
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(.secondary)
            .padding(.horizontal, SidebarMetrics.rowInnerInset)
            .padding(.top, isFirst ? 0 : 14)
            .padding(.bottom, 4)
            .accessibilityAddTraits(.isHeader)
    }
}

/// One navigation row. The whole row is the button; the selected row gets a restrained
/// semibold label and a glass highlight, without changing its size.
///
/// Selection moves instantly, as in native Mac sidebars: each row owns its own highlight, and a
/// glass surface swapped between two rows cannot morph (there is never a frame where both
/// exist), so animating it would only cross-dissolve two lenses. Hover fades briefly.
struct CompactSidebarRow: View {
    enum Badge: Equatable { case count(Int), attention }

    var title: String
    var symbol: String
    var isSelected: Bool
    var badge: Badge? = nil
    var detail: String? = nil
    var action: () -> Void
    @State private var isHovered = false
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: SidebarMetrics.rowCornerRadius, style: .continuous)
        Button(action: action) {
            HStack(spacing: SidebarMetrics.iconLabelGap) {
                Image(systemName: symbol)
                    .font(.system(size: SidebarMetrics.iconSize))
                    .foregroundStyle(isSelected ? Palette.accent : Color.secondary)
                    .frame(width: SidebarMetrics.iconColumn)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 0) {
                    Text(title)
                        .font(.body.weight(isSelected ? .semibold : .regular))
                        .lineLimit(1)
                    if let detail {
                        Text(detail)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: 4)
                switch badge {
                case .count(let count):
                    Text(count.formatted())
                        .font(.subheadline.weight(.semibold))
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                case .attention:
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 12))
                        .foregroundStyle(Palette.orange)
                        .accessibilityLabel(String(localized: "Needs attention"))
                case nil:
                    EmptyView()
                }
            }
            .padding(.horizontal, SidebarMetrics.rowInnerInset)
            .frame(minHeight: SidebarMetrics.rowHeight)
            .foregroundStyle(.primary)
            .background {
                if isSelected {
                    shape.fill(.clear).glassEffect(.regular.interactive(), in: shape)
                } else if isHovered {
                    shape.fill(Color(nsColor: contrast == .increased ? .tertiaryLabelColor : .quaternaryLabelColor).opacity(0.5))
                }
            }
            // Keyed to hover only, so selection (and the glass) never animates from here.
            .animation(MotionToken.hover.animation(reduceMotion: reduceMotion), value: isHovered)
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}
