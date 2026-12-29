import Foundation
import simd

// The hardware shown on the finished guitar: what has been chosen, and simple solid shapes for it. The shapes are
// typical sizes for looking at, not any maker's drawings, and nothing here is cut or exported.

public enum MetalFinish: String, Codable, CaseIterable, Sendable {
    case black, nickel, chrome, gold
    public var title: String { rawValue.capitalized }
}

public enum Bobbins: String, Codable, CaseIterable, Sendable {
    case black, zebra
    public var title: String { rawValue.capitalized }
}

public enum P90Cover: String, Codable, CaseIterable, Sendable {
    case black, cream, parchment
    public var title: String { rawValue.capitalized }
}

public enum BridgeHardware: String, Codable, CaseIterable, Sendable {
    case tuneOMatic, fixed
    public var title: String { self == .tuneOMatic ? "Tune-o-matic" : "Fixed (Hipshot style)" }
}

/// A surround round a pickup, screwed to the top over its rout.
public enum PickupRing: String, Codable, CaseIterable, Sendable {
    case black, cream, nickel, chrome, gold
    public var title: String {
        switch self {
        case .black: "Black"
        case .cream: "Cream"
        case .nickel: "Metal: nickel"
        case .chrome: "Metal: chrome"
        case .gold: "Metal: gold"
        }
    }
    var material: HardwareMaterial {
        switch self {
        case .black: .plastic(RGB(0.035, 0.035, 0.04))
        case .cream: .plastic(RGB(0.87, 0.82, 0.66))
        case .nickel: .metal(.nickel)
        case .chrome: .metal(.chrome)
        case .gold: .metal(.gold)
        }
    }
}

/// The pickup shown in one rout. Which kind it is comes from the rout.
public struct PickupStyle: Codable, Equatable, Sendable {
    public var on = false
    /// Humbuckers: a metal cover, or open with these bobbins.
    public var cover: MetalFinish? = nil
    public var bobbins = Bobbins.black
    public var p90 = P90Cover.black
    public var ring: PickupRing? = nil
    public init() {}
}

/// The knobs, all alike, and the switch's lever with them.
public enum KnobStyle: String, Codable, CaseIterable, Sendable {
    case black, amber, cream, nickel, chrome, gold, blackMetal, off
    public var title: String {
        switch self {
        case .black: "Top hat: black"
        case .amber: "Top hat: amber"
        case .cream: "Top hat: cream"
        case .nickel: "Metal dome: nickel"
        case .chrome: "Metal dome: chrome"
        case .gold: "Metal dome: gold"
        case .blackMetal: "Metal dome: black"
        case .off: "Off"
        }
    }
    var metal: MetalFinish? {
        switch self {
        case .nickel: .nickel
        case .chrome: .chrome
        case .gold: .gold
        case .blackMetal: .black
        default: nil
        }
    }
    var material: HardwareMaterial {
        if let metal { return .metal(metal) }
        return .plastic(self == .amber ? RGB(0.62, 0.30, 0.05) : self == .cream ? RGB(0.87, 0.82, 0.66) : RGB(0.035, 0.035, 0.04))
    }
}

/// Saved with the project. Everything but the nut and the knobs starts off, so older projects look as they did.
public struct Hardware: Codable, Equatable, Sendable {
    public var neckPickup = PickupStyle()
    public var middlePickup = PickupStyle()
    public var bridgePickup = PickupStyle()
    public var tuners: MetalFinish? = nil
    public var bridge: BridgeHardware? = nil
    public var bridgeFinish = MetalFinish.chrome
    public var strapPins: MetalFinish? = nil
    public var boneNut = true
    /// nil, as in projects saved before there were knobs, is the black top hat.
    public var knobs: KnobStyle? = nil
    public var knobStyle: KnobStyle { knobs ?? .black }
    public init() {}

    public subscript(slot: Pickup.Slot) -> PickupStyle {
        get { switch slot { case .neck: neckPickup; case .middle: middlePickup; case .bridge: bridgePickup } }
        set { switch slot { case .neck: neckPickup = newValue; case .middle: middlePickup = newValue; case .bridge: bridgePickup = newValue } }
    }
}

public enum HardwareMaterial: Hashable, Sendable {
    case metal(MetalFinish)
    /// The same metal as a broad flat sheet, which catches far more light than a knob or a screw.
    case sheet(MetalFinish)
    case plastic(RGB)
    case bone, winding
}

/// Triangles of one material, three corners after another.
public struct HardwarePart: Sendable {
    public var material: HardwareMaterial
    public var positions: [SIMD3<Double>] = []
    public var normals: [SIMD3<Double>] = []
}

/// Gathers solids by material.
public struct HardwareBuilder: Sendable {
    public private(set) var parts: [HardwareMaterial: HardwarePart] = [:]
    public init() {}
    public var all: [HardwarePart] { Array(parts.values) }

    /// A solid through a stack of convex rings with equal point counts, closed at both ends. Turns under 40 degrees
    /// round a ring are shaded smooth.
    mutating func loft(_ rings: [[SIMD3<Double>]], _ material: HardwareMaterial) {
        guard rings.count >= 2, let n = rings.first?.count, n >= 3, rings.allSatisfy({ $0.count == n }) else { return }
        var part = parts[material] ?? HardwarePart(material: material)
        let all = rings.flatMap { $0 }
        let middle = all.reduce(SIMD3<Double>.zero, +) / Double(all.count)
        /// The face normal of a triangle or quad, pointing away from the solid's middle.
        func normal(_ q: [SIMD3<Double>]) -> SIMD3<Double> {
            var s = SIMD3<Double>.zero
            for i in 0..<q.count { s += simd_cross(q[i], q[(i + 1) % q.count]) }
            let l = simd_length(s)
            guard l > 1e-12 else { return .zero }
            let c = q.reduce(SIMD3<Double>.zero, +) / Double(q.count)
            return simd_dot(s / l, c - middle) < 0 ? -s / l : s / l
        }
        func tri(_ p: [SIMD3<Double>], _ nr: [SIMD3<Double>]) {
            let face = simd_cross(p[1] - p[0], p[2] - p[0])
            guard simd_length(face) > 1e-10 else { return }
            let flip = simd_dot(face, nr[0] + nr[1] + nr[2]) < 0
            for i in flip ? [0, 2, 1] : [0, 1, 2] { part.positions.append(p[i]); part.normals.append(nr[i]) }
        }
        for k in 0..<(rings.count - 1) {
            let a = rings[k], b = rings[k + 1]
            let faces = (0..<n).map { i in normal([a[i], a[(i + 1) % n], b[(i + 1) % n], b[i]]) }
            for i in 0..<n {
                let j = (i + 1) % n
                func corner(_ other: Int) -> SIMD3<Double> {
                    let f = faces[i], g = faces[(other + n) % n]
                    return simd_dot(f, g) > 0.766 ? simd_normalize(f + g) : f
                }
                let left = corner(i - 1), right = corner(i + 1)
                tri([a[i], a[j], b[j]], [left, right, right])
                tri([a[i], b[j], b[i]], [left, right, left])
            }
        }
        for ring in [rings[0], rings[rings.count - 1]] {
            let f = normal(ring)
            for i in 1..<(n - 1) { tri([ring[0], ring[i], ring[i + 1]], [f, f, f]) }
        }
        parts[material] = part
    }

    /// A plan outline raised from `z0` to `z1`, its top edge eased by `ease`.
    mutating func slab(_ ring: [SIMD2<Double>], _ z0: Double, _ z1: Double, _ material: HardwareMaterial, ease: Double = 0.6) {
        let e = min(ease, (z1 - z0) / 2)
        let c = ring.reduce(SIMD2<Double>.zero, +) / Double(ring.count)
        func at(_ z: Double, _ inset: Double) -> [SIMD3<Double>] {
            ring.map { p in
                let d = p - c, l = simd_length(d)
                let q = l > 0 ? p - d / l * inset : p
                return SIMD3(q.x, q.y, z)
            }
        }
        loft([at(z0, 0), at(z1 - e, 0), at(z1 - e * 0.3, e * 0.3), at(z1, e)], material)
    }

    /// A flat frame between two outlines with equal point counts, `inner` inside `outer`.
    mutating func frame(_ outer: [SIMD2<Double>], _ inner: [SIMD2<Double>], _ z0: Double, _ z1: Double, _ material: HardwareMaterial) {
        guard outer.count == inner.count, outer.count >= 3 else { return }
        var part = parts[material] ?? HardwarePart(material: material)
        let n = outer.count
        func p(_ q: SIMD2<Double>, _ z: Double) -> SIMD3<Double> { SIMD3(q.x, q.y, z) }
        /// A quad whose face points along `out`.
        func quad(_ a: SIMD3<Double>, _ b: SIMD3<Double>, _ c: SIMD3<Double>, _ d: SIMD3<Double>, out: SIMD3<Double>) {
            for t in [[a, b, c], [a, c, d]] {
                var f = simd_cross(t[1] - t[0], t[2] - t[0])
                let l = simd_length(f)
                guard l > 1e-10 else { continue }
                f /= l
                let flip = simd_dot(f, out) < 0
                for i in flip ? [0, 2, 1] : [0, 1, 2] { part.positions.append(t[i]); part.normals.append(flip ? -f : f) }
            }
        }
        for i in 0..<n {
            let j = (i + 1) % n
            let away = (outer[i] + outer[j]) / 2 - (inner[i] + inner[j]) / 2
            let out = SIMD3(away.x, away.y, 0)
            quad(p(outer[i], z1), p(outer[j], z1), p(inner[j], z1), p(inner[i], z1), out: SIMD3(0, 0, 1))
            quad(p(outer[i], z0), p(outer[j], z0), p(outer[j], z1), p(outer[i], z1), out: out)
            quad(p(inner[i], z0), p(inner[j], z0), p(inner[j], z1), p(inner[i], z1), out: -out)
        }
        parts[material] = part
    }

    /// A round bar from `a` to `b`.
    mutating func rod(_ a: SIMD3<Double>, _ b: SIMD3<Double>, radius: Double, _ material: HardwareMaterial, sides: Int = 20) {
        let along = simd_normalize(b - a)
        let u = simd_normalize(simd_cross(along, abs(along.z) < 0.9 ? SIMD3(0, 0, 1) : SIMD3(1, 0, 0))), v = simd_cross(along, u)
        func ring(_ o: SIMD3<Double>, _ r: Double) -> [SIMD3<Double>] {
            (0..<sides).map { i in
                let t = Double(i) / Double(sides) * 2 * .pi
                return o + (u * cos(t) + v * sin(t)) * r
            }
        }
        let e = min(radius * 0.25, simd_distance(a, b) / 3)
        loft([ring(a, radius - e), ring(a + along * e, radius), ring(b - along * e, radius), ring(b, radius - e)], material)
    }

    mutating func disc(_ c: SIMD2<Double>, _ z0: Double, _ z1: Double, radius: Double, _ material: HardwareMaterial) {
        rod(SIMD3(c.x, c.y, z0), SIMD3(c.x, c.y, z1), radius: radius, material)
    }

    /// A rectangle with rounded corners, `w` along X and `l` along Y, turned by `angle` about its middle.
    static func rounded(_ c: SIMD2<Double>, _ w: Double, _ l: Double, radius: Double, angle: Double = 0) -> [SIMD2<Double>] {
        let r = max(0.05, min(radius, min(w, l) / 2 - 0.01)), steps = 6
        var out: [SIMD2<Double>] = []
        let cs = cos(angle), sn = sin(angle)
        for (sx, sy, from) in [(1.0, 1.0, 0.0), (-1, 1, 90), (-1, -1, 180), (1, -1, 270)] {
            let o = SIMD2(sx * (w / 2 - r), sy * (l / 2 - r))
            for k in 0...steps {
                let t = (from + Double(k) / Double(steps) * 90) * .pi / 180
                let p = o + SIMD2(cos(t), sin(t)) * r
                out.append(c + SIMD2(cs * p.x - sn * p.y, sn * p.x + cs * p.y))
            }
        }
        return out
    }
}

/// Where the hardware sits on a particular guitar, and the shapes of it.
public struct HardwareModel: Sendable {
    let L: FretboardLayout
    let strings: StringSpacing
    let body: BodyShape?
    let bridge: BridgeMarker
    /// Height of the board's underside (the neck's gluing face) above the body top.
    let neckZ: Double
    let bassSide: Double

    /// Fret wire height and the strings' height above the 12th fret.
    static let fretHeight = 1.1, action = 1.8, nutAboveBoard = 1.4

    public init(board: FretboardLayout, strings: StringSpacing, body: BodyShape?, neckZ: Double,
                bassSide: Double = BodyTrace.bassSideY) {
        L = board; self.strings = strings; self.body = body; self.neckZ = neckZ; self.bassSide = bassSide
        bridge = body?.bridge ?? BridgeMarker()
    }

    /// Height of the strings above the body top at `x`: a straight line from the nut over the 12th fret.
    public func stringZ(_ x: Double) -> Double {
        let nut = neckZ + L.topZ(x: L.xNut, y: 0) + Self.nutAboveBoard
        let x12 = L.fretX(min(12, L.params.fretCount))
        let at12 = neckZ + L.topZ(x: x12, y: 0) + Self.fretHeight + Self.action
        return nut + (at12 - nut) * (x - L.xNut) / (x12 - L.xNut)
    }

    /// The saddle tops: where the strings end up, kept within what the bridges adjust to.
    public var saddleZ: Double { min(22, max(9, stringZ(bridge.x(L)))) }

    // MARK: Nut

    /// A bone nut with the six string slots, on a Fender board's nut slot or the neck's ledge past a Gibson board.
    public func nut(slot: NutSlotSettings?, ledge: Double) -> [HardwarePart] {
        var b = HardwareBuilder()
        let fender = L.params.fenderNut
        let channel = MeshBuilder.nutChannel(L, slot)
        let x0 = L.xNut
        let x1 = fender ? min(channel?.x1 ?? x0 + 3.2, L.xEnd - 0.5) : x0 + max(4, ledge)
        let hw = L.taperHalfWidth(at: x0)
        let slots = strings.gauges.indices.map {
            (y: strings.y(string: $0 + 1, fromNut: 0, layout: L), half: max(0.35, strings.gauges[$0] * Units.mmPerInch / 2 + 0.1))
        }
        var ys = stride(from: -hw, through: hw, by: 1.0).map { $0 } + [hw]
        for s in slots {
            let across: [Double] = [-1, -0.6, 0, 0.6, 1]
            for k in across { ys.append(s.y + k * s.half) }
        }
        ys = Array(Set(ys.filter { abs($0) <= hw })).sorted()
        // Cross-sections along the width: flat face toward the frets, rounded back.
        func section(_ y: Double) -> [SIMD3<Double>] {
            let surface = L.topZ(x: x0, y: y)
            let bottom = fender ? (channel?.z ?? surface - 2.5) : 0
            var top = surface + Self.nutAboveBoard
            for s in slots where abs(y - s.y) < s.half {
                top -= 0.7 * (1 - pow((y - s.y) / s.half, 2)).squareRoot()
            }
            let t = x1 - x0, d = top - (surface - 0.2)
            return [SIMD3(x0, y, bottom), SIMD3(x1, y, bottom), SIMD3(x1, y, top - d * 0.6),
                    SIMD3(x0 + t * 0.75, y, top - d * 0.15), SIMD3(x0 + t * 0.4, y, top), SIMD3(x0, y, top)]
        }
        // Piece by piece, so a slot's dip doesn't make the whole solid concave.
        for i in 0..<(ys.count - 1) { b.loft([section(ys[i]), section(ys[i + 1])], .bone) }
        return b.all
    }

    // MARK: Pickups

    public func pickups(_ hardware: Hardware) -> [HardwarePart] {
        guard let body else { return [] }
        var b = HardwareBuilder()
        for slot in Pickup.Slot.allCases {
            let style = hardware[slot]
            guard style.on, let p = body[slot] else { continue }
            add(p, style, &b)
        }
        return b.all
    }

    private func add(_ p: Pickup, _ style: PickupStyle, _ b: inout HardwareBuilder) {
        let o = p.centre(board: L)
        // The same turn as the rout.
        let angle = -p.slant * .pi / 180 * bassSide
        let c = cos(angle), s = sin(angle)
        func at(_ x: Double, _ y: Double) -> SIMD2<Double> { o + SIMD2(c * x - s * y, s * x + c * y) }
        func box(_ x: Double, _ y: Double, _ w: Double, _ l: Double, _ r: Double) -> [SIMD2<Double>] {
            HardwareBuilder.rounded(at(x, y), w, l, radius: r, angle: angle)
        }
        let top = max(3, min(stringZ(o.x) - 2.8, 16))
        // Pole spacing follows the strings as they spread toward the bridge.
        let nutSpan = L.params.nutWidth - 2 * strings.nutEdgeInset
        let f = max(0, min(1.1, (L.xNut - o.x) / L.params.scaleLength))
        let span = nutSpan + (bridge.span - nutSpan) * f
        let poles = (0..<6).map { -span / 2 + span * Double($0) / 5 }
        let black = RGB(0.035, 0.035, 0.04), cream = RGB(0.87, 0.82, 0.66)

        if let ring = style.ring {
            // The opening clears the pickup; the outside covers the whole rout, with a screw at each corner.
            let inner: (w: Double, l: Double, r: Double) = switch p.kind {
            case .humbucker: (39.4, 70, 4)
            case .p90: (35, 86.5, 8.5)
            case .single: (19, 75.5, 9.4)
            }
            let w = max(p.width, inner.w) + 7, l = max(p.overall, inner.l) + 8
            let height = max(2, min(top - 1.5, 4.5))
            b.frame(box(0, 0, w, l, 7), box(0, 0, inner.w, inner.l, inner.r), 0, height, ring.material)
            for dx in [-1.0, 1] {
                for dy in [-1.0, 1] { b.disc(at(dx * (w / 2 - 4), dy * (l / 2 - 4)), height - 0.2, height + 0.5, radius: 1.8, .metal(.nickel)) }
            }
        }

        switch p.kind {
        case .humbucker:
            // The screw coil is on the side away from the middle of the pair of pickups.
            let screws = p.slot == .bridge ? -1.0 : 1.0
            if let metal = style.cover {
                b.slab(box(0, 0, 38, 69, 4), -4, top, .metal(metal), ease: 1.8)
                for y in poles { b.disc(at(screws * 9.5, y), top - 0.2, top + 0.45, radius: 2.4, .metal(metal)) }
            } else {
                b.slab(box(0, 0, 38, 69, 3), -4, top - 7, .metal(.nickel))
                for side in [1.0, -1.0] {
                    let screwCoil = side == screws
                    let colour = style.bobbins == .black || screwCoil ? black : cream
                    b.slab(box(side * 9.3, 0, 17.6, 67, 8.8), top - 7, top, .plastic(colour), ease: 1)
                    for y in poles {
                        b.disc(at(side * 9.3, y), top - 0.3, top + (screwCoil ? 0.7 : 0.25), radius: 2.45, .metal(screwCoil ? .nickel : .chrome))
                        if screwCoil {   // the screwdriver slot
                            b.slab(box(side * 9.3, y, 0.8, 3.8, 0.3), top + 0.6, top + 0.75, .plastic(black), ease: 0)
                        }
                    }
                }
            }
        case .p90:
            let colour: RGB = switch style.p90 {
            case .black: black
            case .cream: cream
            case .parchment: RGB(0.93, 0.89, 0.79)
            }
            b.slab(box(0, 0, 33.5, 85, 8), -4, top, .plastic(colour), ease: 1.5)
            for y in poles { b.disc(at(0, y), top - 0.2, top + 0.5, radius: 2.5, .metal(.nickel)) }
        case .single:
            // Uncovered: two fibre flatwork plates with the winding between, and rod magnets through them.
            b.slab(box(0, 0, 17.5, 74, 8.7), top - 9.6, top - 8, .plastic(black), ease: 0.3)
            b.slab(box(0, 0, 11.5, 65, 5.7), top - 8, top - 1.6, .winding, ease: 0.2)
            b.slab(box(0, 0, 17.5, 74, 8.7), top - 1.6, top, .plastic(black), ease: 0.3)
            for y in poles { b.disc(at(0, y), top - 0.4, top + 0.8, radius: 2.4, .metal(.nickel)) }
        }
    }

    // MARK: Knobs and switch

    /// A knob or a switch on each control that the body has a hole for.
    public func controls(_ style: KnobStyle) -> [HardwarePart] {
        guard let body, style != .off, body.plate != nil || !(body.controls ?? []).isEmpty else { return [] }
        let all = body.controls ?? []
        let ring = BodyGeometry.counterClockwise(body.outline())
        let fields = body.carveFields(board: L, outline: ring, bassSide: bassSide)
        var b = HardwareBuilder()
        func wood(_ p: SIMD2<Double>) -> Double { -max(fields.top?.depth(at: p) ?? 0, fields.access?.depth(at: p) ?? 0) }
        var standing = all.filter { Geometry2D.contains(ring, $0.at) }.map { ($0, wood($0.at)) }
        if let p = body.plate, Geometry2D.contains(ring, p.at) {
            let finish = style.metal ?? .nickel, metal = HardwareMaterial.metal(finish), z = wood(p.at), top = z + 1.3
            b.slab(p.outline, z, top, .sheet(finish), ease: 0.3)
            for s in p.screwPlaces { b.disc(s, top, top + 1.2, radius: 3, metal) }
            for c in p.parts where c.kind == .blade { b.slab(c.ring, top, top + 0.06, .plastic(RGB(0.03, 0.03, 0.03)), ease: 0.01) }
            standing += p.parts.map { ($0, top) }
        }
        for (c, z) in standing {
            switch c.kind {
            case .volume, .tone: knob(c.at, z, style, &b)
            case .toggle: toggle(c.at, z, style, &b)
            case .blade: blade(c, z, style, &b)
            }
        }
        return b.all
    }

    private func knob(_ c: SIMD2<Double>, _ z: Double, _ style: KnobStyle, _ b: inout HardwareBuilder) {
        // Radius and height up the side: a skirted top hat, or a straight metal barrel with a domed top.
        let side: [(r: Double, h: Double)] = style.metal == nil
            ? [(12.6, 0.8), (12.6, 2.4), (10.6, 4.6), (9.4, 13.4), (8.6, 14.4)]
            : [(9.3, 0.8), (9.5, 1.4), (9.5, 14.2), (8.6, 16), (6.2, 17), (3, 17.5)]
        b.loft(side.map { s in ControlCavity.circle(c, s.r, sides: 48).map { SIMD3($0.x, $0.y, z + s.h) } }, style.material)
        // The pointer line, toward the neck.
        let ivory = HardwareMaterial.plastic(style == .cream ? RGB(0.12, 0.1, 0.08) : RGB(0.93, 0.89, 0.79))
        let top = z + (style.metal == nil ? 14.4 : 16.4)
        b.slab(HardwareBuilder.rounded(c + SIMD2(4.6, 0), 6.4, 1.1, radius: 0.4), top - 0.6, top + 0.15, ivory, ease: 0.05)
    }

    private func toggle(_ c: SIMD2<Double>, _ z: Double, _ style: KnobStyle, _ b: inout HardwareBuilder) {
        let metal = HardwareMaterial.metal(style.metal ?? .nickel)
        b.disc(c, z, z + 1, radius: 9, metal)
        b.disc(c, z + 1, z + 4, radius: 6.4, metal)
        let foot = SIMD3(c.x, c.y, z + 3.5), lean = simd_normalize(SIMD3(0.32, 0, 1))
        b.rod(foot, foot + lean * 11, radius: 1.5, metal)
        b.rod(foot + lean * 9, foot + lean * 20, radius: 3.4, style.metal == nil ? style.material : .plastic(RGB(0.93, 0.89, 0.79)))
    }

    /// The screws, and the flat lever out of the slot with its tip, set to one end.
    private func blade(_ c: BodyControl, _ z: Double, _ style: KnobStyle, _ b: inout HardwareBuilder) {
        let metal = HardwareMaterial.metal(style.metal ?? .nickel), u = c.along, turn = (c.angle ?? 0) * .pi / 180
        for p in c.screwPlaces { b.disc(p, z, z + 1.4, radius: c.screwDiameter / 2 + 1.6, metal) }
        let swing = max(0, c.slotLength / 2 - 4.5), thick = min(1.6, c.hole * 0.7)
        func section(_ h: Double, _ w: Double, _ t: Double) -> [SIMD3<Double>] {
            // It leans outward as it rises.
            HardwareBuilder.rounded(c.at + u * (swing + h * 0.18), w, t, radius: t * 0.45, angle: turn).map { SIMD3($0.x, $0.y, z + h) }
        }
        b.loft([section(0, 6, thick), section(9, 5.4, thick)], metal)
        let tip = style.metal == nil ? style.material : HardwareMaterial.plastic(RGB(0.93, 0.89, 0.79))
        b.loft([section(7, 7.5, 4.6), section(8, 8.4, 5.6), section(15, 7.4, 5), section(19, 5.8, 4), section(20, 4.2, 2.8)], tip)
    }

    // MARK: Bridge

    public func bridgeParts(_ kind: BridgeHardware, _ finish: MetalFinish) -> [HardwarePart] {
        var b = HardwareBuilder()
        let x = bridge.x(L), top = saddleZ, m = HardwareMaterial.metal(finish)
        let saddles = (0..<6).map { -bridge.span / 2 + bridge.span * Double($0) / 5 }
        let w = bridge.span / 5 - 0.6
        switch kind {
        case .tuneOMatic:
            let post = bridge.span / 2 + 11
            for y in [-post, post] {
                b.disc(SIMD2(x, y), 0, 2.2, radius: 7, m)
                b.disc(SIMD2(x, y), 2.2, top - 4, radius: 3, m)
            }
            b.slab(HardwareBuilder.rounded(SIMD2(x, 0), 11, 2 * post + 9, radius: 5.4), top - 6.5, top - 2.2, m, ease: 1.2)
            for y in saddles { b.slab(HardwareBuilder.rounded(SIMD2(x, y), 6.5, w - 2.5, radius: 0.8), top - 2.6, top, m, ease: 1) }
            // The stop tailpiece, on its two studs behind the bridge.
            let tail = x - 40, h = max(8, top - 2)
            for y in [-post, post] {
                b.disc(SIMD2(tail, y), 0, 1.8, radius: 6.5, m)
                b.disc(SIMD2(tail, y), 1.8, h + 1, radius: 4, m)
            }
            b.slab(HardwareBuilder.rounded(SIMD2(tail, 0), 13, 2 * post + 13, radius: 6.4), h - 5.5, h, m, ease: 3)
        case .fixed:
            let wide = bridge.span + 27
            b.slab(HardwareBuilder.rounded(SIMD2(x - 9, 0), 42, wide, radius: 3), 0, 2.4, m, ease: 0.8)
            // The raised lip at the back, where the strings come in.
            b.slab(HardwareBuilder.rounded(SIMD2(x - 27.5, 0), 5, wide, radius: 2), 2.4, max(6, top - 2), m, ease: 1.5)
            for y in saddles {
                b.slab(HardwareBuilder.rounded(SIMD2(x - 3, y), 17, w, radius: 1.2), 2.4, top - 1.6, m, ease: 0.8)
                b.rod(SIMD3(x, y - w / 2 + 0.3, top - 2.4), SIMD3(x, y + w / 2 - 0.3, top - 2.4), radius: 2.4, m)
                b.rod(SIMD3(x - 25, y, top - 4.5), SIMD3(x - 11, y, top - 4.5), radius: 1.3, m)
            }
            for y in [-wide / 2 + 4, wide / 2 - 4] { for dx in [8.0, -16] { b.disc(SIMD2(x + dx, y), 2.2, 3.4, radius: 3, m) } }
        }
        return b.all
    }

    // MARK: Strap pins

    /// The two places for the pins, each on the body's edge with the way out from it: the tail on the centre line,
    /// and the tip of the bass horn.
    public func strapPinPlaces() -> [(point: SIMD2<Double>, out: SIMD2<Double>)] {
        guard let body else { return [] }
        let ring = body.outline(perSpan: 8)
        guard ring.count > 8 else { return [] }
        var tail: SIMD2<Double>? = nil
        for i in ring.indices {
            let p = ring[i], q = ring[(i + 1) % ring.count]
            if (p.y >= 0) != (q.y >= 0) {
                let x = p.x + (q.x - p.x) * (0 - p.y) / (q.y - p.y)
                if tail == nil || x < tail!.x { tail = SIMD2(x, 0) }
            }
        }
        var places: [(SIMD2<Double>, SIMD2<Double>)] = []
        if let tail { places.append((tail, SIMD2(-1, 0))) }
        let horn = ring.indices.filter { ring[$0].y * bassSide > 45 }.max { ring[$0].x < ring[$1].x }
        if let i = horn {
            let d = ring[(i + 4) % ring.count] - ring[(i + ring.count - 4) % ring.count]
            var out = simd_normalize(SIMD2(d.y, -d.x))
            if Geometry2D.contains(ring, ring[i] + out * 2) { out = -out }
            places.append((ring[i], out))
        }
        return places
    }

    public func strapPins(_ finish: MetalFinish) -> [HardwarePart] {
        var b = HardwareBuilder()
        let z = -(body?.thickness ?? 45) / 2, m = HardwareMaterial.metal(finish)
        for p in strapPinPlaces() {
            let o = SIMD3(p.point.x, p.point.y, z), n = SIMD3(p.out.x, p.out.y, 0)
            // Sunk a little, so the wide base doesn't stand off a tightly curved horn tip.
            b.rod(o - n * 2.5, o + n * 1.8, radius: 7, m)
            b.rod(o + n * 2.2, o + n * 7, radius: 4, m)
            b.rod(o + n * 7, o + n * 11, radius: 6.5, m)
        }
        return b.all
    }

    // MARK: Tuners

    /// In the neck's own frame (not lifted to the body).
    public static func tuners(_ layout: TunerLayout, _ finish: MetalFinish) -> [HardwarePart] {
        var b = HardwareBuilder()
        let m = HardwareMaterial.metal(finish), face = layout.faceZ, back = layout.backZ
        for p in layout.posts {
            // The nearest edge of the headstock: the button sticks out past it.
            var edge = p + SIMD2(0, 20), best = Double.infinity
            for i in layout.outline.indices {
                let a = layout.outline[i], c = layout.outline[(i + 1) % layout.outline.count]
                let t = max(0, min(1, simd_dot(p - a, c - a) / max(1e-9, simd_length_squared(c - a))))
                let q = a + (c - a) * t
                if simd_distance(p, q) < best { best = simd_distance(p, q); edge = q }
            }
            let out = best > 1e-6 ? (edge - p) / best : SIMD2(0, 1)
            b.disc(p, face - 0.2, face + 2.2, radius: 5, m)
            b.disc(p, face + 2.2, face + 10.5, radius: 3, m)
            b.disc(p, face + 10.5, face + 12, radius: 3.4, m)
            let angle = atan2(out.y, out.x)
            b.slab(HardwareBuilder.rounded(p + out * 2, 19, 15, radius: 6, angle: angle), back - 10, back + 0.2, m, ease: 0.4)
            let z = back - 5
            func along(_ d: Double) -> SIMD3<Double> { SIMD3(p.x + out.x * d, p.y + out.y * d, z) }
            b.rod(along(9), along(best + 6), radius: 2.6, m)
            // The button: a flat paddle.
            let side = SIMD3(-out.y, out.x, 0)
            func oval(_ d: Double, _ half: Double, _ thick: Double) -> [SIMD3<Double>] {
                (0..<20).map { i in
                    let t = Double(i) / 20 * 2 * .pi
                    return along(d) + side * (cos(t) * half) + SIMD3(0, 0, sin(t) * thick)
                }
            }
            b.loft([oval(best + 5, 3, 2.2), oval(best + 9, 8, 3), oval(best + 14, 9, 3), oval(best + 17, 6, 2)], m)
        }
        return b.all
    }
}
