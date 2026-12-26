import Testing
import Foundation
import simd
@testable import FretboardKit

struct HardwareTests {
    let L = FretboardLayout(FretboardParameters())

    /// A plain body with a horn on each side, fitted with three pickups.
    func body() -> BodyShape {
        var s = BodyShape(name: "Test", points: [SIMD2(78, 0), SIMD2(78, 30), SIMD2(140, 120), SIMD2(0, 160), SIMD2(-200, 130),
                                                 SIMD2(-320, 0), SIMD2(-200, -130), SIMD2(0, -160), SIMD2(120, -110), SIMD2(78, -30)])
        s[.neck] = .standard(.neck, .humbucker, board: L)
        s[.middle] = .standard(.middle, .single, board: L)
        s[.bridge] = .standard(.bridge, .p90, board: L)
        return s
    }

    func model(_ s: BodyShape?) -> HardwareModel { HardwareModel(board: L, strings: StringSpacing(), body: s, neckZ: 1) }

    func points(_ parts: [HardwarePart]) -> [SIMD3<Double>] { parts.flatMap(\.positions) }

    func bounds(_ parts: [HardwarePart]) -> (min: SIMD3<Double>, max: SIMD3<Double>) {
        let p = points(parts)
        return (p.reduce(p[0]) { simd_min($0, $1) }, p.reduce(p[0]) { simd_max($0, $1) })
    }

    func sound(_ parts: [HardwarePart]) -> Bool {
        !parts.isEmpty && parts.allSatisfy { part in
            part.positions.count % 3 == 0 && part.positions.count == part.normals.count
                && part.positions.allSatisfy { $0.x.isFinite && $0.y.isFinite && $0.z.isFinite }
                && part.normals.allSatisfy { abs(simd_length($0) - 1) < 1e-6 }
        }
    }

    @Test func olderProjectsGetOnlyTheBoneNut() throws {
        var json = try #require(JSONSerialization.jsonObject(with: ProjectFile().encoded()) as? [String: Any])
        json["hardware"] = nil
        let h = try ProjectFile.decode(JSONSerialization.data(withJSONObject: json)).hardware
        #expect(h == Hardware())
        #expect(h.boneNut && h.bridge == nil && h.tuners == nil && h.strapPins == nil)
        #expect(Pickup.Slot.allCases.allSatisfy { !h[$0].on })
    }

    @Test func choicesAreSavedWithTheProject() throws {
        var p = ProjectFile()
        p.hardware.neckPickup.on = true
        p.hardware.neckPickup.cover = .gold
        p.hardware.bridgePickup.bobbins = .zebra
        p.hardware.middlePickup.p90 = .parchment
        p.hardware.tuners = .black
        p.hardware.bridge = .fixed
        p.hardware.bridgeFinish = .nickel
        p.hardware.strapPins = .gold
        p.hardware.boneNut = false
        #expect(try ProjectFile.decode(p.encoded()).hardware == p.hardware)
    }

    @Test func theNutSpansTheBoardAndStandsAboveIt() {
        for fender in [false, true] {
            var q = FretboardParameters(); q.fenderNut = fender
            let L = FretboardLayout(q)
            let nut = HardwareModel(board: L, strings: StringSpacing(), body: nil, neckZ: 0).nut(slot: NutSlotSettings(), ledge: 5)
            #expect(sound(nut))
            let b = bounds(nut)
            #expect(abs(b.min.x - L.xNut) < 1e-6 && b.max.x > L.xNut + 2)
            #expect(abs(b.max.y - L.taperHalfWidth(at: L.xNut)) < 1e-6 && abs(b.min.y + b.max.y) < 1e-6)
            #expect(b.max.z > L.topZ(x: L.xNut, y: 0) + 1)
            #expect(fender ? b.max.x <= L.xEnd : b.min.z == 0)
        }
    }

    @Test func pickupsSitInTheirRouts() throws {
        let s = body()
        var h = Hardware()
        #expect(model(s).pickups(h).isEmpty)
        for slot in Pickup.Slot.allCases {
            h = Hardware(); h[slot].on = true
            let p = try #require(s[slot]), parts = model(s).pickups(h)
            #expect(sound(parts))
            let b = bounds(parts), ring = Geometry2D.bounds([p.ring(board: L)])
            #expect(b.min.x >= ring.min.x && b.max.x <= ring.max.x && b.min.y >= ring.min.y && b.max.y <= ring.max.y)
            #expect(b.max.z > 1 && b.max.z < model(s).stringZ(p.centre(board: L).x))
            #expect(b.min.z > -p.depth)
        }
        // No rout, no pickup.
        var bare = s; bare[.neck] = nil
        h = Hardware(); h.neckPickup.on = true
        #expect(model(bare).pickups(h).isEmpty)
    }

    @Test func humbuckerOptionsChangeTheMaterials() {
        var s = body(); s[.middle] = nil; s[.bridge] = nil
        var h = Hardware(); h.neckPickup.on = true
        func materials() -> Set<HardwareMaterial> { Set(model(s).pickups(h).map(\.material)) }
        let black = materials()
        h.neckPickup.bobbins = .zebra
        #expect(materials().count == black.count + 1)
        h.neckPickup.cover = .gold
        #expect(materials() == [.metal(.gold)])
    }

    @Test func bridgesSitOnTheSaddleLine() {
        let s = body(), m = model(s), x = BridgeMarker().x(L)
        for kind in BridgeHardware.allCases {
            let parts = m.bridgeParts(kind, .chrome)
            #expect(sound(parts))
            let b = bounds(parts)
            #expect(b.min.x < x && b.max.x > x && b.min.z >= -1e-9)
            #expect(abs(b.max.z - m.saddleZ) < 0.5 || b.max.z <= m.saddleZ + 2)
        }
        #expect(bounds(m.bridgeParts(.tuneOMatic, .chrome)).min.x < x - 40)   // the separate tailpiece
    }

    @Test func strapPinsGoOnTheTailAndTheBassHorn() {
        let places = model(body()).strapPinPlaces()
        #expect(places.count == 2)
        #expect(abs(places[0].point.x + 320) < 3 && places[0].point.y == 0 && places[0].out.x < 0)
        #expect(places[1].point.y * BodyTrace.bassSideY > 0 && places[1].point.x > 60)
        #expect(!Geometry2D.contains(body().outline(perSpan: 8), places[1].point + places[1].out * 3))
        #expect(sound(model(body()).strapPins(.black)))
    }

    @Test func aTunerGoesOnEveryPost() {
        let t = NeckModel.tunerLayout(board: L, neck: NeckParameters(), strings: StringSpacing())
        #expect(t.posts.count == 6)
        #expect(t.faceZ < 0 && t.backZ < t.faceZ)
        let parts = HardwareModel.tuners(t, .nickel)
        #expect(sound(parts))
        #expect(bounds(parts).max.z > t.faceZ + 10 && bounds(parts).min.z < t.backZ - 8)
    }
}
