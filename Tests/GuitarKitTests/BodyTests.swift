import Testing
import Foundation
import simd
@testable import GuitarKit

/// A synthetic photo: an elliptical body (330 × 250 mm) with a 56 mm neck strip running off toward +X and a
/// rectangular cutaway notch on the treble side, photographed rotated and scaled.
private struct SyntheticPhoto {
    typealias P = SIMD2<Double>
    static let xLastFret = 40.0
    static let boardWidth = 56.0
    static let centre = P(-140, 0), semi = P(165, 125)
    static let notchCorner = P(-40, -70)     // the cutaway's inner corner (treble side, -Y)

    let pxPerMM: Double
    let mirrored: Bool
    let angle: Double
    let w: Int, h: Int
    let origin: P
    var rgba: [UInt8] = []

    /// Body mm → image pixels.
    func image(_ b: P) -> P {
        let s = P(b.x * pxPerMM, (mirrored ? b.y : -b.y) * pxPerMM)
        let c = cos(angle), sn = sin(angle)
        return P(c * s.x - sn * s.y, sn * s.x + c * s.y) + origin
    }
    func body(_ p: P) -> P {
        let q = p - origin
        let c = cos(angle), sn = sin(angle)
        let s = P(c * q.x + sn * q.y, -sn * q.x + c * q.y) / pxPerMM
        return P(s.x, mirrored ? s.y : -s.y)
    }
    static func inside(_ b: P) -> Bool {
        let d = (b - centre) / semi
        let inEllipse = simd_length_squared(d) <= 1
        let inNotch = b.x > notchCorner.x && b.y < notchCorner.y
        let inNeck = abs(b.y) <= boardWidth / 2 && b.x >= -60 && b.x <= 130
        return (inEllipse && !inNotch) || inNeck
    }

    init(pxPerMM: Double = 3, angle: Double = 20 * .pi / 180, mirrored: Bool = false) {
        self.pxPerMM = pxPerMM; self.angle = angle; self.mirrored = mirrored
        // Size the picture round the body + neck with a margin.
        let corners = [P(-320, -140), P(-320, 140), P(140, -140), P(140, 140)]
        func rot(_ b: P) -> P {
            let s = P(b.x * pxPerMM, (mirrored ? b.y : -b.y) * pxPerMM)
            return P(cos(angle) * s.x - sin(angle) * s.y, sin(angle) * s.x + cos(angle) * s.y)
        }
        let r = corners.map(rot)
        let lo = r.reduce(P(repeating: .infinity)) { simd_min($0, $1) }
        let hi = r.reduce(P(repeating: -.infinity)) { simd_max($0, $1) }
        origin = -lo + P(20, 20)
        w = Int(hi.x - lo.x) + 40; h = Int(hi.y - lo.y) + 40
        var px = [UInt8](repeating: 255, count: w * h * 4)   // white background
        for j in 0..<h {
            for i in 0..<w {
                let b = body(P(Double(i) + 0.5, Double(j) + 0.5))
                guard SyntheticPhoto.inside(b) else { continue }
                let k = (j * w + i) * 4
                // Brownish wood with a little grain noise.
                let n = UInt8((i &* 7 &+ j &* 13) % 9)
                px[k] = 140 &+ n; px[k + 1] = 82 &+ n; px[k + 2] = 40 &+ n; px[k + 3] = 255
            }
        }
        rgba = px
    }

    var reference: BodyTrace.Reference {
        BodyTrace.Reference(bassEdge: image(P(Self.xLastFret, Self.boardWidth / 2 * BodyTrace.bassSideY)),
                            trebleEdge: image(P(Self.xLastFret, -Self.boardWidth / 2 * BodyTrace.bassSideY)),
                            centreLinePoint: image(P(-150, 0)))
    }
    var seed: SIMD2<Int> { let s = image(P(-150, 0)); return SIMD2(Int(s.x), Int(s.y)) }
}

@Suite struct BodyTests {

    /// A body of two very different colours on a plain grey background: growing from the body click stops at the
    /// colour change, but finding the background takes in the whole body.
    @Test func backgroundFindsAMulticolouredBody() {
        let w = 120, h = 80
        var px = [UInt8](repeating: 0, count: w * h * 4)
        for j in 0..<h {
            for i in 0..<w {
                let k = (j * w + i) * 4
                var c: (UInt8, UInt8, UInt8) = (200, 200, 205)          // background
                if i >= 20, i < 100, j >= 15, j < 65 { c = i < 60 ? (180, 30, 20) : (20, 30, 160) }   // red / blue body
                px[k] = c.0; px[k + 1] = c.1; px[k + 2] = c.2; px[k + 3] = 255
            }
        }
        #expect(BodyTrace.borderColour(rgba: px, width: w, height: h) == SIMD3(200, 200, 205))
        let seed = SIMD2(30, 40)
        let fromBody = BodyTrace.floodMask(rgba: px, width: w, height: h, seed: seed, tolerance: 0.15)
        let fromBack = BodyTrace.backgroundMask(rgba: px, width: w, height: h, seed: seed, tolerance: 0.15)
        let count = { (m: [Bool]) in m.reduce(0) { $0 + ($1 ? 1 : 0) } }
        #expect(abs(count(fromBody) - 40 * 50) < 200)
        #expect(abs(count(fromBack) - 80 * 50) < 200)
        #expect(fromBack[40 * w + 90])                  // the blue half
        #expect(!fromBack[5 * w + 5])                   // the background
    }

    /// A click on the background takes its colour as the background's, and the whole body is still found.
    @Test func backgroundClickOnBackground() {
        let w = 100, h = 60
        var px = [UInt8](repeating: 250, count: w * h * 4)
        for j in 10..<50 { for i in 10..<50 { let k = (j * w + i) * 4; px[k] = 40; px[k + 1] = 90; px[k + 2] = 40 } }
        let m = BodyTrace.backgroundMask(rgba: px, width: w, height: h, seed: SIMD2(80, 30), tolerance: 0.1)
        #expect(m[30 * w + 30])
        #expect(!m[30 * w + 80])
        let c = BodyTrace.bodyCentre(mask: m, width: w, height: h)!
        #expect(abs(c.x - 29.5) < 1 && abs(c.y - 29.5) < 1)
    }

    /// A neck end with a V notch on the centre line: the edge across the pocket reaches past the centre line's.
    @Test func edgeAcrossThePocketFindsTheFurthestPoint() {
        let ring: [SIMD2<Double>] = [P(-300, -150), P(90, -150), P(90, -10), P(77, 0), P(90, 10), P(90, 150), P(-300, 150)]
        #expect(BodyGeometry.centreLineCrossings(ring).max()! == 77)
        let e = BodyGeometry.edgeAcross(ring, halfWidth: 28)!
        #expect(abs(e.near - 77) < 0.5)
        #expect(abs(e.far - 90) < 1e-9)
        #expect(BodyGeometry.edgeAcross(ring, halfWidth: 200) == nil)
    }

    /// A second object not touching the body is dropped once the body is clicked.
    @Test func backgroundKeepsOnlyTheClickedRegion() {
        let w = 100, h = 60
        var px = [UInt8](repeating: 255, count: w * h * 4)
        for j in 10..<50 { for i in 10..<50 { let k = (j * w + i) * 4; px[k] = 40; px[k + 1] = 90; px[k + 2] = 40 } }
        for j in 20..<30 { for i in 70..<80 { let k = (j * w + i) * 4; px[k] = 10; px[k + 1] = 10; px[k + 2] = 10 } }
        let m = BodyTrace.backgroundMask(rgba: px, width: w, height: h, seed: SIMD2(30, 30), tolerance: 0.1)
        #expect(m[30 * w + 30])
        #expect(!m[25 * w + 75])
    }

    typealias P = SIMD2<Double>

    @Test func bassSideIsPlusYOnTheDefaultNeck() {
        // String 6 (low E) on the bass side; the default right-handed board has treble at -Y.
        #expect(BodyTrace.bassSideY == 1)
        #expect(BodyTrace.bassSign(trebleOnPlusY: false) == 1)
        #expect(BodyTrace.bassSign(trebleOnPlusY: true) == -1)
        let off = StringSpacing().offsets(span: 50)
        #expect(off.first! < 0 && off.last! > 0)   // string 1 (high E, treble) at -Y, string 6 (bass) at +Y
    }

    @Test(arguments: [false, true])
    func placementMapsTheClicksIntoBodyCoordinates(mirrored: Bool) throws {
        let photo = SyntheticPhoto(mirrored: mirrored)
        let pl = try BodyTrace.placement(photo.reference, boardWidth: SyntheticPhoto.boardWidth,
                                         xLastFret: SyntheticPhoto.xLastFret)
        #expect(abs(pl.mmPerPixel - 1 / photo.pxPerMM) < 1e-6)
        for b in [P(40, 28), P(40, -28), P(-150, 0), P(-300, 100), P(0, -120), P(100, 10)] {
            #expect(simd_distance(pl.toBody(photo.image(b)), b) < 0.5)
            #expect(simd_distance(pl.toImage(b), photo.image(b)) < 1e-6)
        }
    }

    /// A known distance sets the scale whatever width the board is said to be, and the last fret stays put.
    @Test func aKnownDistanceSetsTheScale() throws {
        let photo = SyntheticPhoto()
        let pl = try BodyTrace.placement(photo.reference, boardWidth: 62, xLastFret: SyntheticPhoto.xLastFret, bassSide: 1,
                                         mmPerPixel: 1 / photo.pxPerMM)
        let a = SIMD2<Double>(-150, 26.4), b = SIMD2<Double>(-150, -26.4)
        #expect(abs(simd_length(pl.toBody(photo.image(a)) - pl.toBody(photo.image(b))) - 52.8) < 1e-6)
        #expect(abs(pl.boardWidth(photo.reference) - SyntheticPhoto.boardWidth) < 0.5)
        let mid = pl.toBody((photo.reference.bassEdge + photo.reference.trebleEdge) / 2)
        #expect(simd_length(mid - SIMD2(SyntheticPhoto.xLastFret, 0)) < 1e-6)
        // An outline traced at the wrong scale, scaled about the last fret, lands where the new placement puts it.
        let wrong = try BodyTrace.placement(photo.reference, boardWidth: 62, xLastFret: SyntheticPhoto.xLastFret)
        let p = photo.image(a)
        let moved = BodyGeometry.scaled([wrong.toBody(p)], by: pl.mmPerPixel / wrong.mmPerPixel, about: SIMD2(SyntheticPhoto.xLastFret, 0))[0]
        #expect(simd_length(moved - pl.toBody(p)) < 1e-6)
    }

    @Test func measuredLinesSnapSquare() {
        typealias P = SIMD2<Double>
        let o = P(5, 5)
        func at(_ deg: Double) -> P { o + P(cos(deg * .pi / 180), sin(deg * .pi / 180)) * 100 }
        for a in [9.0, -9, 171, 189] {
            #expect(BodyGeometry.squareness(o, BodyGeometry.snapped(at(a), to: o)) == .horizontal)
        }
        for a in [81.0, 99, -81, -99] {
            #expect(BodyGeometry.squareness(o, BodyGeometry.snapped(at(a), to: o)) == .vertical)
        }
        for a in [11.0, 45, 79, 101, -11] {
            #expect(BodyGeometry.snapped(at(a), to: o) == at(a))
            #expect(BodyGeometry.squareness(o, at(a)) == .angled)
        }
        #expect(BodyGeometry.snapped(o, to: o) == o)
    }

    @Test func placementRejectsBadClicks() {
        let r = BodyTrace.Reference(bassEdge: P(100, 100), trebleEdge: P(101, 100), centreLinePoint: P(100, 400))
        #expect(throws: BodyTrace.TraceError.badReference) {
            try BodyTrace.placement(r, boardWidth: 56, xLastFret: 40)
        }
        let r2 = BodyTrace.Reference(bassEdge: P(100, 100), trebleEdge: P(200, 100), centreLinePoint: P(150, 102))
        // Edges well apart but the centre point right beside them: blame the centre point, not the edges.
        #expect(throws: BodyTrace.TraceError.centreTooClose) {
            try BodyTrace.placement(r2, boardWidth: 56, xLastFret: 40)
        }
    }

    private func trace(_ photo: SyntheticPhoto, count: Int = 48) throws -> [P] {
        let pl = try BodyTrace.placement(photo.reference, boardWidth: SyntheticPhoto.boardWidth,
                                         xLastFret: SyntheticPhoto.xLastFret)
        let mask = BodyTrace.floodMask(rgba: photo.rgba, width: photo.w, height: photo.h, seed: photo.seed, tolerance: 0.15)
        return try BodyTrace.outline(mask: mask, width: photo.w, height: photo.h, placement: pl,
                                     neckHalfWidth: SyntheticPhoto.boardWidth / 2, controlPoints: count)
    }

    @Test(arguments: [false, true])
    func tracesTheBodyToSizeAndCutsTheNeckOff(mirrored: Bool) throws {
        let photo = SyntheticPhoto(mirrored: mirrored)
        let cps = try trace(photo)
        #expect(cps.count >= 40 && cps.count <= 48)
        #expect(Geometry2D.signedArea(cps) > 0)
        let shape = BodyShape(name: "Test", points: cps)
        let b = shape.bounds
        // Tail at x = -305; the neck cut where the ellipse is wider than the neck plus margin (about x = 19.8).
        #expect(abs(b.min.x - -305) < 1.5)
        #expect(b.max.x < 22 && b.max.x > 17)
        #expect(abs(b.max.y - 125) < 1.5)
        // The treble side is the notched one: still -125 at the bottom of the ellipse, left of the notch.
        #expect(abs(b.min.y - -125) < 1.5)
        // The bass side is +Y, so the cutaway (treble) is on -Y: no material past the notch corner there.
        let outline = shape.outline()
        #expect(!Geometry2D.contains(outline, P(-20, -80)))
        #expect(Geometry2D.contains(outline, P(-20, 80)))
        // The neck end is square: the centre line crosses it at the cut.
        #expect(abs((shape.neckEdgeX ?? .nan) - b.max.x) < 1.0)
    }

    @Test func controlPointsKeepTheCutawayCorner() throws {
        let cps = try trace(SyntheticPhoto())
        let outline = BodyShape(name: "Test", points: cps).outline()
        let c = SyntheticPhoto.notchCorner
        let d = (0..<outline.count).map {
            Geometry2D.segmentDistance(c, outline[$0], outline[($0 + 1) % outline.count])
        }.min()!
        #expect(d < 1.0)
    }

    @Test func noNeckInThePictureLeavesTheOutlineAlone() throws {
        // A plain ellipse: neckCut must not chop anything.
        let ring = (0..<360).map { i -> P in
            let a = Double(i) * .pi / 180
            return P(-140 + 165 * cos(a), 125 * sin(a))
        }
        #expect(BodyTrace.neckCut(ring, neckHalfWidth: 28) == nil)
    }

    @Test func smoothClosedPassesThroughItsPoints() {
        let sq = [P(0, 0), P(100, 0), P(100, 50), P(0, 50)]
        let c = BodyGeometry.smoothClosed(sq, perSpan: 8)
        #expect(c.count == 32)
        for (i, p) in sq.enumerated() { #expect(simd_distance(c[i * 8], p) < 1e-9) }
        #expect(BodyGeometry.centreLineCrossings(sq.map { $0 - P(0, 25) }).sorted() == [0, 100])
    }

    @Test func extrudedBodyIsWatertightWithTheRightVolume() throws {
        let cps = try trace(SyntheticPhoto())
        let shape = BodyShape(name: "Test", points: cps, thickness: 45)
        let m = shape.mesh()
        #expect(m.isWatertight)
        let area = abs(Geometry2D.signedArea(shape.outline()))
        #expect(abs(m.volume - area * 45) / (area * 45) < 0.005)
        #expect(abs(m.boundsMax.z - 0) < 1e-9 && abs(m.boundsMin.z - -45) < 1e-9)
        #expect(!STLWriter.binary(m).isEmpty)
    }

    @Test func svgAndDxfComeBackAtFullSize() throws {
        let cps = try trace(SyntheticPhoto())
        let outline = BodyShape(name: "Test & <Co>", points: cps).outline()
        let b = Geometry2D.bounds([outline])

        let svg = ProfileTrace.parseSVG(BodyGeometry.svg(outline, name: "Test & <Co>"))
        let sl = try #require(svg.lines.max { $0.count < $1.count }).map { $0 * svg.mmPerUnit }
        let sb = Geometry2D.bounds([sl])
        #expect(abs((sb.max.x - sb.min.x) - (b.max.x - b.min.x)) < 0.01)
        #expect(abs((sb.max.y - sb.min.y) - (b.max.y - b.min.y)) < 0.01)

        let dxf = ProfileTrace.parseDXF(BodyGeometry.dxf(outline))
        let dl = try #require(dxf.max { $0.count < $1.count })
        let db = Geometry2D.bounds([dl])
        #expect(simd_distance(db.min, b.min) < 0.01 && simd_distance(db.max, b.max) < 0.01)
    }

    @Test func insertionIndexPicksTheNearestSpan() {
        let sq = [P(0, 0), P(100, 0), P(100, 100), P(0, 100)]
        #expect(BodyGeometry.insertionIndex(sq, near: P(50, -3)) == 0)
        #expect(BodyGeometry.insertionIndex(sq, near: P(103, 50)) == 1)
        #expect(BodyGeometry.insertionIndex(sq, near: P(50, 104)) == 2)
        #expect(BodyGeometry.insertionIndex(sq, near: P(-2, 50)) == 3)
    }

    @Test func oldProjectsHaveNoBodyAndBodiesRoundTrip() throws {
        var obj = try JSONSerialization.jsonObject(with: ProjectFile().encoded()) as! [String: Any]
        obj.removeValue(forKey: "body")
        let old = try ProjectFile.decode(JSONSerialization.data(withJSONObject: obj))
        #expect(old.body.shape == nil)
        #expect(old.body.showNeck)

        var p = ProjectFile()
        p.body.shape = BodyShape(name: "GM1", inspiredBy: "an offset", points: [P(0, 0), P(-300, -120), P(-300, 120)])
        p.body.showNeck = false
        let back = try ProjectFile.decode(p.encoded())
        #expect(back.body == p.body)
        #expect(back.body.shape?.displayName == "GM1 (Inspired by an offset)")
    }
}
