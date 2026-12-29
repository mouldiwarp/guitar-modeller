import Foundation
import Testing
import simd
@testable import GuitarKit

struct ControlPlateTests {
    typealias P = SIMD2<Double>
    let C = BodyControlTests()
    var T: BodyFeatureTests { C.T }
    func area(_ r: [P]) -> Double { C.area(r) }

    func fitted(_ bassSide: Double) -> BodyShape {
        var s = T.shape
        s[.neck] = .standard(.neck, .single, board: C.layout)
        s[.bridge] = .standard(.bridge, .single, board: C.layout)
        let blocked = (s.pickups ?? []).map { $0.ring(board: C.layout, bassSide: bassSide) } + [NeckPocketToolpath.region(board: C.layout, neck: T.neck, T.pocket, body: s)]
        s.plate = s.placeForPlate(board: C.layout, blocked: blocked, bassSide: bassSide)
        return s
    }

    @Test(arguments: [1.0, -1.0], [false, true]) func thePlatesCavityIsCutIntoTheTopOnly(bassSide: Double, reversed: Bool) throws {
        var s = fitted(bassSide)
        s.plate!.reversed = reversed
        let p = s.plate!, b = C.build(s, bassSide)
        #expect(b.warnings.isEmpty && b.mesh.isWatertight, "\(b.warnings) \(p)")
        #expect(p.at.y * bassSide < 0)
        var plain = s; plain.plate = nil
        let gone = area(p.cavity) * 38 + p.screwRings.reduce(0) { $0 + area($1) } * 12
        #expect(abs(C.build(plain, bassSide).mesh.volume - b.mesh.volume - gone) < 1)
        // Nothing comes out of the back.
        #expect(b.mesh.vertices.allSatisfy { !Geometry2D.contains(p.cavity, P($0.x, $0.y)) || $0.z >= -38.001 })
        #expect(try JSONDecoder().decode(BodyShape.self, from: JSONEncoder().encode(s)) == s)
        let layers = Set(s.planLines(board: C.layout, bassSide: bassSide).map(\.layer))
        #expect(layers.isSuperset(of: ["CONTROL_PLATE", "CONTROL_PLATE_CAVITY", "CONTROL_PLATE_SCREWS"]))
    }

    @Test(arguments: [0.0, 17, -90]) func theStandardSizesFitTheParts(angle: Double) {
        for reversed in [false, true] {
            var p = ControlPlate(at: P(-200, -60), angle: angle); p.reversed = reversed
            #expect(abs(simd_distance(p.screwPlaces[0], p.screwPlaces[1]) - 149.2) < 1e-9)
            #expect(p.cavity.allSatisfy { Geometry2D.contains(p.outline, $0) && Geometry2D.ringDistance(p.outline, $0) > 2 })
            let parts = p.parts
            for c in parts { #expect(c.component.allSatisfy { Geometry2D.contains(p.cavity, $0) }, "\(c.kind)") }
            for i in 0..<3 { for j in 0..<3 where i != j { #expect(parts[i].component.allSatisfy { !Geometry2D.contains(parts[j].component, $0) }) } }
            #expect(abs(simd_distance(parts[1].at, parts[2].at) - 48) < 1e-9)
            // Neck end first: switch, volume, tone; reversed: volume, tone, switch.
            let order = parts.sorted { simd_dot($0.at, p.along) > simd_dot($1.at, p.along) }.map(\.kind)
            #expect(order == (reversed ? [.volume, .tone, .blade] : [.blade, .volume, .tone]))
        }
    }

    @Test func whatCannotBeCutIsLeftOutAndSaid() {
        let s = fitted(1)
        func check(_ word: String, _ change: (inout BodyShape) -> Void) {
            var t = s; change(&t)
            let b = C.build(t, 1)
            #expect(b.mesh.isWatertight && b.warnings.contains { $0.contains(word) }, "\(word): \(b.warnings)")
        }
        check("off the body") { $0.plate!.at = P(-600, 0) }
        check("a pickup rout") { $0.plate!.at = $0[.bridge]!.centre(board: C.layout) }
        check("reaches its screws") { $0.plate!.cavityLength = 149 }
        check("does not cover its cavity") { $0.plate!.width = 26 }
        check("volume pot does not fit") { $0.plate!.cavityWidth = 22 }
        check("to leave 4 mm of wood") { $0.plate!.depth = 60 }
        check("the control plate, so its hole") { $0.controls = [BodyControl(.volume, at: $0.plate!.at)] }
        var t = s
        t.slide(by: P(5, 0))
        #expect(t.plate!.at == s.plate!.at + P(5, 0))
        t.plate!.width = 40; t.plate!.resetSizes()
        #expect(t.plate!.width == 32 && t.plate!.at == s.plate!.at + P(5, 0))
    }

    @Test func otherControlsKeepClearOfIt() {
        var s = fitted(1)
        s.cavity = ControlCavity()
        s.controls = [BodyControl(.toggle, at: P(20, 90))]
        #expect(C.build(s, 1).mesh.isWatertight && C.build(s, 1).warnings.isEmpty, "\(C.build(s, 1).warnings)")
        let at = s.placeForControl(.volume, board: C.layout, blocked: [], bassSide: 1)
        #expect(!Geometry2D.contains(s.plate!.outline, at))
    }

    @Test(arguments: KnobStyle.allCases) func thePlateIsShownWithItsKnobs(style: KnobStyle) {
        let s = fitted(BodyTrace.bassSideY)
        let pts = HardwareModel(board: C.layout, strings: MarkerSettings().strings, body: s, neckZ: 5).controls(style).flatMap(\.positions)
        #expect(pts.isEmpty == (style == .off))
        #expect(pts.allSatisfy { $0.z >= 0 && $0.z < 30 && (Geometry2D.contains(s.plate!.outline, P($0.x, $0.y)) || Geometry2D.ringDistance(s.plate!.outline, P($0.x, $0.y)) < 0.1) })
    }
}
