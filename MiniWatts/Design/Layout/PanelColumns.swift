import SwiftUI

/// Two columns of panels, filled in reading order: the first panels go down the
/// left, the rest down the right, split where the two come out closest in height.
///
/// Not a masonry grid, which puts each panel under whichever column is shorter so
/// far. Panel heights change with what they show — a note appears, a list grows by
/// a sensor — and they change every tick; with that rule panels hopped from column
/// to column while the page was being read. Here only the panel at the split can
/// move, and only when moving it gains more than the split's `stickiness`.
///
/// One panel on its own takes the full width: a lone "Not connected" in the left
/// half of a wide page looked like the right half had failed to load.
nonisolated struct PanelColumns: Layout {
    private let spacing: CGFloat
    private let split: ColumnSplit

    init(spacing: CGFloat) {
        self.spacing = spacing
        split = ColumnSplit(spacing: spacing, stickiness: 80)
    }

    struct Cache {
        var split: Int?
    }

    func makeCache(subviews: Subviews) -> Cache { Cache() }

    /// Keeps the split across updates. The default rebuilds the cache from scratch
    /// whenever a subview changes, which is every tick, and the split would be chosen
    /// afresh each time — exactly the hopping this layout exists to avoid.
    func updateCache(_ cache: inout Cache, subviews: Subviews) {}

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache) -> CGSize {
        guard let width = proposal.width, width.isFinite else {
            // An ideal-size query. Answer with one column and leave the split alone.
            let heights = subviews.map { $0.sizeThatFits(.unspecified).height }
            let width = subviews.map { $0.sizeThatFits(.unspecified).width }.max() ?? 0
            return CGSize(width: width, height: split.height(of: heights[...]))
        }
        return CGSize(width: width, height: arrange(width: width, subviews: subviews, cache: &cache).height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache) {
        let plan = arrange(width: bounds.width, subviews: subviews, cache: &cache)
        var y = [bounds.minY, bounds.minY]
        for (index, subview) in subviews.enumerated() {
            let column = index < plan.split ? 0 : 1
            let x = column == 0 ? bounds.minX : bounds.minX + plan.columnWidth + spacing
            subview.place(at: CGPoint(x: x, y: y[column]),
                          anchor: .topLeading,
                          proposal: ProposedViewSize(width: plan.columnWidth, height: plan.heights[index]))
            if plan.heights[index] > 0 { y[column] += plan.heights[index] + spacing }
        }
    }

    private struct Plan {
        /// Subviews before this index are in the left column.
        var split: Int
        var columnWidth: CGFloat
        var heights: [CGFloat]
        var height: CGFloat
    }

    private func arrange(width: CGFloat, subviews: Subviews, cache: inout Cache) -> Plan {
        let columnWidth = subviews.count > 1 ? max((width - spacing) / 2, 0) : width
        let heights = subviews.map { $0.sizeThatFits(ProposedViewSize(width: columnWidth, height: nil)).height }
        let chosen = split.best(for: heights, keeping: cache.split)
        if subviews.count > 1 { cache.split = chosen }
        return Plan(split: chosen, columnWidth: columnWidth, heights: heights,
                    height: split.height(of: heights, splitAt: chosen))
    }
}
