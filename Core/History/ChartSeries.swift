import Foundation

/// One plotted reading, and the unbroken run of readings it belongs to.
nonisolated struct RunPoint<X: Hashable & Sendable>: Identifiable, Hashable, Sendable {
    let x: X
    let value: Double
    let run: Int
    /// The only reading in its run. A line needs two points, so it is drawn as a dot.
    var isAlone = false
    var id: X { x }
}

/// Turns samples into what a chart draws.
///
/// A reading that is missing is left out rather than drawn at zero, and a stretch the app
/// did not watch has no samples at all. A single line through what is left would run
/// straight across each hole as though it had been measured, so every run is a series of
/// its own: the line stops at a hole and starts again after it.
nonisolated enum ChartSeries {
    /// How long a step between two samples may be before it counts as a hole.
    enum Gap: Sendable {
        /// The live chart, which has a sample a second.
        case longerThan(TimeInterval)
        /// A recorded session. Thinning spreads its points out, and sessions recorded up to
        /// 1.9 have wide steps at the start and five-second ones at the end, so each step
        /// is judged against the one before it.
        case unlikeItsNeighbours

        static let live = Gap.longerThan(TrapezoidIntegral.longestStep)
    }

    /// The runs of one quantity. Nil and non-finite values end a run, and so does a hole.
    static func runs<Sample, X>(_ samples: [Sample], gap: Gap, x: (Sample) -> X,
                                value: (Sample) -> Double?) -> [RunPoint<X>]
    where X: Strideable & Hashable & Sendable, X.Stride == TimeInterval {
        let holes = holes(in: samples.map(x), gap: gap)
        var points: [RunPoint<X>] = []
        var run = 0
        var runStart = 0
        func close() {
            guard points.count > runStart else { return }
            if points.count - runStart == 1 { points[runStart].isAlone = true }
            runStart = points.count
            run += 1
        }
        for (index, sample) in samples.enumerated() {
            if holes.contains(index) { close() }
            guard let value = value(sample), value.isFinite else {
                close()
                continue
            }
            points.append(RunPoint(x: x(sample), value: value, run: run))
        }
        close()
        return points
    }

    /// The indices of the samples that come after a hole.
    private static func holes<X>(in positions: [X], gap: Gap) -> Set<Int>
    where X: Strideable, X.Stride == TimeInterval {
        let steps = zip(positions, positions.dropFirst()).map { $0.distance(to: $1) }
        var holes: Set<Int> = []
        switch gap {
        case .longerThan(let limit):
            for (index, step) in steps.enumerated() where step > limit { holes.insert(index + 1) }
        case .unlikeItsNeighbours:
            // A session this short was never thinned, so its points are five seconds apart.
            let wasThinned = positions.count >= SessionRecorder.sampleLimit / 2
            var usual = wasThinned ? steps.prefix(3).min() ?? 0 : SessionRecorder.sampleInterval
            for (index, step) in steps.enumerated() {
                if step > max(30, usual * 3) { holes.insert(index + 1) } else { usual = step }
            }
        }
        return holes
    }

    /// At most about `limit` points, keeping the lowest and the highest of every bucket so
    /// that no spike is lost, and never joining two runs.
    static func thinned<X>(_ points: [RunPoint<X>], to limit: Int = 400) -> [RunPoint<X>] {
        guard points.count > limit else { return points }
        let bucket = max(2, Int((Double(points.count) / Double(limit / 2)).rounded(.up)))
        var kept: [RunPoint<X>] = []
        var start = 0
        while start < points.count {
            var end = start + 1
            while end < points.count, end - start < bucket, points[end].run == points[start].run { end += 1 }
            let slice = points[start..<end]
            if let low = slice.indices.min(by: { points[$0].value < points[$1].value }),
               let high = slice.indices.max(by: { points[$0].value < points[$1].value }) {
                // The end of a run as well: a run that does not move has its lowest and its
                // highest in one point, and a line needs two.
                let endsRun = end == points.count || points[end].run != points[start].run
                kept.append(contentsOf: Set(endsRun ? [low, high, end - 1] : [low, high]).sorted().map { points[$0] })
            }
            start = end
        }
        return kept
    }

    /// The stretches of a session spent under thermal throttling, in seconds from its
    /// start. A stretch does not reach across a hole, and a lone sample is an empty range.
    static func throttledRanges(_ samples: [ChargeSample]) -> [ClosedRange<TimeInterval>] {
        let holes = holes(in: samples.map(\.offset), gap: .unlikeItsNeighbours)
        var ranges: [ClosedRange<TimeInterval>] = []
        var extends = false
        for (index, sample) in samples.enumerated() {
            guard sample.throttled else {
                extends = false
                continue
            }
            if extends, !holes.contains(index), let last = ranges.popLast() {
                ranges.append(last.lowerBound...max(last.upperBound, sample.offset))
            } else {
                ranges.append(sample.offset...sample.offset)
            }
            extends = true
        }
        return ranges
    }
}

/// The curve a list row draws, a few dozen points wide.
nonisolated struct Sparkline: Hashable, Sendable {
    /// `x` and `y` both 0…1.
    struct Point: Hashable, Sendable {
        let x: Double
        let y: Double
    }

    let points: [Point]
    /// True for the adapter's power, false for the battery's.
    let isInput: Bool

    /// Points actually drawn. A session holds up to 1,500 samples and a row is a couple of
    /// hundred points wide, so nearly all of them would land on the same pixel column.
    private static let resolution = 64

    /// The adapter's curve when it was measured, otherwise the battery's. Older files
    /// wrote a missing input reading as 0, so "has input samples" cannot decide.
    ///
    /// Placed by time and not by position in the array, since a thinned session has more
    /// samples to the hour at its end. Each bucket keeps its largest value, so thinning
    /// cannot hide a spike, which plain striding would.
    init(_ session: ChargeSession) {
        let isInput = session.totals.measuredInputWattHours != nil
        self.isInput = isInput
        let length = max(session.samples.last?.offset ?? 0, 1)
        var peaks: [Int: Double] = [:]
        for sample in session.samples {
            guard let watts = isInput ? sample.inputWatts : sample.batteryWatts else { continue }
            let bucket = Int(sample.offset / length * Double(Self.resolution - 1))
            peaks[bucket] = max(peaks[bucket] ?? 0, watts)
        }
        let highest = max(peaks.values.max() ?? 0, 0.001)
        points = peaks.sorted { $0.key < $1.key }.map {
            Point(x: Double($0.key) / Double(Self.resolution - 1), y: $0.value / highest)
        }
    }
}
