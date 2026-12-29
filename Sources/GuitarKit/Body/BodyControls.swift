import Foundation
import simd

// The volume and tone knobs and the switches: a hole each (a blade switch has a slot and two screw holes) from the top
// right through, and the cavity routed into the back behind them, with a ledge for its cover. Everything is in body coordinates (see BodyShape.swift).

/// One knob or switch on the top.
public struct BodyControl: Codable, Equatable, Sendable, Identifiable {
    public enum Kind: String, Codable, CaseIterable, Sendable {
        case volume, tone, toggle, blade
        public var isSwitch: Bool { self == .toggle || self == .blade }
        public var title: String { isSwitch ? "\(rawValue.capitalized) switch" : rawValue.capitalized }
        /// The usual hole, or a blade's slot width.
        public var typicalHole: Double { self == .blade ? 3 : 6 }
    }
    public var id = UUID()
    public var kind: Kind
    /// Its centre. It belongs to the body, so it goes along when the body is slid along the neck.
    public var at: SIMD2<Double>
    /// The drill's diameter, in mm, or the width of a blade switch's slot.
    public var hole: Double
    /// A blade switch's slot length, the distance between its two screws (0 for none), their holes' diameter, and the
    /// slot's angle: anticlockwise from the strings, in degrees, seen from the top. nil is the typical size, in line with the strings.
    public var length: Double?
    public var screws: Double?
    public var screwHole: Double?
    public var angle: Double?

    public init(_ kind: Kind, at: SIMD2<Double>, hole: Double? = nil) { self.kind = kind; self.at = at; self.hole = hole ?? kind.typicalHole }

    public static let holes = 1.0...20.0
    public static let lengths = 10.0...80.0
    public static let screwSpans = 0.0...100.0
    public static let screwHoles = 1.0...8.0

    /// Typical of a full-size 3 or 5-way: 41.3 mm (1 5/8 in) between the screws.
    public var slotLength: Double { max(width, min(Self.lengths.upperBound, max(Self.lengths.lowerBound, length ?? 29))) }
    public var screwSpan: Double { min(Self.screwSpans.upperBound, max(Self.screwSpans.lowerBound, screws ?? 41.3)) }
    public var screwDiameter: Double { min(Self.screwHoles.upperBound, max(Self.screwHoles.lowerBound, screwHole ?? 3.5)) }
    var width: Double { min(Self.holes.upperBound, max(Self.holes.lowerBound, hole)) }

    /// The way a blade's slot runs.
    public var along: SIMD2<Double> { let t = (angle ?? 0) * .pi / 180; return SIMD2(cos(t), sin(t)) }

    /// Changes one type of switch for the other, where it is.
    public mutating func become(_ new: Kind) {
        guard new != kind else { return }
        kind = new; hole = new.typicalHole
    }

    /// The hole or slot, counter-clockwise.
    public var ring: [SIMD2<Double>] {
        guard kind == .blade else { return ControlCavity.circle(at, width / 2, sides: 32) }
        let u = along, n = SIMD2(-u.y, u.x), r = width / 2, half = slotLength / 2 - r
        return [1.0, -1].flatMap { end in
            (0...12).map { i in
                let t = Double.pi * (Double(i) / 12 - 0.5)
                return at + (u * (half + r * cos(t)) + n * (r * sin(t))) * end
            }
        }
    }

    /// A blade switch's two screw holes.
    public var screwPlaces: [SIMD2<Double>] {
        kind == .blade && screwSpan > 0 ? [at + along * (screwSpan / 2), at - along * (screwSpan / 2)] : []
    }

    /// Everything cut through the top for it.
    public var rings: [[SIMD2<Double>]] { [ring] + screwPlaces.map { ControlCavity.circle($0, screwDiameter / 2, sides: 24) } }

    /// What the cavity's reach is measured from: a blade switch is long, and has to fit in it.
    public var spine: [SIMD2<Double>] {
        guard kind == .blade else { return [at] }
        let end = max(slotLength / 2, screwSpan / 2 - 5)
        return [at - along * end, at, at + along * end]
    }
}

/// The cavity in the back behind the controls. Its shape follows them: controls near each other share one, and one
/// further off (a switch up on the bass side, say) gets its own.
public struct ControlCavity: Codable, Equatable, Sendable {
    /// From each control's centre to the cavity's wall, in mm.
    public var reach = 19.0
    /// Wood left between the top and the cavity, for the controls to be bolted through.
    public var roof = 6.0
    /// The ledge the cover sits on: how wide, and how far below the back.
    public var ledge = 6.0
    public var recess = 2.5
    /// Controls no further apart than this share a cavity.
    public var join = 85.0
    public init() {}

    static func circle(_ c: SIMD2<Double>, _ r: Double, sides: Int) -> [SIMD2<Double>] {
        (0..<sides).map { i in
            let t = 2 * Double.pi * Double(i) / Double(sides)
            return c + SIMD2(cos(t), sin(t)) * r
        }
    }

    /// The outline a band pulled round circles of radius `r` about `centres` would take, counter-clockwise.
    static func band(_ centres: [SIMD2<Double>], _ r: Double) -> [SIMD2<Double>] {
        let pts = centres.flatMap { circle($0, r, sides: 48) }.sorted { ($0.x, $0.y) < ($1.x, $1.y) }
        guard pts.count > 2 else { return [] }
        func half(_ p: [SIMD2<Double>]) -> [SIMD2<Double>] {
            var h: [SIMD2<Double>] = []
            for q in p {
                while h.count > 1, Geometry2D.cross(h[h.count - 2], h[h.count - 1], q) <= 1e-9 { h.removeLast() }
                h.append(q)
            }
            return Array(h.dropLast())
        }
        return half(pts) + half(pts.reversed())
    }
}

extension ControlCavity {
    /// The wall of a cavity shaped by hand.
    public static func wall(_ handles: [SIMD2<Double>]) -> [SIMD2<Double>] {
        BodyGeometry.counterClockwise(BodyGeometry.smoothClosed(handles, perSpan: 10))
    }

    /// Handles whose smooth curve keeps to an automatic cavity's wall: as few as hold it to about half a millimetre.
    public static func handles(for wall: [SIMD2<Double>]) -> [SIMD2<Double>] {
        var best: (off: Double, pts: [SIMD2<Double>]) = (.infinity, wall)
        for count in stride(from: 8, through: 20, by: 2) {
            let pts = BodyGeometry.controlPoints(from: wall, count: count), curve = Self.wall(pts)
            let off = max(curve.map { Geometry2D.ringDistance(wall, $0) }.max() ?? 0,
                          Geometry2D.densify(ring: wall, maxLen: 3).map { Geometry2D.ringDistance(curve, $0) }.max() ?? 0)
            if off < best.off { best = (off, pts) }
            if off < 0.6 { break }
        }
        return best.pts
    }

    static func crossesItself(_ r: [SIMD2<Double>]) -> Bool {
        let n = r.count
        guard n > 3 else { return false }
        for i in 0..<(n - 2) {
            let a = r[i], b = r[i + 1]
            for j in (i + 2)..<n where !(i == 0 && j == n - 1) {
                let c = r[j], d = r[(j + 1) % n]
                if max(a.x, b.x) < min(c.x, d.x) || max(c.x, d.x) < min(a.x, b.x) || max(a.y, b.y) < min(c.y, d.y) || max(c.y, d.y) < min(a.y, b.y) { continue }
                if Geometry2D.cross(a, b, c) * Geometry2D.cross(a, b, d) <= 0, Geometry2D.cross(c, d, a) * Geometry2D.cross(c, d, b) <= 0 { return true }
            }
        }
        return false
    }

    /// `ring` (counter-clockwise) grown by `r` all round, rounded where it turns a corner.
    static func grown(_ ring: [SIMD2<Double>], by r: Double) -> [SIMD2<Double>] {
        let p = BodyGeometry.counterClockwise(Geometry2D.densify(ring: ring, maxLen: 1.5)), n = p.count
        var out: [SIMD2<Double>] = []
        for i in 0..<n {
            let u = simd_normalize(p[i] - p[(i + n - 1) % n]), v = simd_normalize(p[(i + 1) % n] - p[i])
            let a0 = atan2(-u.x, u.y), turn = atan2(u.x * v.y - u.y * v.x, simd_dot(u, v))
            let steps = turn > 0.15 ? Int((turn / 0.15).rounded(.up)) : 1
            for k in 0...steps {
                let a = turn > 0.15 ? a0 + turn * Double(k) / Double(steps) : a0 + turn / 2
                let q = p[i] + SIMD2(cos(a), sin(a)) * r
                // Where the wall bends inward the grown edge folds back over itself: leave the fold out.
                if Geometry2D.ringDistance(p, q) > r - 0.02, out.last.map({ simd_distance($0, q) > 0.05 }) ?? true { out.append(q) }
                if turn <= 0.15 { break }
            }
        }
        return BodyGeometry.counterClockwise(out)
    }
}

/// The controls and cavities on a particular body, and what is wrong with any that can't be cut.
public struct ControlPlan: Sendable {
    public struct Drill: Sendable {
        public var control: BodyControl
        /// The hole or slot, and a blade switch's screw holes after it.
        public var rings: [[SIMD2<Double>]]
        public var problem: String?
    }
    public struct Cavity: Sendable {
        public var inner: [SIMD2<Double>]
        public var cover: [SIMD2<Double>]
        /// Which of the drills open into it.
        public var drills: [Int]
        /// Which of the body's `cavityShapes` it is, or nil for an automatic one.
        public var shape: Int?
        public var problem: String?
        /// `inner` without its half circles.
        public var wall: [SIMD2<Double>] = []
    }
    public var drills: [Drill] = []
    public var cavities: [Cavity] = []
    public var lugs: [Lug] = []
    public var plate: Plate?
    /// Worth knowing, though it is cut.
    public var notes: [String] = []
    public init() {}
    public var warnings: [String] { drills.compactMap(\.problem) + cavities.compactMap(\.problem) + lugs.compactMap(\.problem) + [plate?.problem].compactMap { $0 } + notes }
}

extension BodyShape {
    /// Moves the outline and everything fixed to it. The saddle line and pickups belong to the neck and stay.
    public mutating func slide(by d: SIMD2<Double>) {
        points = points.map { $0 + d }
        controls = controls?.map { var c = $0; c.at += d; return c }
        cavityShapes = cavityShapes?.map { $0.map { $0 + d } }
        coverLugs = coverLugs?.map { var l = $0; if l.control == nil { l.at += d }; return l }
        plate?.at += d
    }

    /// Takes a control off, and a cavity (with its half circles) that was only there for it.
    public mutating func removeControl(_ id: UUID) {
        guard let gone = controls?.first(where: { $0.id == id }) else { return }
        let left = controls!.filter { $0.id != id }
        controls = left.isEmpty ? nil : left
        let shapes = (cavityShapes ?? []).filter { s in
            let wall = ControlCavity.wall(s)
            return !left.isEmpty && (!Geometry2D.contains(wall, gone.at) || left.contains { Geometry2D.contains(wall, $0.at) })
        }
        let v = cavity ?? ControlCavity()
        let dropped = (cavityShapes ?? []).filter { !shapes.contains($0) }.map(ControlCavity.wall)
        let next = left.min { simd_distance($0.at, gone.at) < simd_distance($1.at, gone.at) }
        let lugs = (coverLugs ?? []).compactMap { l -> CoverLug? in
            guard let next else { return nil }
            if l.control == nil { return dropped.contains { Geometry2D.ringDistance($0, l.at) < v.ledge + 3 } ? nil : l }
            guard l.control == id else { return l }
            // Those it held go to the next control in the same cavity.
            guard simd_distance(next.at, gone.at) <= v.join else { return nil }
            var k = l
            k.control = next.id; k.at = l.at + gone.at - next.at
            return k
        }
        coverLugs = lugs.isEmpty ? nil : lugs
        cavityShapes = shapes.isEmpty ? nil : shapes
    }

    /// `blocked` are the neck pocket and pickup routs, which nothing here may run into.
    public func controlPlan(outline ring: [SIMD2<Double>], blocked: [[SIMD2<Double>]],
                            top: ((SIMD2<Double>) -> Double)? = nil, back: ((SIMD2<Double>) -> Double)? = nil) -> ControlPlan {
        typealias P = SIMD2<Double>
        var plan = ControlPlan()
        let all = controls ?? []
        guard ring.count > 2 else { return plan }
        var blocked = blocked
        if let plate {
            let p = platePlan(plate, outline: ring, blocked: blocked, top: top, back: back)
            plan.plate = p.plate
            plan.notes += p.notes
            if p.plate.problem == nil { blocked.append(plate.outline) }
        }
        guard !all.isEmpty else { return plan }
        func inside(_ r: [P], by gap: Double) -> Bool {
            Geometry2D.densify(ring: r, maxLen: 2).allSatisfy { Geometry2D.contains(ring, $0) && Geometry2D.ringDistance(ring, $0) >= gap }
        }
        func meets(_ a: [P], _ b: [P], gap: Double) -> Bool {
            let ba = Geometry2D.bounds([a]), bb = Geometry2D.bounds([b])
            if ba.min.x - gap > bb.max.x || bb.min.x - gap > ba.max.x || ba.min.y - gap > bb.max.y || bb.min.y - gap > ba.max.y { return false }
            let da = Geometry2D.densify(ring: a, maxLen: 2), db = Geometry2D.densify(ring: b, maxLen: 2)
            return da.contains { Geometry2D.contains(b, $0) || Geometry2D.ringDistance(b, $0) < gap } || db.contains { Geometry2D.contains(a, $0) }
        }
        for (i, c) in all.enumerated() {
            let same = all.filter { $0.kind == c.kind }.count > 1
            let name = same ? "\(c.kind.title) \(all.prefix(i + 1).filter { $0.kind == c.kind }.count)" : c.kind.title
            var d = ControlPlan.Drill(control: c, rings: c.rings)
            let cut = c.kind == .blade ? "so its slot is not cut" : "so its hole is not drilled"
            if !d.rings.allSatisfy({ inside($0, by: 2) }) {
                d.problem = "\(name): off the body or too near its edge, \(cut)."
            } else if blocked.contains(where: { b in d.rings.contains { meets($0, b, gap: 1.5) } }) {
                d.problem = "\(name): runs into the neck pocket, a pickup rout or the control plate, \(cut)."
            } else if d.rings.dropFirst().contains(where: { meets($0, d.rings[0], gap: 1) }) {
                d.problem = "\(name): its screw holes run into its slot, \(cut). Set the screws further apart, or shorten the slot."
            } else if plan.drills.contains(where: { o in o.problem == nil && d.rings.contains { a in o.rings.contains { meets(a, $0, gap: 1) } } }) {
                d.problem = "\(name): on top of another control, \(cut)."
            }
            plan.drills.append(d)
        }
        guard let v = cavity else { return plan }
        let good = plan.drills.indices.filter { plan.drills[$0].problem == nil }
        let reach = max(v.reach, (good.map { plan.drills[$0].control.hole / 2 }.max() ?? 0) + 2)
        let recess = v.recess < 0.1 ? 0 : v.recess, ledge = recess > 0 ? max(1, v.ledge) : 0
        guard thickness - max(2, v.roof) - recess > 3 else {
            plan.notes.append("Control cavity: there is not enough thickness for it, so it is not cut.")
            return plan
        }
        /// Checks a cavity against the body, the routs and the ones already placed, then adds it.
        func place(_ cavity: ControlPlan.Cavity, _ middles: [P]) {
            var c = cavity
            c.wall = c.inner
            let inner = c.inner
            let fix = c.shape == nil ? "Move the controls in, or make it smaller." : "Drag its handles in."
            if c.problem != nil {
            } else if !inside(c.cover, by: 2) {
                c.problem = "Control cavity: it comes too near the edge of the body, so it is not cut. \(fix)"
            } else if blocked.contains(where: { meets(inner, $0, gap: 2) }) {
                c.problem = "Control cavity: it runs into the neck pocket, a pickup rout or the control plate, so it is not cut. " + (c.shape == nil ? "Move the controls away, or make it smaller." : fix)
            } else if plan.cavities.contains(where: { $0.problem == nil && meets(c.cover, $0.cover, gap: 1) }) {
                c.problem = "Control cavity: it runs into another cavity, so it is not cut. Move its controls, or drag the other's handles round them."
            } else {
                let near = Geometry2D.densify(ring: c.cover, maxLen: 2) + middles, over = Geometry2D.densify(ring: inner, maxLen: 2) + middles
                if let top, over.contains(where: { top($0) > max(0, v.roof - 3) }) {
                    plan.notes.append("Control cavity: a carve in the top leaves less than 3 mm of wood over it.")
                }
                if let back, near.contains(where: { back($0) > 0.3 }) {
                    plan.notes.append("Control cavity: the belly carve reaches its cover, which will not sit flush.")
                }
            }
            plan.cavities.append(c)
        }
        // The ones shaped by hand first, with the controls that are inside them.
        var free = good
        for (n, handles) in (cavityShapes ?? []).enumerated() where handles.count > 2 {
            let inner = ControlCavity.wall(handles)
            guard !ControlCavity.crossesItself(inner), Geometry2D.signedArea(inner) > 20 else {
                place(.init(inner: inner, cover: inner, drills: [], shape: n, problem: "Control cavity: its outline crosses itself, so it is not cut. Drag its handles apart."), [])
                continue
            }
            let cover = ledge > 0 ? ControlCavity.grown(inner, by: ledge) : inner
            var c = ControlPlan.Cavity(inner: inner, cover: cover, drills: [], shape: n)
            if ControlCavity.crossesItself(cover) { c.problem = "Control cavity: there is no room for its ledge where it bends in, so it is not cut. Open that bend out, or make the ledge narrower." }
            for i in free {
                let rings = plan.drills[i].rings
                if rings.allSatisfy({ r in r.allSatisfy { Geometry2D.contains(inner, $0) && Geometry2D.ringDistance(inner, $0) >= 0.5 } }) {
                    c.drills.append(i)
                } else if rings.contains(where: { meets($0, cover, gap: 1) }) {
                    c.drills.append(i)
                    c.problem = c.problem ?? "Control cavity: the \(plan.drills[i].control.kind.title.lowercased()) is only partly inside it, so it is not cut. Drag its handles out round it."
                }
            }
            free.removeAll { c.drills.contains($0) }
            place(c, c.drills.map { plan.drills[$0].control.at })
        }
        // Controls near each other share one, and so do any whose covers would meet.
        var groups = free.map { [$0] }
        func at(_ g: [Int]) -> [P] { g.flatMap { plan.drills[$0].control.spine } }
        func together(_ a: [Int], _ b: [Int]) -> Bool {
            at(a).contains { p in at(b).contains { simd_distance(p, $0) <= v.join } }
                || meets(ControlCavity.band(at(a), reach + ledge), ControlCavity.band(at(b), reach + ledge), gap: 3)
        }
        var merged = true
        while merged {
            merged = false
            search: for i in groups.indices {
                for j in groups.indices where j > i && together(groups[i], groups[j]) {
                    groups[i] += groups[j]; groups.remove(at: j)
                    merged = true
                    break search
                }
            }
        }
        for g in groups {
            let inner = ControlCavity.band(at(g), reach)
            place(.init(inner: inner, cover: ledge > 0 ? ControlCavity.band(at(g), reach + ledge) : inner, drills: g.sorted()), at(g))
        }
        // The half circles, each on the nearest cavity's wall.
        for l in coverLugs ?? [] {
            guard let e = plan.wall(near: self.place(of: l)) else { continue }
            let r = min(CoverLug.radii.upperBound, max(CoverLug.radii.lowerBound, l.radius)), k = e.cavity
            let circle = ControlCavity.circle(e.at, r, sides: 48), inward = CoverLug.nearest(plan.cavities[k].wall, e.at)!.inward
            var lug = ControlPlan.Lug(lug: l, at: e.at, grip: e.at + inward * r / 2, circle: circle, cavity: k)
            if plan.cavities[k].problem != nil {
            } else if let most = plan.room(at: e.at, in: k), most.radius < r - 0.05 {
                lug.problem = "Half circle: too close to the \(most.control.componentName), so it is left out. "
                    + (most.radius >= CoverLug.radii.lowerBound ? String(format: "There is room for a radius of %.1f mm there. ", (most.radius * 10).rounded(.down) / 10) : "")
                    + "Drag it along the wall, or give the cavity more Reach."
            } else if let left = CoverLug.standing(e.at, r, in: plan.cavities[k].inner) {
                plan.cavities[k].inner = left
                if recess == 0 { plan.cavities[k].cover = left }
            } else {
                lug.problem = "Half circle: it would cut the cavity in two or fill it, so it is left out. Drag it along, or make it smaller."
            }
            plan.lugs.append(lug)
        }
        return plan
    }

    /// A free place for another control: on the treble side behind the bridge, clear of everything else.
    public func placeForControl(_ kind: BodyControl.Kind, board L: FretboardLayout, blocked: [[SIMD2<Double>]], bassSide: Double) -> SIMD2<Double> {
        typealias P = SIMD2<Double>
        let ring = BodyGeometry.counterClockwise(outline(perSpan: 8)), b = Geometry2D.bounds([ring]), treble = -bassSide
        let x0 = (bridge ?? BridgeMarker()).x(L), v = cavity ?? ControlCavity(), others = controls ?? []
        let knobs = others.filter { !$0.kind.isSwitch }.count, blocked = blocked + (plate.map { [$0.outline] } ?? [])
        let wish = kind.isSwitch ? P(x0 + 45, treble * 85) : P(x0 + 12 - 38 * Double(knobs), treble * (72 + 8 * Double(knobs)))
        // Well inside a cavity shaped by hand, or far enough off for one of its own.
        let walls = (cavityShapes ?? []).map(ControlCavity.wall)
        func suits(_ p: P) -> Bool {
            walls.allSatisfy { w in let d = Geometry2D.ringDistance(w, p); return Geometry2D.contains(w, p) ? d >= 10 : d >= v.reach + 2 * v.ledge + 4 }
        }
        // As much room as the cavity and its cover need; failing that, only the hole.
        for (edge, clear) in [(v.reach + v.ledge + 5, v.reach + 4), (v.reach, 12.0), (8, 8)] {
            var best: (d: Double, p: P)?
            for x in stride(from: b.min.x, through: b.max.x, by: 4) {
                for y in stride(from: 24.0, through: max(24, abs(treble > 0 ? b.max.y : b.min.y)), by: 4) {
                    let p = P(x, y * treble), d = simd_distance(p, wish), spine = BodyControl(kind, at: p).spine
                    guard d < best?.d ?? .infinity, others.allSatisfy({ o in o.spine.allSatisfy { q in spine.allSatisfy { simd_distance(q, $0) >= 34 } } }),
                          spine.allSatisfy({ Geometry2D.contains(ring, $0) && Geometry2D.ringDistance(ring, $0) >= edge }),
                          blocked.allSatisfy({ b in spine.allSatisfy { !Geometry2D.contains(b, $0) && Geometry2D.ringDistance(b, $0) >= clear } }), spine.allSatisfy(suits) else { continue }
                    best = (d, p)
                }
            }
            if let best { return best.p }
        }
        return wish
    }
}
