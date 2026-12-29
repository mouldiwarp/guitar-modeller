import Foundation
import simd

// The access carve: a scoop out of the top along the treble cutaway, so the hand reaches the high frets. It is a
// `Carve` like the belly's, but measured along the cutaway's own edge, which doubles back on itself.

/// The edge of the treble cutaway, from the wall of the neck pocket round to the tip of the horn.
public struct Cutaway: Sendable {
    public let points: [SIMD2<Double>]
    /// How far along the edge each point is, and the whole of it.
    let along: [Double]
    public let length: Double
    /// The neck pocket: its half width at an X, and the X of its heel end.
    private let pocket: @Sendable (Double) -> Double, heel: Double

    /// nil when the body has no treble cutaway. `fit` is the pocket's clearance round the neck, a side.
    public init?(outline: [SIMD2<Double>], board L: FretboardLayout, fit: Double = 0, bassSide: Double) {
        let n = outline.count
        guard n > 3 else { return nil }
        // From where the neck-end edge crosses the centre line, round the treble side to the tail.
        var start: (x: Double, i: Int, step: Int)?
        for i in 0..<n {
            let a = outline[i], b = outline[(i + 1) % n]
            guard (a.y * bassSide >= 0) != (b.y * bassSide >= 0) else { continue }
            let x = a.x + a.y / (a.y - b.y) * (b.x - a.x)
            if x > start?.x ?? -.infinity { start = b.y * bassSide < 0 ? (x, (i + 1) % n, 1) : (x, i, n - 1) }
        }
        guard let start else { return nil }
        var side: [SIMD2<Double>] = []
        var i = start.i
        while side.count < n, outline[i].y * bassSide < 0 { side.append(outline[i]); i = (i + start.step) % n }
        // The horn's tip is the end of the greatest rise back toward the neck; the bottom of the cutaway is its start.
        var low = 0, bottom = 0, tip = 0, rise = 0.0
        for k in side.indices {
            if side[k].x < side[low].x { low = k }
            if side[k].x - side[low].x > rise { rise = side[k].x - side[low].x; bottom = low; tip = k }
        }
        guard rise > 8 else { return nil }
        let keep: @Sendable (Double) -> Double = { L.taperHalfWidth(at: $0) + fit }
        let clear = { (p: SIMD2<Double>) in abs(p.y) - keep(p.x) }
        var pts: [SIMD2<Double>]
        if let last = side[...tip].lastIndex(where: { clear($0) <= 0 }) {
            guard last < tip else { return nil }
            let a = side[last], b = side[last + 1], f = -clear(a) / max(1e-9, clear(b) - clear(a))
            pts = [a + (b - a) * f] + side[(last + 1)...tip]
        } else {
            pts = Array(side[min(bottom, tip)...tip])
        }
        pts = pts.enumerated().filter { $0.offset == 0 || simd_distance($0.element, pts[$0.offset - 1]) > 1e-9 }.map(\.element)
        var s = [0.0]
        for (a, b) in zip(pts, pts.dropFirst()) { s.append(s[s.count - 1] + simd_distance(a, b)) }
        guard s[s.count - 1] > 15 else { return nil }
        points = pts; along = s; length = s[s.count - 1]; pocket = keep; heel = -fit
    }

    /// How far `p` is outside the neck pocket; below zero inside it.
    func clear(_ p: SIMD2<Double>) -> Double { max(abs(p.y) - pocket(p.x), heel - p.x) }

    /// `p`, or the nearest place across from it on the pocket's wall if it is inside.
    func outside(_ p: SIMD2<Double>) -> SIMD2<Double> {
        clear(p) >= 0 ? p : SIMD2(p.x, pocket(p.x) * (points[points.count - 1].y < 0 ? -1 : 1))
    }

    func point(at s: Double) -> SIMD2<Double> {
        let s = min(length, max(0, s)), k = max(1, along.firstIndex { $0 >= s } ?? 1)
        return points[k - 1] + (points[k] - points[k - 1]) * ((s - along[k - 1]) / (along[k] - along[k - 1]))
    }

    /// The nearest place on the edge to `p`: how far along it is, and how far off.
    func nearest(_ p: SIMD2<Double>) -> (s: Double, distance: Double) {
        var best = (s: 0.0, distance: Double.infinity)
        for k in 1..<points.count {
            let a = points[k - 1], ab = points[k] - a
            let t = min(1, max(0, simd_dot(p - a, ab) / simd_length_squared(ab))), d = simd_distance(p, a + ab * t)
            if d < best.distance { best = (along[k - 1] + (along[k] - along[k - 1]) * t, d) }
        }
        return best
    }
}

/// An access carve on a particular body. `position` and `length` are along the cutaway's edge: 0 its start by the
/// neck pocket, 1 the tip of the horn. Its line is a smooth spline from one end on the edge, through the middle handle,
/// to the other end on the edge.
public struct AccessField: Sendable {
    /// The carve as cut. Where the one asked for would run out of the wood or into the neck pocket, this is the
    /// nearest that doesn't: the curve is bent differently as a whole, never cut off.
    public let carve: Carve
    /// Whether that is just what was asked for.
    let asAsked: Bool
    public let edge: Cutaway
    private let outline: [SIMD2<Double>]
    /// The line where the carve meets the flat top, both ends on the body's edge.
    private let line: [SIMD2<Double>]
    /// The part of the body between the line and the edge.
    private let region: [SIMD2<Double>]
    private let box: (min: SIMD2<Double>, max: SIMD2<Double>)
    /// The middle handle's two arms, which are the curve's own control points there.
    private let arms: (tail: SIMD2<Double>, neck: SIMD2<Double>)
    private let from: Double, to: Double
    public var reach: Double { carve.width }

    static let peaks = 0.15...0.85
    private static let perSide = 24

    public init(_ carve: Carve, edge: Cutaway, outline: [SIMD2<Double>]) {
        self.edge = edge; self.outline = outline
        let c = carve.position * edge.length
        let a = min(edge.length - 1, max(0, c - carve.length / 2)), b = max(a + 1, min(edge.length, c + carve.length / 2))
        from = a; to = b
        let inward = Self.inward(edge, outline)
        /// How many of the line's points are where they shouldn't be.
        func wrong(_ c: Carve) -> Int {
            Self.curve(c, edge, a, b, inward).line.dropFirst().dropLast().filter { p in
                edge.clear(p) < -0.05 || !Geometry2D.contains(outline, p)
            }.count
        }
        var best = (carve: carve, wrong: wrong(carve))
        asAsked = best.wrong == 0
        /// The nearest reach that works, for `c`'s bend, no further than `most` from the one asked for.
        func search(_ c: Carve, _ most: Double) {
            var step = 1.0
            while best.wrong > 0, step <= most {
                for r in [carve.width - step, carve.width + step] where best.wrong > 0 && r >= 2 && r <= 80 {
                    var n = c
                    n.width = r
                    let w = wrong(n)
                    if w < best.wrong { best = (n, w) }
                }
                step += step < 10 ? 1 : 3
            }
        }
        search(carve, 15)
        // None near it does: ease the bend toward plainer ones, and only then go further.
        for most in [15.0, 78] {
            for t in [0.34, 0.67, 1] {
                for (lean, round) in [(0.5, 0.0), (0.6, 0.0), (0.4, 0.0), (0.5, -1.0), (0.7, 0.0)] where best.wrong > 0 {
                    var n = carve
                    n.lean += (lean - n.lean) * t; n.roundness += (round - n.roundness) * t
                    search(n, most)
                }
            }
        }
        self.carve = best.carve
        let made = Self.curve(best.carve, edge, a, b, inward)
        line = made.line; arms = made.arms
        // Back along the edge from the far end.
        var ring = line
        ring += zip(edge.points, edge.along).filter { $0.1 > a + 1e-6 && $0.1 < b - 1e-6 }.map(\.0).reversed()
        region = ring
        box = Geometry2D.bounds([ring])
    }

    /// The starting carve for a cutaway: from its start by the pocket, dying away before the horn's tip.
    public static func standard(_ edge: Cutaway?) -> Carve {
        let all = edge?.length ?? 100, long = min(Carve.accessLengths.upperBound, max(Carve.accessLengths.lowerBound, all * 0.85))
        var c = Carve(position: min(1, long / 2 / all), length: long, width: 25, depth: 14, scoop: 0.3)
        c.peak = 0.5; c.round = 0
        return c
    }

    /// +1 when the wood is to the left going along the edge, otherwise -1.
    private static func inward(_ edge: Cutaway, _ outline: [SIMD2<Double>]) -> Double {
        let t = tangent(edge, edge.length / 2)
        return Geometry2D.contains(outline, edge.point(at: edge.length / 2) + SIMD2(-t.y, t.x)) ? 1 : -1
    }

    private static func tangent(_ edge: Cutaway, _ s: Double) -> SIMD2<Double> {
        // Over a fair length, so small bumps in the outline don't show in the line.
        simd_normalize(edge.point(at: s + 8) - edge.point(at: s - 8))
    }

    /// How far along a carve `v` is on a scale where its peak is always at 0 and its ends at -1 and 1.
    private static func scale(_ v: Double, peak m: Double) -> Double { 2 * v * (1 - m) / (v * (1 - m) + (1 - v) * m) - 1 }

    private static let armMiddle = 0.44, armSpread = 0.2
    /// How long the arms are, as a part of the distance from the middle to each end.
    private static func armPart(_ roundness: Double) -> Double { armMiddle + armSpread * roundness }

    /// Two cubic curves, from each end to the middle, running straight through it and leaving the body's edge at a
    /// shallow angle, so the taper is clean.
    private static func curve(_ carve: Carve, _ edge: Cutaway, _ a: Double, _ b: Double, _ inward: Double)
        -> (line: [SIMD2<Double>], arms: (SIMD2<Double>, SIMD2<Double>)) {
        let s = a + (b - a) * carve.lean, t = tangent(edge, s)
        let m = edge.point(at: s) + SIMD2(-t.y, t.x) * inward * carve.width, p = edge.point(at: a), q = edge.point(at: b)
        let along = simd_normalize(simd_normalize(m - p) + simd_normalize(q - m) + t * 1e-6), k = armPart(carve.roundness)
        // A cubic stays within its control points, so with none of them in the pocket the curve runs along the pocket's
        // wall rather than into it. An arm that would reach in is shortened, though not so far that the bend turns sharp;
        // if that is not enough, both turn together toward the wall's direction. An end's own control point is laid
        // along the wall.
        var dir = along, longP = k * simd_distance(m, p), longQ = k * simd_distance(q, m)
        func fit(_ way: Double, _ long: inout Double) {
            func into(_ d: SIMD2<Double>, _ l: Double) -> Bool { edge.clear(m + d * way * l) < 0 }
            guard edge.clear(m) > 0, into(dir, long) else { return }
            let least = long * 0.6
            if !into(dir, least) {
                var lo = least, hi = long
                for _ in 0..<30 { let l = (lo + hi) / 2; if into(dir, l) { hi = l } else { lo = l } }
                long = lo
                return
            }
            long = least
            let to = SIMD2((way * dir).x < 0 ? -1.0 : 1.0, 0) * way, was = dir
            var lo = 0.0, hi = 1.0
            for _ in 0..<30 {
                let t = (lo + hi) / 2
                if into(simd_normalize(was * (1 - t) + to * t), least) { lo = t } else { hi = t }
            }
            dir = simd_normalize(was * (1 - hi) + to * hi)
        }
        fit(-1, &longP); fit(1, &longQ)
        let armP = m - dir * longP, armQ = m + dir * longQ
        /// Out from an end along the edge (`way` +1 or -1), turned into the wood toward its arm.
        func leave(_ end: SIMD2<Double>, _ s: Double, _ way: Double, _ arm: SIMD2<Double>) -> SIMD2<Double> {
            let e = simd_normalize(edge.point(at: s + way * 5) - end), n = SIMD2(-e.y, e.x) * inward * way, d = arm - end
            let turn = max(0.14, 0.85 * atan2(simd_dot(d, n), simd_dot(d, e)))
            return edge.outside(end + (e * cos(turn) + n * sin(turn)) * 0.36 * simd_distance(m, end))
        }
        func cubic(_ c: [SIMD2<Double>]) -> [SIMD2<Double>] {
            (0...perSide).map { i in
                let t = Double(i) / Double(perSide), u = 1 - t
                return c[0] * (u * u * u) + c[1] * (3 * u * u * t) + c[2] * (3 * u * t * t) + c[3] * (t * t * t)
            }
        }
        return (cubic([p, leave(p, a, 1, armP), armP, m]) + cubic([m, armQ, leave(q, b, -1, armQ), q]).dropFirst(), (armP, armQ))
    }

    /// Full depth at the edge by the middle handle, easing to nothing at the line and, along the edge, at both ends.
    public func depth(at p: SIMD2<Double>) -> Double {
        guard carve.depth > 0, edge.clear(p) > 0, simd_reduce_max(simd_max(box.min - p, p - box.max)) < 0.01 else { return 0 }
        let near = edge.nearest(p)
        guard near.distance < 0.01 || Geometry2D.contains(region, p) else { return 0 }
        var sum = 0.0, weight = 0.0
        // Where two places on the edge are about as near they are blended, which keeps the surface free of steps.
        for k in 1..<edge.points.count {
            let a = edge.points[k - 1], ab = edge.points[k] - a, l = edge.along[k] - edge.along[k - 1]
            let t = min(1, max(0, simd_dot(p - a, ab) / simd_length_squared(ab)))
            let w = l * exp((near.distance - simd_distance(p, a + ab * t)) / 1.5)
            sum += w * (edge.along[k - 1] + l * t); weight += w
        }
        let v = (sum / weight - from) / (to - from)
        guard v > 0, v < 1 else { return 0 }
        let u = Self.scale(v, peak: carve.lean)
        var off = Double.infinity
        for (a, b) in zip(line, line.dropFirst()) { off = min(off, Geometry2D.segmentDistance(p, a, b)) }
        return carve.depth * pow(1 - u * u, 1.5) * pow(off / max(1e-9, off + near.distance), pow(2.2, carve.scoop))
    }

    public func boundary() -> [SIMD2<Double>] { line }

    private var middle: SIMD2<Double> { line[Self.perSide] }

    /// The two ends, on the body's edge, the middle, and the middle's two arms.
    public var grips: [(grip: Carve.Grip, at: SIMD2<Double>)] {
        [(.tail, line[0]), (.neck, line[line.count - 1]), (.middle, middle), (.tailArm, arms.tail), (.neckArm, arms.neck)]
    }

    /// The carve after a grip has been dragged by `d`. `.tail` is the end by the neck pocket and `.neck` the one by the
    /// horn: each slides along the body's edge and leaves the rest where it is. The middle goes anywhere, bending the
    /// curve; its arms make the bend rounder (pulled out) or more pointed (pushed in). The line moves the whole carve.
    /// The middle and its arms stop where the curve would leave the wood or run into the pocket.
    public func dragged(_ grip: Carve.Grip, by d: SIMD2<Double>) -> Carve {
        let there = moved(grip, by: d)
        guard asAsked || carve != there, grip != .tail, grip != .neck else { return there }
        func fits(_ c: Carve) -> Bool { AccessField(c, edge: edge, outline: outline).asAsked }
        if fits(there) { return there }
        var lo = 0.0, hi = 1.0, last = carve
        for _ in 0..<9 {
            let mid = (lo + hi) / 2, c = moved(grip, by: d * mid)
            if fits(c) { lo = mid; last = c } else { hi = mid }
        }
        return last
    }

    private func moved(_ grip: Carve.Grip, by d: SIMD2<Double>) -> Carve {
        var c = carve
        func clamp(_ v: Double, _ r: ClosedRange<Double>) -> Double { min(r.upperBound, max(r.lowerBound, v)) }
        guard let start = grips.first(where: { $0.grip == (grip == .line ? .middle : grip) })?.at else { return c }
        let p = start + d, peak = from + (to - from) * carve.lean
        func span(_ a: Double, _ b: Double) {
            c.length = b - a
            c.position = (a + b) / 2 / edge.length
        }
        /// The reach that brings the middle, `s` along the edge, to `p`.
        func reachIn(at s: Double) {
            let t = Self.tangent(edge, s), n = SIMD2(-t.y, t.x) * Self.inward(edge, outline)
            c.width = clamp(simd_dot(p - edge.point(at: s), n), Carve.accessWidths)
        }
        let least = min(Carve.accessLengths.lowerBound, edge.length)
        switch grip {
        case .tail, .neck:
            let s = edge.nearest(p).s
            if grip == .tail { span(clamp(s, 0...max(0, to - least)), to) } else { span(from, clamp(s, min(edge.length, from + least)...edge.length)) }
            c.lean = clamp((peak - (c.position * edge.length - c.length / 2)) / c.length, Self.peaks)
        case .middle:
            c.lean = clamp((edge.nearest(p).s - from) / (to - from), Self.peaks)
            reachIn(at: from + (to - from) * c.lean)
        case .line:
            let long = to - from, a = clamp(from + edge.nearest(p).s - edge.nearest(start).s, 0...max(0, edge.length - long))
            span(a, a + long)
            reachIn(at: a + long * c.lean)
        case .tailArm, .neckArm:
            let end = grip == .neckArm ? line[line.count - 1] : line[0], out = simd_dot(p - middle, simd_normalize(start - middle))
            c.roundness = clamp((out / simd_distance(middle, end) - Self.armMiddle) / Self.armSpread, -1...1)
        }
        return c
    }
}

extension Carve {
    public static let accessLengths = 20.0...300.0, accessWidths = 5.0...80.0
    /// `peak` and `round`, with their usual values where they aren't set.
    public var lean: Double { get { min(0.85, max(0.15, peak ?? 0.5)) } set { peak = newValue } }
    public var roundness: Double { get { min(1, max(-1, round ?? 0)) } set { round = newValue } }
}
