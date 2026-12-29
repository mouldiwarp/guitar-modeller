import Foundation
import simd

// A Telecaster-style control plate: a metal plate on the top with the switch and both pots hanging from it, over a cavity
// routed into the top. Nothing goes through the body.

public struct ControlPlate: Codable, Equatable, Sendable {
    /// The plate's middle. It belongs to the body, so it goes along when the body is slid along the neck.
    public var at: SIMD2<Double>
    /// Anticlockwise from the strings, in degrees, seen from the top.
    public var angle = 0.0
    /// The controls in the other order: volume nearest the neck, the switch at the tail.
    public var reversed = false
    // A standard plate: makers list 158.8 to 160 by 32 mm, with 148.5 to 150 mm between the screws.
    public var length = 160.0
    public var width = 32.0
    public var screws = 149.2
    /// The plate's screws' pilot holes, blind.
    public var screwHole = 2.5
    /// The cavity under it: short of the screws, wide enough for full-size pots, and with an edge for the plate to sit on.
    public var cavityLength = 139.7
    public var cavityWidth = 27.0
    public var depth = 38.0

    public init(at: SIMD2<Double>, angle: Double = 0) { self.at = at; self.angle = angle }

    public static let lengths = 60.0...220.0
    public static let widths = 15.0...80.0
    public static let depths = 5.0...60.0
    public static let screwHoles = 1.0...6.0
    static let pilotDepth = 12.0
    /// The least wood left under the cavity.
    static let floor = 4.0

    public var along: SIMD2<Double> { let t = angle * .pi / 180; return SIMD2(cos(t), sin(t)) }

    private func box(_ l: Double, _ w: Double, _ radius: Double) -> [SIMD2<Double>] {
        BodyGeometry.counterClockwise(HardwareBuilder.rounded(at, l, w, radius: radius, angle: angle * .pi / 180))
    }
    /// The plate's own edge, its ends fully rounded.
    public var outline: [SIMD2<Double>] { box(length, width, width / 2) }
    /// The cavity, its corners those of a 12.7 mm cutter.
    public var cavity: [SIMD2<Double>] { box(cavityLength, cavityWidth, 6.35) }
    public var screwPlaces: [SIMD2<Double>] { [at + along * (screws / 2), at - along * (screws / 2)] }
    public var screwRings: [[SIMD2<Double>]] { screwPlaces.map { ControlCavity.circle($0, screwHole / 2, sides: 16) } }

    /// The switch and the pots on it, neck end first: the pots 48 mm apart, as on a standard plate.
    public var parts: [BodyControl] {
        let side = reversed ? -1.0 : 1.0
        return [(BodyControl.Kind.blade, 40.0), (.volume, reversed ? -50.0 : -2.0), (.tone, reversed ? -2.0 : -50.0)].map { kind, x in
            // Reversed, the plate is turned end for end, and the volume still comes before the tone from the neck.
            var c = BodyControl(kind, at: at + along * (x * side), hole: kind == .blade ? 1.6 : 9.5)
            c.angle = angle
            c.length = kind == .blade ? 27 : nil
            return c
        }
    }

    /// The standard sizes, where it is.
    public mutating func resetSizes() { let r = reversed; self = ControlPlate(at: at, angle: angle); reversed = r }
}

extension ControlPlan {
    public struct Plate: Sendable {
        public var plate: ControlPlate
        /// The cavity's depth as cut.
        public var depth: Double
        public var problem: String?
        /// What is routed into the top for it: the cavity, then the screws' pilot holes.
        public var routs: [(ring: [SIMD2<Double>], depth: Double)] {
            problem == nil ? [(plate.cavity, depth)] + plate.screwRings.map { ($0, min(depth, ControlPlate.pilotDepth)) } : []
        }
    }
}

extension BodyShape {
    func platePlan(_ p: ControlPlate, outline ring: [SIMD2<Double>], blocked: [[SIMD2<Double>]],
                   top: ((SIMD2<Double>) -> Double)?, back: ((SIMD2<Double>) -> Double)?) -> (plate: ControlPlan.Plate, notes: [String]) {
        typealias P = SIMD2<Double>
        var out = ControlPlan.Plate(plate: p, depth: min(p.depth, thickness - ControlPlate.floor)), notes: [String] = []
        func dense(_ r: [P]) -> [P] { Geometry2D.densify(ring: r, maxLen: 2) }
        func meets(_ a: [P], _ b: [P], gap: Double) -> Bool {
            b.count > 2 && (dense(a).contains { Geometry2D.contains(b, $0) || Geometry2D.ringDistance(b, $0) < gap } || dense(b).contains { Geometry2D.contains(a, $0) })
        }
        let cuts = [p.cavity] + p.screwRings, plate = p.outline
        if out.depth < 3 {
            out.problem = "Control plate: the body is too thin for its cavity, so it is not cut."
        } else if cuts.contains(where: { dense($0).contains { !Geometry2D.contains(ring, $0) || Geometry2D.ringDistance(ring, $0) < 3 } }) {
            out.problem = "Control plate: its cavity or a screw is off the body or too near its edge, so it is not cut."
        } else if blocked.contains(where: { b in cuts.contains { meets($0, b, gap: 2) } }) {
            out.problem = "Control plate: its cavity runs into the neck pocket or a pickup rout, so it is not cut."
        } else if p.screwPlaces.contains(where: { Geometry2D.contains(p.cavity, $0) || Geometry2D.ringDistance(p.cavity, $0) < p.screwHole / 2 + 1 }) {
            out.problem = "Control plate: its cavity reaches its screws, so it is not cut. Make the cavity shorter, or set the screws further apart."
        }
        guard out.problem == nil else { return (out, notes) }
        if dense(p.cavity).contains(where: { !Geometry2D.contains(plate, $0) || Geometry2D.ringDistance(plate, $0) < 1 }) {
            notes.append("Control plate: it does not cover its cavity all round.")
        }
        if dense(plate).contains(where: { !Geometry2D.contains(ring, $0) }) { notes.append("Control plate: it overhangs the edge of the body.") }
        if blocked.contains(where: { meets(plate, $0, gap: 0) }) { notes.append("Control plate: it lies over the neck pocket or a pickup rout.") }
        for c in p.parts where !c.component.allSatisfy({ Geometry2D.contains(p.cavity, $0) }) {
            notes.append("Control plate: the \(c.componentName) does not fit in its cavity.")
        }
        if p.depth > out.depth + 0.01 { notes.append(String(format: "Control plate: its cavity is cut %.1f mm deep, to leave %.0f mm of wood under it.", out.depth, ControlPlate.floor)) }
        let across = dense(plate) + dense(p.cavity)
        if let top, across.contains(where: { top($0) > 0.3 }) { notes.append("Control plate: a carve in the top reaches it, so it will not sit flat.") }
        if let back, (dense(p.cavity) + p.parts.map(\.at)).contains(where: { thickness - out.depth - back($0) < 3 }) {
            notes.append("Control plate: the belly carve leaves less than 3 mm of wood under its cavity.")
        }
        return (out, notes)
    }

    /// A place for a control plate: on the treble side by the bridge, in line with the strings if it fits, turned if not.
    public func placeForPlate(board L: FretboardLayout, blocked: [[SIMD2<Double>]], bassSide: Double) -> ControlPlate {
        typealias P = SIMD2<Double>
        let ring = BodyGeometry.counterClockwise(outline(perSpan: 8)), b = Geometry2D.bounds([ring]), treble = -bassSide
        let wish = P((bridge ?? BridgeMarker()).x(L) - 5, treble * 72)
        let taken = blocked + (controls ?? []).map(\.component)
        for angle in [0.0, 10, -10, 20, -20, 30, -30] {
            var best: (d: Double, p: ControlPlate)?
            for x in stride(from: b.min.x + 20, through: b.max.x, by: 5) {
                for y in stride(from: 30.0, through: max(30, abs(treble > 0 ? b.max.y : b.min.y)), by: 4) {
                    let at = P(x, y * treble), d = simd_distance(at, wish)
                    guard d < best?.d ?? .infinity else { continue }
                    let p = ControlPlate(at: at, angle: angle), edge = Geometry2D.densify(ring: p.outline, maxLen: 8)
                    guard edge.allSatisfy({ q in Geometry2D.contains(ring, q) && Geometry2D.ringDistance(ring, q) >= 4
                                                && taken.allSatisfy { !Geometry2D.contains($0, q) && Geometry2D.ringDistance($0, q) >= 2 } }),
                          taken.allSatisfy({ r in r.allSatisfy { !Geometry2D.contains(p.outline, $0) } }) else { continue }
                    best = (d, p)
                }
            }
            if let best { return best.p }
        }
        return ControlPlate(at: wish)
    }
}
