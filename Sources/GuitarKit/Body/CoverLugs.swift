import Foundation
import simd

// Half circles of wood left standing in a control cavity against its wall, as on a Les Paul: level with the ledge, so the
// cover has more to sit on there, for a magnet or a screw. The cover keeps its shape.

public struct CoverLug: Codable, Equatable, Sendable, Identifiable {
    public var id = UUID()
    /// The control it goes along with, for an automatic cavity. nil on one shaped by hand, which stays put.
    public var control: UUID?
    /// Its middle: from that control, or in body coordinates. It is held to the nearest place on a cavity's wall.
    public var at: SIMD2<Double>
    public var radius: Double

    public static let standardRadius = 10.0
    public static let radii = 3.0...30.0

    public init(at: SIMD2<Double>, radius: Double = standardRadius, control: UUID? = nil) { self.at = at; self.radius = radius; self.control = control }
}

extension BodyControl {
    /// Room kept clear between a component and a half circle, for wiring and a little error in drilling.
    public static let componentGap = 1.5

    /// The space the part takes up inside the cavity: a full-size (24 mm) potentiometer's can, a toggle switch's body, or a
    /// blade switch's frame, which reaches past its screws.
    public var component: [SIMD2<Double>] {
        switch kind {
        case .volume, .tone: return ControlCavity.circle(at, max(12.5, hole / 2 + 1), sides: 72)
        case .toggle: return ControlCavity.circle(at, max(12, hole / 2 + 1), sides: 72)
        case .blade:
            let u = along, n = SIMD2(-u.y, u.x), long = max(slotLength / 2 + 2, screwSpan / 2 + 5), wide = max(10, width / 2 + 1)
            return [at + u * long - n * wide, at + u * long + n * wide, at - u * long + n * wide, at - u * long - n * wide]
        }
    }

    /// What to call it in a message.
    var componentName: String { kind.isSwitch ? kind.title.lowercased() : "\(kind.title.lowercased()) pot" }
}

extension ControlPlan {
    public struct Lug: Sendable {
        public var lug: CoverLug
        /// Its middle, on the cavity's wall, and the middle of the half that stands in the cavity.
        public var at: SIMD2<Double>
        public var grip: SIMD2<Double>
        public var circle: [SIMD2<Double>]
        /// Which of `cavities` it is on.
        public var cavity: Int
        public var problem: String?
    }

    /// The nearest place to `p` on the wall of a cavity (without its half circles), and whose it is.
    public func wall(near p: SIMD2<Double>) -> (cavity: Int, at: SIMD2<Double>, distance: Double)? {
        cavities.indices.compactMap { i -> (cavity: Int, at: SIMD2<Double>, distance: Double)? in
            guard let q = CoverLug.nearest(cavities[i].wall, p)?.at else { return nil }
            return (i, q, simd_distance(p, q))
        }.min { $0.distance < $1.distance }
    }

    /// The largest half circle there is room for at a place on the wall of cavity `k`, and the component that limits it.
    public func room(at p: SIMD2<Double>, in k: Int) -> (radius: Double, control: BodyControl)? {
        cavities[k].drills.map { i -> (radius: Double, control: BodyControl) in
            let c = drills[i].control, ring = c.component
            return (Geometry2D.contains(ring, p) ? 0 : max(0, Geometry2D.ringDistance(ring, p) - BodyControl.componentGap), c)
        }.min { $0.radius < $1.radius }
    }

    /// The place on a wall nearest to `p`, no more than `limit` from it, where a half circle keeps clear of every component.
    public func clearPlace(near p: SIMD2<Double>, radius: Double, limit: Double = .infinity) -> (cavity: Int, at: SIMD2<Double>)? {
        var best: (d: Double, cavity: Int, at: SIMD2<Double>)?
        for k in cavities.indices where cavities[k].problem == nil {
            var places = Geometry2D.densify(ring: cavities[k].wall, maxLen: 0.25)
            if let q = CoverLug.nearest(cavities[k].wall, p)?.at { places.append(q) }
            for q in places {
                let d = simd_distance(p, q)
                guard d <= limit, d < best?.d ?? .infinity, (room(at: q, in: k)?.radius ?? .infinity) >= radius else { continue }
                best = (d, k, q)
            }
        }
        return best.map { ($0.cavity, $0.at) }
    }

    /// A half circle at `p`, on the wall of cavity `k`: held by the nearest of its controls, unless it was shaped by hand.
    func lug(_ base: CoverLug, at p: SIMD2<Double>, on k: Int) -> CoverLug {
        var l = base
        l.control = nil; l.at = p
        if cavities[k].shape == nil, let c = cavities[k].drills.map({ drills[$0].control }).min(by: { simd_distance($0.at, p) < simd_distance($1.at, p) }) {
            l.control = c.id; l.at = p - c.at
        }
        return l
    }
}

extension BodyShape {
    func place(of l: CoverLug) -> SIMD2<Double> { l.at + (controls?.first { $0.id == l.control }?.at ?? .zero) }

    /// Adds a half circle where `p` is nearest to a cavity's wall and clear of the components, the size of the last one. Returns it.
    @discardableResult public mutating func addLug(near p: SIMD2<Double>, _ plan: ControlPlan) -> UUID? {
        guard let e = plan.wall(near: p) else { return nil }
        let radius = coverLugs?.last?.radius ?? CoverLug.standardRadius
        // Moved along to where it clears the components, if that is close by. If not it stays, marked as not cut.
        let to = plan.clearPlace(near: e.at, radius: radius, limit: 30) ?? (e.cavity, e.at)
        let l = plan.lug(CoverLug(at: to.at, radius: radius), at: to.at, on: to.cavity)
        coverLugs = (coverLugs ?? []) + [l]
        return l.id
    }

    public mutating func moveLug(_ id: UUID, near p: SIMD2<Double>, _ plan: ControlPlan) {
        guard let i = coverLugs?.firstIndex(where: { $0.id == id }), let e = plan.wall(near: p) else { return }
        let to = plan.clearPlace(near: p, radius: coverLugs![i].radius) ?? (e.cavity, e.at)
        coverLugs![i] = plan.lug(coverLugs![i], at: to.at, on: to.cavity)
    }

    public mutating func removeLug(_ id: UUID) {
        let left = (coverLugs ?? []).filter { $0.id != id }
        coverLugs = left.isEmpty ? nil : left
    }

    /// Puts a cavity's handles over its hand-made shape `n`, or as a new one. Returns which it is.
    @discardableResult public mutating func shapeCavity(_ handles: [SIMD2<Double>], as n: Int?) -> Int {
        var all = cavityShapes ?? []
        if let n, all.indices.contains(n) { all[n] = handles; cavityShapes = all; return n }
        all.append(handles)
        cavityShapes = all
        // It stays put from now on, and so do its half circles.
        let wall = ControlCavity.wall(handles), reach = (cavity ?? ControlCavity()).ledge + 3
        coverLugs = coverLugs?.map { l in
            let p = place(of: l)
            guard l.control != nil, Geometry2D.ringDistance(wall, p) < reach else { return l }
            var k = l; k.control = nil; k.at = p
            return k
        }
        return all.count - 1
    }

    /// Drops the shapes made by hand; their half circles go along with the controls again.
    public mutating func automaticCavities() {
        cavityShapes = nil
        guard let all = controls, !all.isEmpty else { return }
        coverLugs = coverLugs?.map { l in
            guard l.control == nil, let c = all.min(by: { simd_distance($0.at, l.at) < simd_distance($1.at, l.at) }) else { return l }
            var k = l; k.control = c.id; k.at = l.at - c.at
            return k
        }
    }
}

extension CoverLug {
    typealias P = SIMD2<Double>

    /// The nearest place on a counter-clockwise ring, and the way in from it.
    static func nearest(_ ring: [P], _ p: P) -> (at: P, inward: P)? {
        var best: (d: Double, q: P, e: P)?
        for i in ring.indices {
            let a = ring[i], e = ring[(i + 1) % ring.count] - a, l = simd_length_squared(e)
            guard l > 0 else { continue }
            let q = a + e * min(1, max(0, simd_dot(p - a, e) / l)), d = simd_distance(p, q)
            if d < best?.d ?? .infinity { best = (d, q, e) }
        }
        return best.map { ($0.q, simd_normalize(P(-$0.e.y, $0.e.x))) }
    }

    /// `ring` without what is inside `hole` (both counter-clockwise). nil when that isn't one piece, or they don't cross cleanly.
    static func cutting(_ hole: [P], from ring: [P]) -> [P]? {
        struct Cut { var i: Int, t: Double, j: Int, u: Double, p: P }
        let a = ring, b = Array(hole.reversed())
        var cuts: [Cut] = []
        for i in a.indices {
            let p = a[i], r = a[(i + 1) % a.count] - p
            for j in b.indices {
                let q = b[j], s = b[(j + 1) % b.count] - q, den = r.x * s.y - r.y * s.x
                guard abs(den) > 1e-12 else { continue }
                let w = q - p, t = (w.x * s.y - w.y * s.x) / den, u = (w.x * r.y - w.y * r.x) / den
                if t >= 0, t < 1, u >= 0, u < 1 { cuts.append(Cut(i: i, t: t, j: j, u: u, p: p + r * t)) }
            }
        }
        guard cuts.count >= 2, cuts.count % 2 == 0 else { return nil }
        // Each ring as its corners with the crossings in place: (point, crossing).
        func woven(_ ring: [P], _ on: (Cut) -> (Int, Double)) -> [(P, Int?)] {
            var out: [(P, Int?)] = []
            for i in ring.indices {
                out.append((ring[i], nil))
                for c in cuts.indices.filter({ on(cuts[$0]).0 == i }).sorted(by: { on(cuts[$0]).1 < on(cuts[$1]).1 }) { out.append((cuts[c].p, c)) }
            }
            return out
        }
        let rings = [woven(a) { ($0.i, $0.t) }, woven(b) { ($0.j, $0.u) }]
        let place = rings.map { r in Dictionary(uniqueKeysWithValues: r.enumerated().compactMap { n, e in e.1.map { ($0, n) } }) }
        // From a corner that stays, changing to the other ring at every crossing.
        guard let first = rings[0].firstIndex(where: { $0.1 == nil && !Geometry2D.contains(hole, $0.0) }) else { return nil }
        var on = 0, k = first, crossed = 0
        var out: [P] = []
        repeat {
            let e = rings[on][k]
            if out.last.map({ simd_distance($0, e.0) > 1e-3 }) ?? true { out.append(e.0) }
            if let c = e.1 { on = 1 - on; k = place[on][c]!; crossed += 1 }
            k = (k + 1) % rings[on].count
            if out.count > rings[0].count + rings[1].count { return nil }
        } while (on, k) != (0, first)
        while out.count > 3, simd_distance(out[0], out[out.count - 1]) <= 1e-3 { out.removeLast() }
        // Every crossing used: nothing was left over as a second piece.
        guard crossed == cuts.count, Geometry2D.signedArea(out) > 20, !ControlCavity.crossesItself(out) else { return nil }
        return out
    }

    /// `wall` with a half circle standing in it. Nudged when a corner falls exactly on an edge.
    static func standing(_ c: P, _ r: Double, in wall: [P]) -> [P]? {
        for n in 0..<5 {
            let turn = 0.0137 + 0.0091 * Double(n), k = Double(n) * 1e-4
            let ring = (0..<64).map { i -> P in
                let t = 2 * Double.pi * Double(i) / 64 + turn
                return c + P(k * 0.7, k * 0.4) + P(cos(t), sin(t)) * r
            }
            if let u = cutting(ring, from: wall) { return u }
        }
        return nil
    }
}
