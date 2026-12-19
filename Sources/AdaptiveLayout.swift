import SwiftUI
import UIKit

// MARK: - Two-pane tool layout (media left, controls right on wide screens)

/// Marks a child of ToolSplitLayout as part of the media pane (picker, preview, result).
struct MediaPaneKey: LayoutValueKey {
    static let defaultValue = false
}

extension View {
    func toolMediaPane() -> some View {
        layoutValue(key: MediaPaneKey.self, value: true)
    }
}

/// Narrow: one column in declaration order.
/// Wide (iPad, iPhone landscape): media-pane children on the left, everything else on the right.
struct ToolSplitLayout: Layout {
    var spacing: CGFloat = 16
    var wideThreshold: CGFloat = 700
    var mediaFraction: CGFloat = 0.48

    private func isWide(_ width: CGFloat) -> Bool { width >= wideThreshold }

    private func columnWidths(_ width: CGFloat) -> (left: CGFloat, right: CGFloat) {
        let left = ((width - spacing) * mediaFraction).rounded()
        return (left, width - spacing - left)
    }

    private func stackHeight(_ views: [LayoutSubview], width: CGFloat) -> CGFloat {
        guard !views.isEmpty else { return 0 }
        let heights = views.map { $0.sizeThatFits(ProposedViewSize(width: width, height: nil)).height }
        return heights.reduce(0, +) + spacing * CGFloat(views.count - 1)
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? 390
        let all = Array(subviews)
        guard isWide(width) else {
            return CGSize(width: width, height: stackHeight(all, width: width))
        }
        let cols = columnWidths(width)
        let left = all.filter { $0[MediaPaneKey.self] }
        let right = all.filter { !$0[MediaPaneKey.self] }
        return CGSize(width: width, height: max(stackHeight(left, width: cols.left),
                                                stackHeight(right, width: cols.right)))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let all = Array(subviews)
        func place(_ views: [LayoutSubview], x: CGFloat, width: CGFloat) {
            var y = bounds.minY
            for v in views {
                let size = ProposedViewSize(width: width, height: nil)
                let h = v.sizeThatFits(size).height
                v.place(at: CGPoint(x: x, y: y), anchor: .topLeading, proposal: ProposedViewSize(width: width, height: h))
                y += h + spacing
            }
        }
        guard isWide(bounds.width) else {
            place(all, x: bounds.minX, width: bounds.width)
            return
        }
        let cols = columnWidths(bounds.width)
        place(all.filter { $0[MediaPaneKey.self] }, x: bounds.minX, width: cols.left)
        place(all.filter { !$0[MediaPaneKey.self] }, x: bounds.minX + cols.left + spacing, width: cols.right)
    }
}

// MARK: - Presentation: full screen on iPad, large sheet on iPhone

extension View {
    @ViewBuilder
    func adaptiveToolPresentation<Item: Identifiable, Content: View>(
        item: Binding<Item?>,
        onDismiss: (() -> Void)? = nil,
        @ViewBuilder content: @escaping (Item) -> Content
    ) -> some View {
        if UIDevice.current.userInterfaceIdiom == .pad {
            fullScreenCover(item: item, onDismiss: onDismiss, content: content)
        } else {
            sheet(item: item, onDismiss: onDismiss) { value in
                content(value)
                    .presentationDetents([.large])
                    .presentationDragIndicator(.visible)
            }
        }
    }
}
