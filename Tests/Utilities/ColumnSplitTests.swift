import CoreGraphics
import Testing

@Suite("Two columns of panels")
struct ColumnSplitTests {
    private let split = ColumnSplit(spacing: 20, stickiness: 80)

    @Test("A column is its panels and the spacing between those that drew something")
    func measuresColumn() {
        #expect(split.height(of: [100, 50, 30][...]) == 220)
        #expect(split.height(of: [100, 0, 30][...]) == 150)
        #expect(split.height(of: [0, 0][...]) == 0)
        #expect(split.height(of: ([] as [CGFloat])[...]) == 0)
        #expect(split.height(of: [100, 50, 30], splitAt: 1) == 100)
    }

    @Test("The panels are divided where the columns come out shortest")
    func balances() {
        #expect(split.best(for: [100, 100, 100, 100], keeping: nil) == 2)
        #expect(split.best(for: [300, 100, 100], keeping: nil) == 1)
        #expect(split.best(for: [100, 100, 300], keeping: nil) == 2)
    }

    @Test("A split stays while a better one gains no more than 80 points", arguments: [(180, 1), (181, 2)] as [(CGFloat, Int)])
    func staysPut(last: CGFloat, expected: Int) {
        // Without spacing: 100 + last against 200.
        let split = ColumnSplit(spacing: 0, stickiness: 80)
        #expect(split.best(for: [100, 100, last], keeping: nil) == 2)
        #expect(split.best(for: [100, 100, last], keeping: 1) == expected)
    }

    @Test("A split that no longer exists is not kept")
    func dropsImpossibleSplit() {
        #expect(split.best(for: [100, 100], keeping: 5) == 1)
        #expect(split.best(for: [100, 100], keeping: 0) == 1)
    }

    @Test("One panel, or none, takes everything")
    func leavesOnePanel() {
        #expect(split.best(for: [100], keeping: nil) == 1)
        #expect(split.best(for: [], keeping: 2) == 0)
    }
}
