import Foundation

/// Where the heel starts to curve into the carve when the project has a body: for each line along the neck (each y
/// across it), the body's outer neck-end edge on that line (its furthest crossing toward +X, as
/// `BodyGeometry.edgeAcross` takes it) plus the clearance. Sampled into a table across the neck, lightly smoothed and
/// interpolated, so the heel's curve follows the body's edge without steps.
public struct HeelEdge: Sendable, Equatable {
    /// An edge further than this past the flat heel length (or behind the heel end of the board by more than
    /// `plausibleBehind`) is not the body's neck end: such lines take their neighbours' values.
    public static let plausibleBeyond = 80.0
    public static let plausibleBehind = 20.0
    /// Table spacing across the neck, mm.
    public static let step = 0.5

    /// y of the first sample, and the heel start (edge + clearance) at each sample, `step` apart.
    public let y0: Double
    public let starts: [Double]

    /// nil when the body's outline has no usable edge across the heel at all.
    public init?(body: BodyShape, halfWidth: Double, flatEnd: Double, clearance: Double) {
        let ring = body.outline()
        guard ring.count >= 3, halfWidth > 0 else { return nil }
        let n = Int((2 * halfWidth / Self.step).rounded(.up)) + 1
        let lo = -Self.plausibleBehind, hi = flatEnd + Self.plausibleBeyond
        y0 = -Double(n - 1) * Self.step / 2
        var edge = [Double?](repeating: nil, count: n)
        for k in 0..<n {
            let y = y0 + Double(k) * Self.step
            var best = -Double.infinity
            for i in 0..<ring.count {
                let a = ring[i], b = ring[(i + 1) % ring.count]
                if (a.y > y) != (b.y > y) { best = max(best, a.x + (y - a.y) / (b.y - a.y) * (b.x - a.x)) }
            }
            if best.isFinite, best >= lo, best <= hi { edge[k] = best }
        }
        // Lines that miss the body, or land implausibly far off, take the nearest good line's edge.
        let good = edge.indices.filter { edge[$0] != nil }
        guard !good.isEmpty else { return nil }
        var v = [Double](repeating: 0, count: n)
        for k in 0..<n {
            if let e = edge[k] { v[k] = e; continue }
            let j = good.min { abs($0 - k) < abs($1 - k) }!
            v[k] = edge[j]!
        }
        // Light smoothing (two [1 2 1] passes, about 1 mm) takes the corners off kinks in the outline.
        for _ in 0..<2 {
            var w = v
            for k in 0..<n { w[k] = (v[max(0, k - 1)] + 2 * v[k] + v[min(n - 1, k + 1)]) / 4 }
            v = w
        }
        starts = v.map { max(0, min(hi, $0 + clearance)) }
    }

    /// The heel start on the line at y, interpolated; held at the ends beyond the table.
    public func start(_ y: Double) -> Double {
        let u = (y - y0) / Self.step
        guard u > 0 else { return starts[0] }
        let i = Int(u)
        guard i < starts.count - 1 else { return starts[starts.count - 1] }
        let f = u - Double(i)
        return starts[i] + (starts[i + 1] - starts[i]) * f
    }
}
