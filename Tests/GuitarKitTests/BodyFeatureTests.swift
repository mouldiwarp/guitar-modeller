import Foundation
import Testing
import simd
@testable import GuitarKit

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

    @Test(arguments: Pickup.Kind.allCases) func pickupsStartAtTheirGaps(kind: Pickup.Kind) {
        let fit = 0.2, x0 = BridgeMarker.scaleX(layout)
        let b = Pickup.standard(.bridge, kind, board: layout, fit: fit), n = Pickup.standard(.neck, kind, board: layout, fit: fit)
        let m = Pickup.standard(.middle, kind, board: layout, fit: fit)
        // Measured on the outlines that are cut, slant and all.
        #expect(abs(b.ring(board: layout).map(\.x).min()! - x0 - 36.5) < 0.01)
        #expect(abs(-fit - n.ring(board: layout).map(\.x).max()! - 5) < 0.01)
        #expect(b.fromSaddle < m.fromSaddle && m.fromSaddle < n.fromSaddle)
        // The two distances and the cavity between them make up the whole way from the scale line to the pocket.
        for p in [b, m, n] {
            let xs = p.ring(board: layout).map(\.x)
            #expect(abs(p.fromScaleLine(board: layout) + p.toHeel(board: layout, fit: fit) + xs.max()! - xs.min()! - (-fit - x0)) < 1e-9)
            var q = p
            q.setFromScaleLine(60, board: layout); #expect(abs(q.fromScaleLine(board: layout) - 60) < 1e-9)
            q.setToHeel(12, board: layout, fit: fit); #expect(abs(q.toHeel(board: layout, fit: fit) - 12) < 1e-9)
        }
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

    @Test(arguments: [1.0, -1.0]) func theBellyLineFollowsItsHandles(bassSide: Double) throws {
        typealias P = SIMD2<Double>
        let ring = BodyGeometry.counterClockwise(shape.outline()), c = Carve.belly
        func at(_ c: Carve, _ g: Carve.Grip) throws -> P {
            try #require(c.grips(outline: ring, bassSide: bassSide).first { $0.grip == g }).at
        }
        func ends(_ c: Carve) -> (Double, Double) {
            let x = CarveField(c, outline: ring, bassSide: bassSide).centreX
            return (x - c.length / 2, x + c.length / 2)
        }
        // An end handle keeps under the pointer along the body, and the far end stays where it was.
        for (g, dx) in [(Carve.Grip.tail, -30.0), (.tail, 25), (.neck, 30), (.neck, -25)] {
            let n = c.dragged(g, by: P(dx, 0), outline: ring, bassSide: bassSide)
            #expect(abs(try at(n, g).x - at(c, g).x - dx) < 1e-6)
            #expect(abs(g == .tail ? ends(n).1 - ends(c).1 : ends(n).0 - ends(c).0) < 1e-6)
            #expect(n.width == c.width && n.depth == c.depth && n.scoop == c.scoop)
        }
        // The middle handle goes in and out with the pointer and changes only the reach.
        for dy in [-20.0, 15] {
            let n = c.dragged(.middle, by: P(40, dy * bassSide), outline: ring, bassSide: bassSide)
            #expect(abs(try at(n, .middle).y - at(c, .middle).y - dy * bassSide) < 0.6)
            #expect(n.position == c.position && n.length == c.length)
        }
        // The line goes with the pointer both ways and keeps its length.
        let m = c.dragged(.line, by: P(-20, -10 * bassSide), outline: ring, bassSide: bassSide)
        #expect(simd_distance(try at(m, .middle), try at(c, .middle) + P(-20, -10 * bassSide)) < 0.6)
        #expect(m.length == c.length)
        // Taking hold without moving changes nothing that can be seen.
        #expect(abs(c.dragged(.line, by: .zero, outline: ring, bassSide: bassSide).width - c.width) < 0.6)
    }

    @Test(arguments: [1.0, -1.0]) func theBellyCarveIgnoresTheCutaway(bassSide: Double) throws {
        // A long bass horn with a deep cutaway under it, reaching back to the neck pocket.
        var s = shape
        let points: [SIMD2<Double>] = [[95, 30], [70, 45], [62, 75], [90, 100], [150, 108], [175, 125], [140, 150], [60, 150], [-20, 130], [-90, 110], [-150, 118],
                    [-230, 160], [-320, 110], [-335, 0], [-320, -110], [-220, -165], [-120, -110], [-40, -150], [70, -120], [80, -40]]
        s.points = points.map { SIMD2($0.x, $0.y * bassSide) }
        s.belly = Carve(position: 0.5, length: 330, width: 90, depth: 17, scoop: 0.4)
        let ring = BodyGeometry.counterClockwise(s.outline()), f = try #require(s.carveFields(board: layout, outline: ring, bassSide: bassSide).back)
        // No wood goes beside the pocket, well inside the horn's own edge, and the line has no jumps in it.
        #expect(f.depth(at: SIMD2(45, 60 * bassSide)) == 0)
        let line = f.boundary()
        #expect(zip(line, line.dropFirst()).allSatisfy { abs($0.y - $1.y) < 12 })
        #expect(build(s, bassSide: bassSide).isWatertight)
    }

    @Test func theBellyHandlesStayWithinTheSliders() {
        let ring = BodyGeometry.counterClockwise(shape.outline())
        for g in [Carve.Grip.line, .tail, .neck, .middle] {
            for d in [SIMD2(900.0, 900.0), SIMD2(-900, -900), SIMD2(900, -900), SIMD2(-900, 900)] {
                let n = Carve.belly.dragged(g, by: d, outline: ring, bassSide: 1)
                #expect(Carve.lengths.contains(n.length) && Carve.widths.contains(n.width) && (0...1).contains(n.position))
                // Wherever it ends up, it can be taken hold of again.
                #expect(n.grips(outline: ring, bassSide: 1).count == 3)
                var s = shape
                s.belly = n
                #expect(build(s).isWatertight)
            }
        }
    }

    /// A body with a treble cutaway reaching back beside the neck pocket.
    func cutaway(_ bassSide: Double) -> BodyShape {
        let points: [SIMD2<Double>] = [[95, 0], [90, -32], [55, -45], [32, -72], [40, -100], [66, -125], [72, -145], [45, -160], [-20, -148],
                                       [-110, -110], [-220, -165], [-320, -110], [-335, 0], [-320, 110], [-220, 165], [-120, 110], [-40, 150], [70, 120], [92, 40]]
        var s = shape
        s.points = points.map { SIMD2($0.x, $0.y * bassSide) }
        return s
    }

    @Test(arguments: [1.0, -1.0]) func theAccessCarveScoopsTheTrebleCutaway(bassSide: Double) throws {
        var s = cutaway(bassSide)
        let ring = BodyGeometry.counterClockwise(s.outline()), plain = build(s, bassSide: bassSide)
        let edge = try #require(Cutaway(outline: ring, board: layout, fit: pocket.fit, bassSide: bassSide))
        // It starts at the pocket's wall and ends at the horn.
        let wall = NeckPocketToolpath.region(board: layout, neck: neck, pocket, body: s)
        #expect(abs(Geometry2D.ringDistance(wall, edge.points[0])) < 0.1)
        #expect(edge.points.last!.x > 70)
        var before = Double.infinity
        for scoop in [-1.0, 0, 1] {
            var c = AccessField.standard(edge)
            c.scoop = scoop
            s.access = c
            let f = AccessField(c, edge: edge, outline: ring), m = build(s, bassSide: bassSide)
            #expect(m.isWatertight)
            // The depth at the edge is the same for each, but it falls away sooner the higher the scoop.
            let cut = plain.volume - m.volume
            #expect(cut > 1000 && cut < before, "\(scoop): \(cut)")
            before = cut
            // As deep as asked at the middle of the edge, and only on the treble side, clear of the pocket.
            let low = m.vertices.filter { $0.z < -0.01 && $0.z > -14.5 && !Geometry2D.contains(wall, SIMD2($0.x, $0.y)) && Geometry2D.ringDistance(wall, SIMD2($0.x, $0.y)) > 0.1 }
            #expect(abs((low.map(\.z).min() ?? 0) + 14) < 0.3)
            #expect(low.allSatisfy { $0.y * bassSide < 0 })
            // The pocket keeps its shape: the top of its walls is untouched and its floor is all there.
            let rim = m.vertices.filter { $0.z > -14.5 && $0.x < 60 && Geometry2D.ringDistance(wall, SIMD2($0.x, $0.y)) < 1e-3 }
            #expect(rim.count > 20 && rim.allSatisfy { $0.z > -0.05 })
            // The scoop ends on a line of mesh corners, not a ragged one.
            let mid = f.boundary().dropFirst(4).dropLast(4)
            let close = mid.map { q in m.vertices.filter { $0.z > -0.3 && $0.z < 1e-6 }.map { simd_distance(SIMD2($0.x, $0.y), q) }.min() ?? 99 }
            #expect(close.max()! < 1.6, "\(close.max()!)")
            // The ends are on the body's edge, and the depth eases away to them without a step.
            let line = f.boundary()
            for p in [line.first!, line.last!] { #expect(Geometry2D.ringDistance(ring, p) < 0.01) }
            #expect(f.depth(at: edge.point(at: 2)) < 1 && f.depth(at: edge.point(at: c.length - 2)) < 1)
        }
    }

    /// The most the line turns between neighbouring pieces of it, in degrees, and the longest run with hardly any turn.
    func bends(_ line: [SIMD2<Double>]) -> (sharpest: Double, straight: Double) {
        var sharpest = 0.0, run = 0.0, straight = 0.0
        for i in 1..<(line.count - 1) {
            let a = line[i] - line[i - 1], b = line[i + 1] - line[i]
            let turn = abs(atan2(a.x * b.y - a.y * b.x, simd_dot(a, b))) * 180 / .pi
            sharpest = max(sharpest, turn)
            run = turn / simd_length(b) < 0.15 ? run + simd_length(b) : 0
            straight = max(straight, run)
        }
        return (sharpest, straight)
    }

    @Test(arguments: [1.0, -1.0]) func theAccessLineIsAlwaysOneSmoothCurve(bassSide: Double) throws {
        let ring = BodyGeometry.counterClockwise(cutaway(bassSide).outline())
        let edge = try #require(Cutaway(outline: ring, board: layout, bassSide: bassSide))
        for width in [10.0, 25, 45, 80] {
            for round in [-1.0, 0, 1] {
                for peak in [0.3, 0.5, 0.7] {
                    var c = AccessField.standard(edge)
                    c.width = width; c.round = round; c.peak = peak
                    let f = AccessField(c, edge: edge, outline: ring), line = f.boundary(), b = bends(line)
                    #expect(b.sharpest < 25, "\(width) \(round) \(peak): \(b)")
                    let long = zip(line, line.dropFirst()).reduce(0) { $0 + simd_distance($1.0, $1.1) }
                    // Beside the pocket it follows the wall, which is straight; away from it, it always bends.
                    let free = bends(line.filter { $0.x < 0 || abs($0.y) - layout.taperHalfWidth(at: $0.x) > 6 }).straight
                    #expect(free < long * (round < 0 ? 0.35 : 0.2), "\(width) \(round) \(peak): \(free), \(b) of \(long)")
                    // However it is bent it is in the wood, and never in the pocket.
                    #expect(line.dropFirst().dropLast().allSatisfy { Geometry2D.contains(ring, $0) && ($0.x < 0 || abs($0.y) - layout.taperHalfWidth(at: $0.x) > -0.06) })
                }
            }
        }
    }

    @Test(arguments: [1.0, -1.0]) func theAccessCarveFollowsItsHandles(bassSide: Double) throws {
        typealias P = SIMD2<Double>
        let ring = BodyGeometry.counterClockwise(cutaway(bassSide).outline())
        let edge = try #require(Cutaway(outline: ring, board: layout, bassSide: bassSide))
        var c = Carve(position: 0.5, length: edge.length * 0.7, width: 15, depth: 12, scoop: 0.3)
        c.round = 0
        let f = AccessField(c, edge: edge, outline: ring)
        func at(_ c: Carve, _ g: Carve.Grip) throws -> P { try #require(AccessField(c, edge: edge, outline: ring).grips.first { $0.grip == g }).at }
        // The middle handle goes where it is dragged, inward or sideways, and the ends stay put.
        for d in [P(-6, 0), P(-3, -8 * bassSide), P(-3, 6 * bassSide), P(4, 0)] {
            let n = f.dragged(.middle, by: d)
            #expect(try simd_distance(at(n, .middle), at(c, .middle) + d) < 1.5, "\(d)")
            #expect(try simd_distance(at(n, .tail), at(c, .tail)) < 1e-6 && simd_distance(at(n, .neck), at(c, .neck)) < 1e-6)
        }
        // An end handle slides along the body's edge; the other end and the middle stay put.
        for (g, other, s) in [(Carve.Grip.tail, Carve.Grip.neck, 4.0), (.neck, .tail, edge.length - 6)] {
            let target = edge.point(at: s), n = f.dragged(g, by: target - (try at(c, g)))
            #expect(try simd_distance(at(n, g), target) < 0.01)
            #expect(try simd_distance(at(n, other), at(c, other)) < 1e-6)
            #expect(try simd_distance(at(n, .middle), at(c, .middle)) < 0.5)
        }
        // The arms make it rounder or more pointed without moving the handles; rounder takes in more of the body.
        let out = simd_normalize(try at(c, .neckArm) - at(c, .middle)) * 6
        let round = f.dragged(.neckArm, by: out), point = f.dragged(.tailArm, by: out)
        #expect(round.roundness > 0.2 && point.roundness < -0.2)
        func area(_ c: Carve) -> Double {
            let g = AccessField(c, edge: edge, outline: ring), b = Geometry2D.bounds([ring])
            var n = 0.0
            for x in stride(from: b.min.x, to: b.max.x, by: 1.5) { for y in stride(from: b.min.y, to: b.max.y, by: 1.5) where g.depth(at: P(x, y)) > 0 { n += 1 } }
            return n
        }
        #expect(area(round) > area(c) * 1.05 && area(point) < area(c) * 0.95)
        for n in [round, point] { #expect(try simd_distance(at(n, .middle), at(c, .middle)) < 1e-6) }
        // The line moves it all along the edge at the same length.
        let moved = f.dragged(.line, by: P(0, -8 * bassSide))
        #expect(moved.position > c.position + 0.02 && abs(moved.length - c.length) < 1e-9)
        // However far a grip goes it stays in range, on the edge, and can still be cut and taken hold of.
        for g in [Carve.Grip.line, .tail, .neck, .middle, .tailArm, .neckArm] {
            for d in [P(400, 400), P(-400, -400), P(400, -400), P(-400, 400)] {
                let n = f.dragged(g, by: d)
                #expect(n.length >= 19.99 && n.length <= edge.length + 1e-6 && Carve.accessWidths.contains(n.width) && (0...1).contains(n.position))
                #expect(AccessField(n, edge: edge, outline: ring).grips.count == 5)
                var s = cutaway(bassSide)
                s.access = n
                #expect(build(s, bassSide: bassSide).isWatertight)
            }
        }
    }

    @Test func carvesSavedWithoutACurveStillOpen() throws {
        let old = #"{"position":0.42,"length":82.8,"width":25,"depth":14,"scoop":0.3}"#
        let c = try JSONDecoder().decode(Carve.self, from: Data(old.utf8))
        #expect(c.peak == nil && c.lean == 0.5 && c.roundness == 0 && c.width == 25)
    }

    @Test func allTheCarvesTogetherAreWatertightAndABodyWithoutACutawayIsLeftAlone() {
        var s = cutaway(1)
        s.forearm = Bevel(position: 0.45, inset: 150, angle: 35, depth: 12); s.belly = .belly
        s.access = Carve(position: 0.5, length: 200, width: 60, depth: 25, scoop: -0.5)
        s[.neck] = .standard(.neck, .humbucker, board: layout)
        #expect(build(s).isWatertight)
        #expect(s.build(board: layout, neck: neck, pocket: pocket, bassSide: 1).warnings.allSatisfy { !$0.contains("could not") })
        #expect(s.planLines(board: layout, bassSide: 1).contains { $0.layer == "ACCESS_CARVE" })
        var plain = shape
        plain.access = AccessField.standard(nil)
        let b = plain.build(board: layout, neck: neck, pocket: pocket, bassSide: 1)
        #expect(b.warnings.contains { $0.contains("no treble cutaway") })
        #expect(abs(b.mesh.volume - build(shape).volume) < 1)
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
        s.forearm = .forearm; s.belly = .belly; s.access = AccessField.standard(nil)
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
