import Testing
import Foundation
import simd
@testable import FretboardKit

@Suite struct BodyPocketMeshTests {
    typealias P = SIMD2<Double>
    let L = FretboardLayout(FretboardParameters())
    let neck = NeckParameters()

    /// An oval body (like the Body Designer's plain outline) whose neck end is at X = `end` on the centre line.
    func oval(end: Double, thickness: Double = 45) -> BodyShape {
        let a = 165.0, b = 138.0, cx = end - a
        let pts: [P] = (0..<24).map { i in
            let t = 2 * Double.pi * Double(i) / 24
            let s = sin(t), c = cos(t)
            let waist = 1 - 0.1 * pow(abs(s), 6) * (1 - c * c)
            let lower = c < 0 ? 1.0 : 0.94 + 0.06 * (1 - c)
            return P(cx + a * c, b * s * waist * lower)
        }
        return BodyShape(name: "Oval", points: pts, thickness: thickness)
    }

    /// Area of the region in both rings, by sampling a fine grid (independent of the clipping code).
    func overlapArea(_ a: [P], _ b: [P], step: Double = 0.35) -> Double {
        let ba = Geometry2D.bounds([a]), bq = Geometry2D.bounds([b])
        let bb = (min: simd_max(ba.min, bq.min), max: simd_min(ba.max, bq.max))
        var n = 0
        var y = bb.min.y + step / 2
        while y < bb.max.y {
            var x = bb.min.x + step / 2
            while x < bb.max.x {
                if Geometry2D.contains(a, P(x, y)) && Geometry2D.contains(b, P(x, y)) { n += 1 }
                x += step
            }
            y += step
        }
        return Double(n) * step * step
    }

    /// Area of the triangles facing straight up at height z.
    func upArea(_ m: IndexedMesh, z: Double) -> (area: Double, min: SIMD3<Double>, max: SIMD3<Double>) {
        var a = 0.0, lo = SIMD3<Double>(repeating: .infinity), hi = SIMD3<Double>(repeating: -.infinity)
        for t in m.allTriangles where abs(t.a.z - z) < 1e-9 && abs(t.b.z - z) < 1e-9 && abs(t.c.z - z) < 1e-9 {
            let n = simd_cross(t.b - t.a, t.c - t.a)
            guard n.z > 0 else { continue }
            a += n.z / 2
            for p in [t.a, t.b, t.c] { lo = simd_min(lo, p); hi = simd_max(hi, p) }
        }
        return (a, lo, hi)
    }

    @Test func rectangleWithRectangularPocketIsExact() {
        // 200 × 100 body from X -150 to 50; a 40 wide pocket from X 0 running out past the end, 20 deep.
        let body = [P(-150, -50), P(50, -50), P(50, 50), P(-150, 50)]
        let pocket = [P(0, -20), P(80, -20), P(80, 20), P(0, 20)]
        let m = BodyGeometry.bodyWithPocket(outline: body, thickness: 40, pocket: pocket, depth: 20)
        #expect(m.isWatertight)
        #expect(abs(m.volume - (200 * 100 * 40 - 50 * 40 * 20)) < 1e-6)
        let floor = upArea(m, z: -20)
        #expect(abs(floor.area - 50 * 40) < 1e-6)
        #expect(abs(floor.min.x - 0) < 1e-9 && abs(floor.max.x - 50) < 1e-9)
        #expect(abs(upArea(m, z: 0).area - (200 * 100 - 50 * 40)) < 1e-6)
    }

    @Test func closedPocketInsideTheBodyMakesAHole() {
        let body = [P(-150, -50), P(50, -50), P(50, 50), P(-150, 50)]
        let pocket = [P(-40, -20), P(20, -20), P(20, 20), P(-40, 20)]
        let m = BodyGeometry.bodyWithPocket(outline: body, thickness: 40, pocket: pocket, depth: 15)
        #expect(m.isWatertight)
        #expect(abs(m.volume - (200 * 100 * 40 - 60 * 40 * 15)) < 1e-6)
    }

    @Test func pocketMissingTheBodyLeavesTheBlank() {
        let body = [P(-150, -50), P(50, -50), P(50, 50), P(-150, 50)]
        let pocket = [P(60, -20), P(90, -20), P(90, 20), P(60, 20)]
        let m = BodyGeometry.bodyWithPocket(outline: body, thickness: 40, pocket: pocket, depth: 15)
        #expect(m.isWatertight)
        #expect(abs(m.volume - 200 * 100 * 40) < 1e-6)
    }

    @Test func degenerateCrossingsAreNudged() {
        // The pocket's corners and edges lie exactly on the body's.
        let body = [P(0, 0), P(100, 0), P(100, 100), P(0, 100)]
        let pocket = [P(50, 0), P(100, 0), P(100, 50), P(50, 50)]
        let m = BodyGeometry.bodyWithPocket(outline: body, thickness: 30, pocket: pocket, depth: 10)
        #expect(m.isWatertight)
        #expect(abs(m.volume - (100 * 100 * 30 - 50 * 50 * 10)) < 0.5)
    }

    @Test func bodyShapeWithNeckPocket() {
        var s = NeckPocketSettings()
        let len = NeckPocketToolpath.length(board: L, neck: neck, s)
        let body = oval(end: len)
        let D = NeckPocketToolpath.depth(board: L, neck: neck, s)
        #expect(D > 5 && D < body.thickness)
        let clock = ContinuousClock()
        var m = IndexedMesh()
        let took = clock.measure { m = body.mesh(board: L, neck: neck, pocket: s) }
        #expect(m.isWatertight)
        #expect(took < .seconds(1), "meshing took \(took)")

        let outline = body.outline()
        let region = NeckPocketToolpath.region(board: L, neck: neck, s)
        #expect(Geometry2D.signedArea(region) > 0)
        #expect(Geometry2D.bounds([region]).max.x > (body.neckEdgeX ?? 0) + 1)    // runs out past the edge
        let inside = overlapArea(outline, region)
        let blank = abs(Geometry2D.signedArea(BodyGeometry.counterClockwise(outline))) * body.thickness
        #expect(abs(m.volume - (blank - inside * D)) < 0.003 * inside * D)
        #expect(abs(body.mesh().volume - blank) < 1e-6 * blank)

        // The floor: at -D, from the heel end of the pocket (X = -fit) to the body's edge, as wide as the pocket.
        let floor = upArea(m, z: -D)
        #expect(abs(floor.area - inside) < 0.005 * inside)
        #expect(abs(floor.min.x - 0) < 1e-6)
        let edge = body.neckEdge(halfWidth: L.taperHalfWidth(at: len))!
        #expect(floor.max.x <= edge.far + 1e-6 && floor.max.x > edge.near - 1)
        // As wide as the pocket: the neck narrows toward +X, so widest where the heel corners end.
        #expect(abs(floor.max.y - L.taperHalfWidth(at: L.cornerTangentX)) < 0.05)
        #expect(abs(floor.min.y + floor.max.y) < 1e-6)
        // Nothing below the floor but the bottom, and the floor is the only face at that height.
        #expect(abs(m.boundsMin.z + body.thickness) < 1e-9 && abs(m.boundsMax.z) < 1e-9)

        // A looser fit moves the walls out and the heel end back by the same amount; the depth setting is used.
        s.fit = 0.5; s.manualDepth = true; s.depth = 18
        let m2 = body.mesh(board: L, neck: neck, pocket: s)
        #expect(m2.isWatertight)
        let f2 = upArea(m2, z: -18)
        #expect(abs(f2.min.x + 0.5) < 1e-6)
        #expect(f2.area > floor.area)
    }

    @Test func pocketStopsShortOfALongBody() {
        // The body runs 40 mm past the pocket's open end: the pocket is closed at the end the cutter reaches.
        // (The automatic length follows the body, so this is a pocket length set by hand.)
        var s = NeckPocketSettings()
        s.manualLength = true; s.length = NeckModel.heelFlatEnd(board: L, neck: neck)
        let xEnd = NeckPocketToolpath.openEnd(board: L, neck: neck, s)
        let body = oval(end: xEnd + 40)
        let m = body.mesh(board: L, neck: neck, pocket: s)
        #expect(m.isWatertight)
        let D = NeckPocketToolpath.depth(board: L, neck: neck, s)
        let floor = upArea(m, z: -D)
        #expect(abs(floor.max.x - xEnd) < 1e-6)
        let region = NeckPocketToolpath.region(board: L, neck: neck, s)
        #expect(abs(floor.area - abs(Geometry2D.signedArea(region))) < 1e-6 * floor.area)
    }

    @Test func noDepthGivesTheBlank() {
        var s = NeckPocketSettings()
        s.manualDepth = true; s.depth = 0
        let body = oval(end: 70)
        let m = body.mesh(board: L, neck: neck, pocket: s)
        #expect(m.isWatertight)
        #expect(abs(m.volume - body.mesh().volume) < 1e-6 * m.volume)
        // Too deep is held short of cutting through.
        s.depth = 80
        let deep = body.mesh(board: L, neck: neck, pocket: s)
        #expect(deep.isWatertight)
        #expect(abs(upArea(deep, z: -(body.thickness - 0.5)).area) > 1000)
    }
}
