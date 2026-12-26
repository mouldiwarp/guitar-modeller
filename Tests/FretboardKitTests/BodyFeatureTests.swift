import Foundation
import Testing
import simd
@testable import FretboardKit

struct BodyFeatureTests {
    let layout = FretboardLayout(FretboardParameters())
    let neck = NeckParameters()
    let pocket = NeckPocketSettings()

    /// A plain two-bout body reaching past the neck pickup.
    var shape: BodyShape {
        BodyShape(name: "T", points: [[80, 40], [70, 120], [-40, 150], [-120, 110], [-220, 165], [-320, 110], [-335, 0],
                                      [-320, -110], [-220, -165], [-120, -110], [-40, -150], [70, -120], [80, -40], [78, 0]], thickness: 45)
    }

    func build(_ s: BodyShape, bassSide: Double = 1) -> IndexedMesh {
        s.mesh(board: layout, neck: neck, pocket: pocket, bassSide: bassSide)
    }

    @Test func theSaddleLineIsOneScaleLengthFromTheNut() {
        #expect(abs(layout.xNut - BridgeMarker.scaleX(layout) - layout.params.scaleLength) < 1e-9)
    }

    @Test(arguments: Pickup.Kind.allCases) func eachPickupIsRoutedAndWatertight(kind: Pickup.Kind) {
        var s = shape
        let plain = build(s)
        s[.bridge] = .standard(.bridge, kind, board: layout)
        let m = build(s)
        #expect(m.isWatertight)
        #expect(plain.volume - m.volume > 30_000)
    }

    @Test func threePickupsAreRouted() {
        var s = shape
        let plain = build(s)
        s[.neck] = .standard(.neck, .humbucker, board: layout)
        s[.middle] = .standard(.middle, .single, board: layout)
        s[.bridge] = .standard(.bridge, .p90, board: layout)
        let r = s.routs(board: layout, outline: s.outline(), pocket: NeckPocketToolpath.region(board: layout, neck: neck, pocket, body: s), bassSide: 1)
        #expect(r.kept.count == 3, "\(r.warnings)")
        #expect(build(s).isWatertight)
        #expect(plain.volume - build(s).volume > 100_000)
    }

    @Test(arguments: [1.0, -1.0]) func carvesTakeWoodFromTheBassSide(bassSide: Double) {
        var s = shape
        let plain = build(s, bassSide: bassSide)
        s.forearm = .forearm
        let top = build(s, bassSide: bassSide)
        #expect(top.isWatertight)
        #expect(plain.volume - top.volume > 20_000)
        s.belly = .belly
        let both = build(s, bassSide: bassSide)
        #expect(both.isWatertight)
        #expect(top.volume - both.volume > 50_000)
        // Only the bass side's top is lowered (rout-free body, so anything below 0 and above the floor is carve).
        let lowered = both.vertices.filter { $0.z < -1 && $0.z > -10 && $0.x < -100 && abs($0.y) < 160 }
        #expect(lowered.allSatisfy { $0.y * bassSide > 0 })
    }

    @Test func everythingTogetherWithCarvesOverTheEdgeIsWatertight() {
        var s = shape
        s[.neck] = .standard(.neck, .single, board: layout)
        s[.bridge] = .standard(.bridge, .humbucker, board: layout)
        s.forearm = Bevel(position: 0.3, inset: 110, angle: 30, depth: 20)
        s.belly = Carve(position: 0.75, length: 400, width: 160, depth: 25, scoop: 1)
        let m = build(s)
        #expect(m.isWatertight)
        #expect(m.vertices.allSatisfy { $0.z <= 1e-9 && $0.z >= -45 - 1e-9 })
    }

    @Test func aPickupOffTheBodyIsLeftOutWithAWarning() {
        var s = shape
        s[.bridge] = Pickup(slot: .bridge, kind: .p90, fromSaddle: -400)
        let r = s.routs(board: layout, outline: s.outline(), pocket: [], bassSide: 1)
        #expect(r.kept.isEmpty && r.warnings.count == 1)
        #expect(build(s).isWatertight)
    }

    @Test(arguments: [1.0, -1.0]) func theForearmCarveIsOneFlatFace(bassSide: Double) throws {
        var s = shape
        s.forearm = .forearm
        let ring = BodyGeometry.counterClockwise(s.outline())
        let f = try #require(BevelField(.forearm, outline: ring, bassSide: bassSide))
        let m = build(s, bassSide: bassSide)
        #expect(m.isWatertight)
        // Every point of the top is flat, or on the one sloping plane beyond the line.
        for v in m.vertices where v.z > -20 && v.z < -1e-6 && v.x < -100 {
            let d = SIMD2(v.x, v.y) - f.anchor
            #expect(abs(-v.z - 10 * simd_dot(d, f.normal) / f.reach) < 0.01)
            #expect(v.y * bassSide > 0)
        }
        #expect(abs((m.vertices.filter { $0.z > -20 && $0.x < -100 }.map(\.z).min() ?? 0) + 10) < 0.05)
        // The line itself is made of mesh corners at the height of the top.
        let onLine = m.vertices.filter { $0.z > -1e-6 && abs(simd_dot(SIMD2($0.x, $0.y) - f.anchor, f.normal)) < 0.03 }
        #expect(onLine.count > 5)
    }

    @Test(arguments: [-30.0, 0, 45, 75]) func theForearmLineAtAnyAngleStaysOffTheTrebleSide(angle: Double) {
        var s = shape
        s.forearm = Bevel(position: 0.27, inset: 70, angle: angle, depth: 12)
        s[.bridge] = .standard(.bridge, .p90, board: layout)
        let m = build(s)
        #expect(m.isWatertight)
        let treble = m.vertices.contains { $0.y < -1 && $0.x < -100 && $0.z > -12.1 && $0.z < -1e-6 }
        let warned = s.build(board: layout, neck: neck, pocket: pocket, bassSide: 1).warnings.contains { $0.contains("treble side") }
        #expect(!treble || warned)
    }

    @Test func aPickupAcrossTheForearmLineIsWatertight() {
        var s = shape
        s.forearm = Bevel(position: 0.3, inset: 140, angle: 20, depth: 8)
        s[.bridge] = .standard(.bridge, .humbucker, board: layout)
        #expect(build(s).isWatertight)
    }

    @Test func anEarlierCurvedForearmStillOpens() throws {
        let old = #"{"position":0.31,"length":200,"width":75,"depth":11,"scoop":-0.2}"#
        let b = try JSONDecoder().decode(Bevel.self, from: Data(old.utf8))
        #expect(b.position == 0.31 && b.depth == 11 && b.angle == Bevel.forearm.angle)
    }

    @Test func exportsCarryThePlanLinesOnTheirOwnLayers() {
        var s = shape
        s[.bridge] = .standard(.bridge, .humbucker, board: layout)
        s.belly = .belly
        let lines = s.planLines(board: layout, bassSide: 1)
        #expect(lines.map(\.layer) == ["SADDLE", "PICKUP_BRIDGE", "BELLY_CARVE"])
        let dxf = BodyGeometry.dxf(s.outline(), lines: lines), svg = BodyGeometry.svg(s.outline(), name: "T", lines: lines)
        for l in lines { #expect(dxf.contains(l.layer) && svg.contains("id=\"\(l.layer)\"")) }
    }

    @Test func featuresSurviveSavingAProject() throws {
        var s = shape
        s[.neck] = .standard(.neck, .humbucker, board: layout)
        s[.middle] = .standard(.middle, .single, board: layout)
        s[.bridge] = .standard(.bridge, .p90, board: layout)
        s.forearm = .forearm; s.belly = .belly
        s.bridge = BridgeMarker(); s.bridge?.setback = 2.5; s.bridge?.span = 56
        var file = ProjectFile()
        file.body.shape = s
        let back = try ProjectFile.decode(file.encoded())
        #expect(back.body.shape == s)
    }

    @Test func shapesSavedBeforeFeaturesStillOpen() throws {
        let old = #"{"id":"C35619B2-33B4-4666-82EE-BFEEB1728ACB","inspiredBy":"","name":"GM1","points":[[0,0],[1,0],[0,1]],"thickness":44}"#
        let s = try JSONDecoder().decode(BodyShape.self, from: Data(old.utf8))
        #expect(s.pickups == nil && s.forearm == nil && !s.hasFeatures)
    }
}
