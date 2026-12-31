import CoreGraphics

/// Where a run of panels is divided between two columns, in reading order: the first ones
/// go down the left, the rest down the right.
nonisolated struct ColumnSplit: Hashable, Sendable {
    var spacing: CGFloat
    /// How much taller a kept split may be before it is given up for a better one.
    var stickiness: CGFloat

    /// The height of a column: its panels plus the spacing between them. A panel with no
    /// height — a conditional that drew nothing — takes no spacing either.
    func height(of heights: ArraySlice<CGFloat>) -> CGFloat {
        let drawn = heights.filter { $0 > 0 }
        guard !drawn.isEmpty else { return 0 }
        return drawn.reduce(0, +) + spacing * CGFloat(drawn.count - 1)
    }

    /// The height of both columns when the first `split` panels go left.
    func height(of heights: [CGFloat], splitAt split: Int) -> CGFloat {
        max(height(of: heights[..<split]), height(of: heights[split...]))
    }

    /// The split that makes the columns come out shortest, or `previous` while that is
    /// nearly as good.
    func best(for heights: [CGFloat], keeping previous: Int?) -> Int {
        guard heights.count > 1 else { return heights.count }
        let splits = 1..<heights.count
        let best = splits.min { height(of: heights, splitAt: $0) < height(of: heights, splitAt: $1) } ?? 1
        if let previous, splits.contains(previous),
           height(of: heights, splitAt: previous) <= height(of: heights, splitAt: best) + stickiness {
            return previous
        }
        return best
    }
}
