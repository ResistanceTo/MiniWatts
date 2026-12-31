import Foundation
import Testing

@Suite("Chart lines")
struct ChartSeriesTests {
    private func live(_ samples: [(TimeInterval, Double?)]) -> [RunPoint<TimeInterval>] {
        ChartSeries.runs(samples, gap: .live, x: { $0.0 }, value: { $0.1 })
    }

    private func session(_ offsets: [TimeInterval], value: (TimeInterval) -> Double? = { _ in 10 }) -> [RunPoint<TimeInterval>] {
        ChartSeries.runs(offsets.map { ChargeSample.at($0, input: value($0)) }, gap: .unlikeItsNeighbours, x: \.offset, value: \.inputWatts)
    }

    @Test("A missing reading ends one line and the next reading starts another")
    func breaksAtMissing() {
        let points = live([(0, 1), (1, 2), (2, nil), (3, 4), (4, 5)])
        #expect(points.map(\.x) == [0, 1, 3, 4])
        #expect(points.map(\.run) == [0, 0, 1, 1])
        #expect(points.map(\.value) == [1, 2, 4, 5])
        #expect(!points.contains { $0.isAlone })
    }

    @Test("A value that is not a number is a missing one")
    func breaksAtNonFinite() {
        #expect(live([(0, 1), (1, .nan), (2, 3), (3, .infinity), (4, 5)]).map(\.run) == [0, 1, 2])
    }

    @Test("A reading alone between two holes is marked, since a line needs two")
    func marksLoneReading() {
        let points = live([(0, 1), (1, 2), (2, nil), (3, 4), (4, nil), (5, 6), (6, 7)])
        #expect(points.map(\.isAlone) == [false, false, true, false, false])
        #expect(live([(0, 1)]).map(\.isAlone) == [true])
        #expect(live([]).isEmpty)
        #expect(live([(0, nil), (1, nil)]).isEmpty)
    }

    @Test("On the live chart over ten seconds without a sample is a hole")
    func breaksLiveAtHole() {
        #expect(live([(0, 1), (10, 1), (21, 1), (22, 1)]).map(\.run) == [0, 0, 1, 1])
    }

    @Test("A recorded session breaks where the app was suspended")
    func breaksSessionAtSuspension() {
        let watched = Array(stride(from: 0.0, through: 600, by: 5)), later = Array(stride(from: 3000.0, through: 3600, by: 5))
        let points = session(watched + later)
        #expect(points.count == watched.count + later.count)
        #expect(points.filter { $0.run == 0 }.map(\.x) == watched)
        #expect(points.filter { $0.run == 1 }.map(\.x) == later)
    }

    @Test("A few late ticks are not a suspension")
    func toleratesSlowTicks() {
        #expect(session([0, 5, 10, 38, 43, 48]).allSatisfy { $0.run == 0 })
        #expect(session([0, 5, 10, 41, 46]).last?.run == 1)
    }

    @Test("A session thinned to one point in eighty seconds is one line, but for its hole")
    func keepsThinnedSessionWhole() {
        let even = (0..<900).map { Double($0) * 80 }
        #expect(session(even).allSatisfy { $0.run == 0 })
        let interrupted = even.map { $0 < 30_000 ? $0 : $0 + 2400 }
        #expect(Set(session(interrupted).map(\.run)) == [0, 1])
    }

    @Test("Sessions recorded up to 1.9 have wide steps first and five-second ones last, and are one line too")
    func keepsUnevenSessionWhole() {
        // As repeated halving left them.
        let steps = Array(repeating: 40.0, count: 200) + Array(repeating: 20, count: 200) + Array(repeating: 10, count: 200)
            + Array(repeating: 5, count: 400)
        let offsets = steps.reduce(into: [0.0]) { $0.append($0[$0.count - 1] + $1) }
        #expect(session(offsets).allSatisfy { $0.run == 0 })
        let interrupted = offsets.enumerated().map { $0 < 500 ? $1 : $1 + 2400 }
        #expect(session(interrupted).filter { $0.run == 0 }.count == 500)
        #expect(Set(session(interrupted).map(\.run)) == [0, 1])
    }
}

@Suite("Thinned chart lines")
struct ThinnedSeriesTests {
    private func points(_ values: [(TimeInterval, Double?)]) -> [RunPoint<TimeInterval>] {
        ChartSeries.runs(values, gap: .longerThan(100), x: { $0.0 }, value: { $0.1 })
    }

    /// A slow wave, so that neighbours differ.
    private func wave(_ index: Int) -> Double { 10 + sin(Double(index) / 40) }

    @Test("Up to the limit nothing is touched")
    func leavesShortSeries() {
        let short = points((0..<400).map { (Double($0), wave($0)) })
        #expect(ChartSeries.thinned(short) == short)
    }

    @Test("A single spike and a single dip survive")
    func keepsPeaks() {
        let long = points((0..<1500).map { (Double($0), $0 == 777 ? 60 : $0 == 1201 ? 0.5 : wave($0)) })
        let thinned = ChartSeries.thinned(long)
        #expect(thinned.count <= 400)
        #expect(thinned.contains { $0.x == 777 && $0.value == 60 })
        #expect(thinned.contains { $0.x == 1201 && $0.value == 0.5 })
        #expect(thinned.map(\.x) == thinned.map(\.x).sorted())
    }

    @Test("Runs are never joined, and a lone reading stays")
    func keepsRuns() {
        let long = points((0..<1500).map { (Double($0), [500, 502, 900].contains($0) ? nil : wave($0)) })
        let thinned = ChartSeries.thinned(long)
        #expect(Set(thinned.map(\.run)) == [0, 1, 2, 3])
        #expect(thinned.filter { $0.run == 1 }.map(\.x) == [501])
        #expect(thinned.first { $0.run == 1 }?.isAlone == true)
        #expect(thinned.allSatisfy { point in long.contains(point) })
    }

    @Test("A short run that does not move is still a line: two points, or one marked as alone")
    func keepsFlatRun() {
        // Five equal readings between two holes.
        let long = points((0..<1500).map { index in
            (Double(index), index == 700 || index == 706 ? nil : (700..<706).contains(index) ? 12 : wave(index))
        })
        #expect(long.filter { $0.run == 1 }.count == 5)
        let flat = ChartSeries.thinned(long).filter { $0.run == 1 }
        #expect(flat.count >= 2 || flat.first?.isAlone == true, "\(flat)")
    }
}

@Suite("Throttled stretches")
struct ThrottledRangesTests {
    private func ranges(_ samples: [(TimeInterval, Bool)]) -> [ClosedRange<TimeInterval>] {
        ChartSeries.throttledRanges(samples.map { ChargeSample.at($0.0, throttled: $0.1) })
    }

    @Test("Neighbouring samples are one stretch")
    func joinsNeighbours() {
        #expect(ranges([(0, false), (5, true), (10, true), (15, true), (20, false), (25, true), (30, true)]) == [5...15, 25...30])
    }

    @Test("A stretch does not reach across a hole")
    func breaksAtHole() {
        #expect(ranges([(0, true), (5, true), (3000, true), (3005, true)]) == [0...5, 3000...3005])
    }

    @Test("A lone sample is an empty stretch at its own place")
    func keepsLoneSample() {
        #expect(ranges([(0, false), (5, true), (10, false)]) == [5...5])
        #expect(ranges([(0, false)]).isEmpty)
        #expect(ranges([]).isEmpty)
    }
}

@Suite("Sparkline")
struct SparklineTests {
    private func session(_ samples: [ChargeSample], input: Double = 0) -> ChargeSession {
        var session = ChargeSession(start: Tick.start, percent: 50, isWireless: false)
        session.samples = samples
        session.totals.inputWattHours = input
        return session
    }

    @Test("The adapter's curve where it was measured, the battery's where it was not")
    func picksCurve() {
        // Files from before 1.5 have a missing input as 0.
        let samples = [ChargeSample.at(0, input: 0, battery: 5), .at(63, input: 0, battery: 10)]
        let battery = Sparkline(session(samples))
        #expect(!battery.isInput)
        #expect(battery.points == [.init(x: 0, y: 0.5), .init(x: 1, y: 1)])
        #expect(Sparkline(session([.at(0, input: 20, battery: 5), .at(63, input: 10, battery: 10)], input: 5)).points
            == [.init(x: 0, y: 1), .init(x: 1, y: 0.5)])
    }

    @Test("Points sit where they are in time, not in the list")
    func placesByTime() {
        // Thinned more at the start than at the end.
        let sparkline = Sparkline(session([0, 630, 1260, 1265, 1270].map { ChargeSample.at($0, battery: 10) }))
        #expect(near(sparkline.points[1].x, 0.5, within: 1.0 / 63))
        #expect(sparkline.points.last?.x == 1)
    }

    @Test("A long session comes down to 64 points and keeps its spike")
    func keepsSpike() {
        let sparkline = Sparkline(session((0..<1500).map { .at(Double($0) * 5, battery: $0 == 701 ? 40 : 10) }))
        #expect(sparkline.points.count == 64)
        #expect(sparkline.points.filter { $0.y == 1 }.count == 1)
        #expect(sparkline.points.filter { $0.y == 0.25 }.count == 63)
    }

    @Test("Nothing to draw is no points, and a battery that gave power is not drawn below zero")
    func handlesEmptyCurves() {
        #expect(Sparkline(session([])).points.isEmpty)
        #expect(Sparkline(session([.at(0), .at(5)])).points.isEmpty)
        #expect(Sparkline(session([.at(0, battery: -3), .at(5, battery: 0)])).points.allSatisfy { $0.y == 0 })
    }
}
