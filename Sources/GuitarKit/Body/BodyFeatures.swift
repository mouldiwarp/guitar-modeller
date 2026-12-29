import Foundation
import simd

// What goes onto a body once its outline is settled: the bridge's place, pickup cavities and the two comfort carves.
// Everything is in body coordinates (see BodyShape.swift).

/// Where the strings cross the bridge saddles: one scale length from the nut.
public struct BridgeMarker: Codable, Equatable, Sendable {
    /// Extra distance from the nut for intonation or a particular bridge, in mm (0 = the theoretical scale length).
    public var setback = 0.0
    /// Outer string to outer string at the saddles, in mm (Les Paul tune-o-matic 52.4, vintage Strat about 56).
    public var span = 52.4
    public init() {}

    /// The theoretical saddle line: the scale length from the nut.
    public static func scaleX(_ L: FretboardLayout) -> Double { L.xNut - L.params.scaleLength }
    public func x(_ L: FretboardLayout) -> Double { Self.scaleX(L) - setback }
}

/// One pickup rout.
public struct Pickup: Codable, Equatable, Sendable, Identifiable {
    public enum Slot: String, Codable, CaseIterable, Sendable { case neck, middle, bridge }
    public enum Kind: String, Codable, CaseIterable, Sendable {
        case humbucker, p90, single
        public var title: String {
            switch self {
            case .humbucker: "Humbucker"
            case .p90: "P90"
            case .single: "Single coil"
            }
        }
        /// Typical rout sizes in mm: along the strings, across them, and deep. Check against the pickup to be fitted.
        public var size: (width: Double, length: Double, depth: Double) {
            switch self {
            case .humbucker: (40, 72, 19)
            case .p90: (36, 87, 18)
            case .single: (22, 86, 18)
            }
        }
    }

    public var slot: Slot
    public var kind: Kind
    /// The pickup's centre, toward the neck from the theoretical saddle line (setback not included), in mm.
    public var fromSaddle: Double
    /// Degrees turned so the treble end is nearer the bridge.
    public var slant: Double
    public var width: Double
    public var length: Double
    public var depth: Double
    // The finer points of its shape; optional, so routs saved without them still open (as the typical shape).
    /// Corner radius.
    public var corner: Double?
    /// A humbucker's tabs for its legs and height screws: their width along the strings, and how far each sticks out.
    public var tabWidth: Double?
    public var tabLength: Double?
    public var id: Slot { slot }

    public var cornerRadius: Double {
        get { corner ?? (kind == .humbucker ? 3 : kind == .p90 ? 8 : max(0, min(width, length) / 2 - 0.05)) }
        set { corner = newValue }
    }
    public var tabs: (width: Double, length: Double) { kind == .humbucker ? (tabWidth ?? 13, tabLength ?? 7) : (0, 0) }
    /// Its whole length across the strings, tabs included.
    public var overall: Double { length + 2 * max(0, tabs.length) }

    /// Takes the size and shape of another, but not its place.
    public mutating func copyShape(of p: Pickup) {
        width = p.width; length = p.length; depth = p.depth
        corner = p.corner; tabWidth = p.tabWidth; tabLength = p.tabLength
    }
    /// Back to the typical size and shape for its kind.
    public mutating func resetShape() {
        (width, length, depth) = kind.size
        corner = nil; tabWidth = nil; tabLength = nil
    }

    public init(slot: Slot, kind: Kind, fromSaddle: Double, slant: Double = 0) {
        self.slot = slot; self.kind = kind; self.fromSaddle = fromSaddle; self.slant = slant
        (width, length, depth) = kind.size
    }

    /// Where the bridge pickup's cavity starts: from the scale line to its bridge-side edge.
    public static let bridgeGap = 36.5
    /// Wood left between the neck pickup's cavity and the heel pocket.
    public static let neckGap = 5.0

    /// The starting place for a pickup of this kind in this slot: the bridge pickup `bridgeGap` from the scale line, the
    /// neck pickup `neckGap` from the heel pocket (cut `fit` larger a side), the middle one halfway between them.
    public static func standard(_ slot: Slot, _ kind: Kind, board L: FretboardLayout, fit: Double = 0) -> Pickup {
        var p = Pickup(slot: slot, kind: kind, fromSaddle: 0, slant: slot == .bridge && kind == .single ? 10 : 0)
        p.place(board: L, fit: fit)
        return p
    }

    /// Moves it to its slot's starting place, whatever its size and slant.
    public mutating func place(board L: FretboardLayout, fit: Double = 0) {
        var bridge = self, neck = self
        bridge.setFromScaleLine(Self.bridgeGap, board: L)
        neck.setToHeel(Self.neckGap, board: L, fit: fit)
        let d: Double = switch slot {
        case .bridge: bridge.fromSaddle
        case .neck: neck.fromSaddle
        case .middle: (bridge.fromSaddle + neck.fromSaddle) / 2
        }
        fromSaddle = (d * 100).rounded() / 100
    }

    /// How far the cavity reaches from its centre along the body, slant included: toward the bridge and toward the neck.
    private func reach(board L: FretboardLayout) -> (back: Double, front: Double) {
        let x = ring(board: L).map(\.x), c = centre(board: L).x
        return (c - (x.min() ?? c), (x.max() ?? c) - c)
    }

    /// From the scale line to the cavity's bridge-side edge, in mm.
    public func fromScaleLine(board L: FretboardLayout) -> Double { fromSaddle - reach(board: L).back }
    public mutating func setFromScaleLine(_ d: Double, board L: FretboardLayout) { fromSaddle = d + reach(board: L).back }

    /// From the cavity's neck-side edge to the heel pocket's end (the neck's heel when `fit` is 0), in mm.
    public func toHeel(board L: FretboardLayout, fit: Double = 0) -> Double {
        -fit - BridgeMarker.scaleX(L) - fromSaddle - reach(board: L).front
    }
    public mutating func setToHeel(_ d: Double, board L: FretboardLayout, fit: Double = 0) {
        fromSaddle = -fit - BridgeMarker.scaleX(L) - reach(board: L).front - d
    }

    public func centre(board L: FretboardLayout) -> SIMD2<Double> { SIMD2(BridgeMarker.scaleX(L) + fromSaddle, 0) }

    /// The rout's plan outline, counter-clockwise. A humbucker has a tab at each end for the height screws.
    public func ring(board L: FretboardLayout, bassSide: Double = BodyTrace.bassSideY) -> [SIMD2<Double>] {
        // Positive slant: the treble end (away from the bass side) moves toward the bridge (-X).
        let a = -slant * .pi / 180 * bassSide, c = cos(a), s = sin(a), o = centre(board: L)
        return shapeRing.map { o + SIMD2(c * $0.x - s * $0.y, s * $0.x + c * $0.y) }
    }

    /// The same about its own middle, not slanted: X along the strings.
    public var shapeRing: [SIMD2<Double>] {
        let u = max(5, width) / 2, v = max(10, length) / 2
        let local: [SIMD2<Double>]
        let radius = max(0, min(cornerRadius, min(u, v) - 0.05))
        let e = min(max(2, tabs.width) / 2, u - 2), ear = v + tabs.length
        switch kind {
        case .humbucker where tabs.length > 0.1:
            local = [[-u, -v], [-e, -v], [-e, -ear], [e, -ear], [e, -v], [u, -v], [u, v], [e, v], [e, ear], [-e, ear], [-e, v], [-u, v]]
        default:
            local = [[-u, -v], [u, -v], [u, v], [-u, v]]
        }
        return Self.rounded(local, radius: radius)
    }

    /// The convex corners of a counter-clockwise polygon rounded to `radius` (or as much as the edges allow).
    static func rounded(_ r: [SIMD2<Double>], radius: Double, steps: Int = 8) -> [SIMD2<Double>] {
        let n = r.count
        var out: [SIMD2<Double>] = []
        for i in 0..<n {
            let p = r[i], a = r[(i + n - 1) % n], b = r[(i + 1) % n]
            let u = simd_normalize(a - p), w = simd_normalize(b - p)
            let turn = (p - a).x * (b - p).y - (p - a).y * (b - p).x
            let t = min(radius, min(simd_distance(a, p), simd_distance(b, p)) / 2)
            guard turn > 0, t > 0.05 else { out.append(p); continue }
            let p0 = p + u * t, p1 = p + w * t, centre = p + (u + w) * t   // right-angled corners
            for k in 0...steps {
                let f = Double(k) / Double(steps) * .pi / 2
                let q = centre + (p0 - centre) * cos(f) + (p1 - centre) * sin(f)
                if out.last.map({ simd_distance($0, q) > 1e-3 }) ?? true { out.append(q) }
            }
        }
        while out.count > 3, simd_distance(out[0], out[out.count - 1]) <= 1e-3 { out.removeLast() }
        return out
    }
}

/// The belly cut: wood taken off the back along the bass-side edge, deepest at the edge and dying away inward and
/// toward both ends.
public struct Carve: Codable, Equatable, Sendable {
    /// Where its middle is along the body: 0 the tail, 1 the neck end.
    public var position: Double
    /// How far it runs along the body, and how far in from the edge at its middle, in mm.
    public var length: Double
    public var width: Double
    /// Wood removed at the edge, at its middle, in mm.
    public var depth: Double
    /// The section's shape: 0 a flat bevel, below 0 rounded over, above 0 scooped.
    public var scoop = 0.0
    // The access carve's curve only; optional, so carves saved without them still open.
    /// Where along the carve its line reaches furthest in: 0 one end, 1 the other.
    public var peak: Double?
    /// The bend of its line there: -1 pointed, 1 round.
    public var round: Double?

    public init(position: Double, length: Double, width: Double, depth: Double, scoop: Double = 0) {
        self.position = position; self.length = length; self.width = width; self.depth = depth; self.scoop = scoop
    }

    /// The belly cut in the back, about the waist.
    public static let belly = Carve(position: 0.55, length: 230, width: 63, depth: 17, scoop: 0.4)
    public static let lengths = 60.0...450.0, widths = 20.0...180.0

    /// What can be taken hold of on the plan: the line itself, a handle at its tail or neck end, or the one at its middle
    /// (which has two arms on the access carve).
    public enum Grip: Equatable, Sendable { case line, tail, neck, middle, tailArm, neckArm }
    /// How far along the carve the end handles are, clear of the outline's own points.
    static let gripInset = 0.14

    /// Where the handles are on a particular outline, or none when the carve is off the body.
    public func grips(outline: [SIMD2<Double>], bassSide: Double) -> [(grip: Grip, at: SIMD2<Double>)] {
        let f = CarveField(self, outline: outline, bassSide: bassSide), line = f.boundary()
        guard line.count > 1 else { return [] }
        return [(.tail, Self.gripInset), (.middle, 0.5), (.neck, 1 - Self.gripInset)].map { grip, t in
            let x = f.centreX + (t - 0.5) * length
            // Where the carve runs off the body, the nearest place that is on it.
            return (grip, f.boundary(at: x) ?? line.min { abs($0.x - x) < abs($1.x - x) }!)
        }
    }

    /// This carve after a grip has been dragged by `d`. An end handle leaves the other end where it is, the middle one
    /// only changes the reach, and the line takes the whole carve along with it.
    public func dragged(_ grip: Grip, by d: SIMD2<Double>, outline: [SIMD2<Double>], bassSide: Double) -> Carve {
        var c = self
        let b = Geometry2D.bounds([outline]), long = max(1, b.max.x - b.min.x)
        func clamp(_ v: Double, _ r: ClosedRange<Double>) -> Double { min(r.upperBound, max(r.lowerBound, v)) }
        switch grip {
        case .tail, .neck:
            let way = grip == .neck ? 1.0 : -1.0
            // The handle is part way along, so the end moves a little further than it does.
            c.length = clamp(length + way * d.x / (1 - Self.gripInset), Self.lengths)
            c.position = clamp(position + way * (c.length - length) / 2 / long, 0...1)
        case .line, .middle:
            guard let from = grips(outline: outline, bassSide: bassSide).first(where: { $0.grip == .middle })?.at else { return self }
            if grip == .line { c.position = clamp(position + d.x / long, 0...1) }
            let f = CarveField(c, outline: outline, bassSide: bassSide)
            if let w = f.reach(to: SIMD2(f.centreX, from.y + d.y)) { c.width = clamp(w, Self.widths) }
        case .tailArm, .neckArm: break   // the access carve's only
        }
        return c
    }
}

/// The forearm carve: a flat bevel on the top, from a straight line down to the bass edge.
public struct Bevel: Codable, Equatable, Sendable {
    /// Where the line is held: along the body (0 the tail, 1 the neck end) and in from the bass edge there, in mm.
    public var position: Double
    public var inset: Double
    /// Degrees from the centre line; positive runs further from it toward the neck.
    public var angle: Double
    /// The drop below the top at the point of the edge furthest from the line, in mm.
    public var depth: Double

    public init(position: Double, inset: Double, angle: Double, depth: Double) {
        self.position = position; self.inset = inset; self.angle = angle; self.depth = depth
    }

    public static let forearm = Bevel(position: 0.27, inset: 70, angle: 18, depth: 10)
    public static let angles = -30.0...75.0

    /// Anything missing (such as a project saved with the earlier curved carve) takes the standard value.
    public init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self), s = Bevel.forearm
        position = try c.decodeIfPresent(Double.self, forKey: .position) ?? s.position
        inset = try c.decodeIfPresent(Double.self, forKey: .inset) ?? s.inset
        angle = try c.decodeIfPresent(Double.self, forKey: .angle) ?? s.angle
        depth = try c.decodeIfPresent(Double.self, forKey: .depth) ?? s.depth
    }

    /// The bass edge at `x`, as a distance from the centre line.
    static func edge(at x: Double, outline: [SIMD2<Double>], bassSide: Double) -> Double? {
        var best: Double?
        for i in 0..<outline.count {
            let a = outline[i], b = outline[(i + 1) % outline.count]
            guard (a.x > x) != (b.x > x) else { continue }
            let y = (a.y + (x - a.x) / (b.x - a.x) * (b.y - a.y)) * bassSide
            if y > 0 { best = max(best ?? 0, y) }
        }
        return best
    }

    /// The point the line is held at.
    public func anchor(outline: [SIMD2<Double>], bassSide: Double) -> SIMD2<Double>? {
        let b = Geometry2D.bounds([outline])
        let x = b.min.x + position * (b.max.x - b.min.x)
        guard let e = Self.edge(at: x, outline: outline, bassSide: bassSide) else { return nil }
        return SIMD2(x, (e - inset) * bassSide)
    }

    /// Holds the line at `p` instead. Ignored if there is no edge there.
    public mutating func hold(at p: SIMD2<Double>, outline: [SIMD2<Double>], bassSide: Double) {
        let b = Geometry2D.bounds([outline])
        guard let e = Self.edge(at: p.x, outline: outline, bassSide: bassSide) else { return }
        position = (p.x - b.min.x) / max(1, b.max.x - b.min.x)
        inset = e - p.y * bassSide
    }
}

/// A bevel on a particular outline: the straight line across it and how far the top drops beyond the line.
public struct BevelField: Sendable {
    let bevel: Bevel
    let anchor: SIMD2<Double>
    /// Square to the line, toward the edge being bevelled.
    let normal: SIMD2<Double>
    /// The line's two ends on the outline.
    public let line: (SIMD2<Double>, SIMD2<Double>)
    /// The part of the body the line cuts off.
    let piece: [SIMD2<Double>]
    let reach: Double

    /// nil when the line doesn't cross the body there.
    public init?(_ bevel: Bevel, outline: [SIMD2<Double>], bassSide: Double) {
        let ring = BodyGeometry.counterClockwise(outline)
        guard let p = bevel.anchor(outline: ring, bassSide: bassSide), Geometry2D.contains(ring, p) else { return nil }
        let a = bevel.angle * .pi / 180
        let d = SIMD2(bassSide * cos(a), sin(a)), n = SIMD2(-d.y, d.x)
        // The nearest crossing of the outline each way along the line.
        var ahead: (t: Double, i: Int)?, behind: (t: Double, i: Int)?
        for i in 0..<ring.count {
            let q = ring[i], e = ring[(i + 1) % ring.count] - q
            let den = d.x * e.y - d.y * e.x
            guard abs(den) > 1e-12 else { continue }
            let w = q - p
            let t = (w.x * e.y - w.y * e.x) / den, u = (w.x * d.y - w.y * d.x) / den
            guard u >= 0, u < 1 else { continue }
            if t >= 0 { if ahead == nil || t < ahead!.t { ahead = (t, i) } }
            else if behind == nil || t > behind!.t { behind = (t, i) }
        }
        guard let ahead, let behind, ahead.i != behind.i else { return nil }
        let from = p + d * behind.t, to = p + d * ahead.t
        var piece = [from, to]
        var i = ahead.i
        while i != behind.i { i = (i + 1) % ring.count; piece.append(ring[i]) }
        let reach = piece.map { simd_dot($0 - p, n) }.max() ?? 0
        guard reach > 0.5 else { return nil }
        self.bevel = bevel; anchor = p; normal = n; line = (from, to); self.piece = piece; self.reach = reach
    }

    public func depth(at p: SIMD2<Double>) -> Double {
        let s = simd_dot(p - anchor, normal)
        guard s > 1e-6, Geometry2D.contains(piece, p) || Geometry2D.ringDistance(piece, p) < 0.01 else { return 0 }
        return bevel.depth * min(1, s / reach)
    }
}

/// A carve on a particular outline, ready to ask how deep it is anywhere.
public struct CarveField: Sendable {
    let carve: Carve
    let bassSide: Double
    let centreX: Double
    /// The outline's edges along the outside of the bass side.
    let edges: [(SIMD2<Double>, SIMD2<Double>)]

    public init(_ carve: Carve, outline: [SIMD2<Double>], bassSide: Double) {
        self.carve = carve
        self.bassSide = bassSide
        let b = Geometry2D.bounds([outline])
        centreX = b.min.x + carve.position * (b.max.x - b.min.x)
        var e: [(SIMD2<Double>, SIMD2<Double>)] = []
        for i in 0..<outline.count {
            let a = outline[i], c = outline[(i + 1) % outline.count]
            // Only the side: a carve is not taken in from the flat of the tail or the neck end.
            if (a.y + c.y) * bassSide > 0, abs(c.x - a.x) >= 0.35 * abs(c.y - a.y) { e.append((a, c)) }
        }
        // Only its outside, too: under a horn, the cutaway's edge is on the bass side as well but is no place for a belly.
        edges = e.filter { a, b in
            let x = (a.x + b.x) / 2, y = (a.y + b.y) / 2 * bassSide
            return !e.contains { c, d in
                (c.x > x) != (d.x > x) && (c.y + (x - c.x) / (d.x - c.x) * (d.y - c.y)) * bassSide > y + 1e-6
            }
        }
    }

    /// How much of the carve is left at `x`: 1 at its middle, 0 at its ends.
    private func window(_ x: Double) -> Double {
        let t = (x - centreX) / max(1, carve.length / 2)
        return max(0, 1 - t * t)
    }

    public func depth(at p: SIMD2<Double>) -> Double {
        let s = window(p.x)
        let w = carve.width * s
        // Fades out before the centre line, so a carve near the tail stays on its own side.
        let side = min(1, max(0, p.y * bassSide / 30))
        guard w > 0.01, carve.depth > 0, side > 0 else { return 0 }
        var d = Double.infinity
        for (a, b) in edges {
            // Nothing nearer than the width can be further off than this along X.
            if min(a.x, b.x) - p.x > w || p.x - max(a.x, b.x) > w { continue }
            d = min(d, Geometry2D.segmentDistance(p, a, b))
        }
        guard d < w else { return 0 }
        return carve.depth * s * side * pow(1 - d / w, pow(2.2, carve.scoop))
    }

    /// The outermost bass edge at `x`.
    private func edge(at x: Double) -> Double? {
        var edge: Double?
        for (a, b) in edges where (a.x > x) != (b.x > x) {
            let y = a.y + (x - a.x) / (b.x - a.x) * (b.y - a.y)
            if y * bassSide > (edge ?? 0) * bassSide { edge = y }
        }
        return edge
    }

    /// The width that brings the middle of the line to `p`; nil where the body has no bass edge.
    func reach(to p: SIMD2<Double>) -> Double? {
        guard let e = edge(at: p.x) else { return nil }
        let y = p.y * bassSide
        guard y < e * bassSide else { return 0 }
        let q = SIMD2(p.x, max(0, y) * bassSide)   // the centre line is never carved
        return edges.map { Geometry2D.segmentDistance(q, $0.0, $0.1) }.min()
    }

    /// The line where the carve meets the flat face, for drawing the plan: at each X, coming in from the bass edge,
    /// the first place with nothing taken off.
    public func boundary(samples: Int = 80) -> [SIMD2<Double>] {
        (0...samples).compactMap { boundary(at: centreX - carve.length / 2 + carve.length * Double($0) / Double(samples)) }
    }

    /// That line's point at `x`, or nil where the body has no bass edge.
    func boundary(at x: Double) -> SIMD2<Double>? {
        guard let edge = edge(at: x) else { return nil }
        var outside = edge, inside = 0.0   // the centre line is never carved
        for _ in 0..<24 {
            let mid = (inside + outside) / 2
            if depth(at: SIMD2(x, mid)) > 0 || abs(mid - edge) < 0.5 { outside = mid } else { inside = mid }
        }
        return SIMD2(x, outside)
    }
}

extension BodyShape {
    public var hasFeatures: Bool { !(pickups ?? []).isEmpty || (forearm?.depth ?? 0) > 0 || (belly?.depth ?? 0) > 0 || (access?.depth ?? 0) > 0 || !(controls ?? []).isEmpty || plate != nil }

    public subscript(slot: Pickup.Slot) -> Pickup? {
        get { pickups?.first { $0.slot == slot } }
        set {
            var all = (pickups ?? []).filter { $0.slot != slot }
            if let newValue { all.append(newValue) }
            pickups = all.isEmpty ? nil : Pickup.Slot.allCases.compactMap { s in all.first { $0.slot == s } }
        }
    }

    /// The pickups that can be routed (wholly inside the body, clear of the neck pocket and of each other), and what
    /// is wrong with the rest or worth knowing about the carves.
    public func routs(board L: FretboardLayout, outline ring: [SIMD2<Double>], pocket: [SIMD2<Double>], fit: Double = 0, bassSide: Double)
        -> (kept: [(pickup: Pickup, ring: [SIMD2<Double>])], warnings: [String]) {
        var kept: [(pickup: Pickup, ring: [SIMD2<Double>])] = [], warnings: [String] = []
        let fields = carveFields(board: L, fit: fit, outline: ring, bassSide: bassSide)
        func dense(_ r: [SIMD2<Double>]) -> [SIMD2<Double>] { Geometry2D.densify(ring: r, maxLen: 1.5) }
        func overlaps(_ a: [SIMD2<Double>], _ b: [SIMD2<Double>]) -> Bool {
            a.count > 2 && b.count > 2 && (dense(a).contains { Geometry2D.contains(b, $0) || Geometry2D.ringDistance(b, $0) < 0.5 }
                || dense(b).contains { Geometry2D.contains(a, $0) })
        }
        if (forearm?.depth ?? 0) > 0, fields.top == nil { warnings.append("Forearm carve: its line is off the body, so it is not cut.") }
        if let f = fields.top, min(f.line.0.y * bassSide, f.line.1.y * bassSide) < 0 {
            warnings.append("Forearm carve: its line crosses the centre line, so it takes wood from the treble side too.")
        }
        if (access?.depth ?? 0) > 0, fields.access == nil { warnings.append("Access carve: this body has no treble cutaway, so it is not cut.") }
        for p in pickups ?? [] {
            let r = p.ring(board: L, bassSide: bassSide)
            let name = "\(p.slot.rawValue.capitalized) \(p.kind.title.lowercased())"
            if dense(r).contains(where: { !Geometry2D.contains(ring, $0) || Geometry2D.ringDistance(ring, $0) < 1 }) {
                warnings.append("\(name): runs off the body, so it is not routed.")
            } else if overlaps(r, pocket) {
                warnings.append("\(name): runs into the neck pocket, so it is not routed.")
            } else if let other = kept.first(where: { overlaps(r, $0.ring) }) {
                warnings.append("\(name): overlaps the \(other.pickup.slot.rawValue) pickup, so it is not routed.")
            } else {
                let wood = dense(r).map { thickness - p.depth - (fields.back?.depth(at: $0) ?? 0) }.min() ?? thickness
                if wood < 6 { warnings.append(String(format: "%@: only %.1f mm of wood under it.", name, max(0, wood))) }
                if dense(r).contains(where: { (fields.top?.depth(at: $0) ?? 0) > 0.5 }) { warnings.append("\(name): the forearm carve reaches it.") }
                if dense(r).contains(where: { (fields.access?.depth(at: $0) ?? 0) > 0.5 }) { warnings.append("\(name): the access carve reaches it.") }
                kept.append((p, r))
            }
        }
        return (kept, warnings)
    }

    /// A line on the plan: the saddle line, a pickup rout or the edge of a carve.
    public struct PlanLine: Sendable {
        public var layer: String
        public var points: [SIMD2<Double>]
        public var closed: Bool
    }

    public func planLines(board L: FretboardLayout, fit: Double = 0, bassSide: Double) -> [PlanLine] {
        let b = bridge ?? BridgeMarker(), x = b.x(L)
        var out = [PlanLine(layer: "SADDLE", points: [SIMD2(x, -b.span / 2), SIMD2(x, b.span / 2)], closed: false)]
        for p in pickups ?? [] {
            out.append(PlanLine(layer: "PICKUP_\(p.slot.rawValue.uppercased())", points: p.ring(board: L, bassSide: bassSide), closed: true))
        }
        let ring = BodyGeometry.counterClockwise(outline())
        let plan = controlPlan(outline: ring, blocked: (pickups ?? []).map { $0.ring(board: L, bassSide: bassSide) })
        for r in plan.drills.flatMap(\.rings) { out.append(PlanLine(layer: "CONTROL_HOLES", points: r, closed: true)) }
        if let p = plan.plate {
            out.append(PlanLine(layer: "CONTROL_PLATE", points: p.plate.outline, closed: true))
            out.append(PlanLine(layer: "CONTROL_PLATE_CAVITY", points: p.plate.cavity, closed: true))
            for r in p.plate.screwRings { out.append(PlanLine(layer: "CONTROL_PLATE_SCREWS", points: r, closed: true)) }
        }
        for c in plan.cavities {
            out.append(PlanLine(layer: "CONTROL_CAVITY", points: c.inner, closed: true))
            if (cavity?.recess ?? 0) >= 0.1 { out.append(PlanLine(layer: "CAVITY_COVER", points: c.cover, closed: true)) }
        }
        let fields = carveFields(board: L, fit: fit, outline: ring, bassSide: bassSide)
        if let f = fields.top { out.append(PlanLine(layer: "FOREARM_CARVE", points: [f.line.0, f.line.1], closed: false)) }
        if let f = fields.back { out.append(PlanLine(layer: "BELLY_CARVE", points: f.boundary(), closed: false)) }
        if let f = fields.access { out.append(PlanLine(layer: "ACCESS_CARVE", points: f.boundary(), closed: false)) }
        return out
    }

    /// The carves on this outline. `fit` is the neck pocket's, which the access carve keeps clear of.
    public func carveFields(board L: FretboardLayout, fit: Double = 0, outline ring: [SIMD2<Double>], bassSide: Double)
        -> (top: BevelField?, back: CarveField?, access: AccessField?) {
        (forearm.flatMap { $0.depth > 0 ? BevelField($0, outline: ring, bassSide: bassSide) : nil },
         (belly?.depth ?? 0) > 0 ? CarveField(belly!, outline: ring, bassSide: bassSide) : nil,
         access.flatMap { c in
             c.depth > 0 ? Cutaway(outline: ring, board: L, fit: fit, bassSide: bassSide).map { AccessField(c, edge: $0, outline: ring) } : nil
         })
    }
}
