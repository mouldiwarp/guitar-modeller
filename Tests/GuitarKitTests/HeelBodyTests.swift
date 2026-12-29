import Testing
import Foundation
import simd
@testable import GuitarKit

/// The heel follows the body's neck-end edge when the project has a body.
@Suite struct HeelBodyTests {
    typealias P = SIMD2<Double>
    let board = FretboardLayout(FretboardParameters())
    var neck: NeckParameters { NeckParameters() }
    var shape: HeadstockShape {
        HeadstockLibrary.builtins(a: board.taperHalfWidth(at: board.xEnd), ledge: neck.nutLedge(fenderNut: board.params.fenderNut))[0]
    }
    var flatEnd: Double { NeckModel.heelFlatEnd(board: board, neck: neck) }

    /// A round body of radius r whose neck end (on the centre line) is at x = e.
    func roundBody(neckEnd e: Double, radius r: Double, count: Int = 120) -> BodyShape {
        let pts = (0..<count).map { i -> P in
            let a = 2 * Double.pi * Double(i) / Double(count)
            return P(e - r + r * cos(a), r * sin(a))
        }
        return BodyShape(name: "round", points: pts)
    }

    func ys(_ m: NeckModel) -> [Double] {
        let hw = m.carveHalfWidth(0)
        return stride(from: -hw, through: hw, by: hw / 10).map { $0 }
    }

    @Test func noBodyIsUnchanged() {
        let a = NeckModel(board: board, neck: neck, shape: shape)
        let b = NeckModel(board: board, neck: neck, shape: shape, body: nil)
        #expect(a.heelEdge == nil && b.heelEdge == nil)
        for x in stride(from: 0.0, through: 200, by: 1.5) {
            for y in ys(a) {
                #expect(a.depth(x, y) == b.depth(x, y))
                #expect(a.heelStart(y) == a.heelFlatEnd)
            }
        }
    }

    /// A straight body edge `clearance` short of the flat heel length gives the same neck as no body.
    @Test func straightEdgeAtTheFlatMatchesNoBody() {
        let e = flatEnd - neck.heelBodyClearance
        var pts: [P] = []
        for y in stride(from: -150.0, through: 150, by: 10) { pts.append(P(e, y)) }
        pts.append(P(e - 300, 150)); pts.append(P(e - 300, -150))
        let body = BodyShape(name: "square", points: pts)
        let a = NeckModel(board: board, neck: neck, shape: shape)
        let b = NeckModel(board: board, neck: neck, shape: shape, body: body)
        #expect(b.heelEdge != nil)
        for x in stride(from: 0.0, through: 200, by: 1.5) {
            for y in ys(a) { #expect(abs(a.depth(x, y) - b.depth(x, y)) < 1e-6, "x \(x) y \(y)") }
        }
    }

    @Test func heelFollowsACurvedNeckEnd() throws {
        let e = flatEnd, r = 60.0
        let body = roundBody(neckEnd: e, radius: r)
        let m = NeckModel(board: board, neck: neck, shape: shape, body: body)
        let full = neck.heelDepth - board.params.thickness
        func edge(_ y: Double) -> Double { e - r + (r * r - y * y).squareRoot() }
        let c = neck.heelBodyClearance
        #expect(edge(0) - edge(25) > 5)
        for y in [0.0, 25.0, -25.0] {
            #expect(abs(m.heelStart(y) - (edge(y) + c)) < 0.3, "y \(y): \(m.heelStart(y)) vs \(edge(y) + c)")
            // Full depth to just short of edge + clearance, falling after.
            #expect(abs(m.depth(edge(y) + c - 0.5, y) - full) < 1e-9, "y \(y)")
            #expect(m.depth(edge(y) + c + 10, y) < full - 0.1, "y \(y)")
        }
        // At the same x, still full on the centre line but already curving out at the side, where the body is shorter.
        let x = edge(25) + c + 3
        #expect(abs(m.depth(x, 0) - full) < 1e-9)
        #expect(m.depth(x, 25) < full - 0.05)
        // No steps across the neck (inside the shoulders, where the carve itself turns down fast).
        for x in stride(from: e - 10, through: e + 60, by: 2.0) {
            var last: Double?
            for y in stride(from: -20.0, through: 20, by: 0.25) {
                let d = m.depth(x, y)
                if let l = last { #expect(abs(d - l) < 0.5, "x \(x) y \(y)") }
                last = d
            }
        }
        var mm = m
        let mesh = try mm.mesh()
        #expect(mesh.isWatertight)
        #expect(!mm.warnings.contains { $0.contains("doesn't follow the body") })
    }

    @Test(arguments: [14, 16, 18]) func theBodySlidesToItsJoinFret(fret: Int) throws {
        var body = roundBody(neckEnd: 82, radius: 200)
        let before = body.points
        let d = try #require(body.slide(toJoinAt: fret, board: board))
        body.points = body.points.map { $0 + P(d, 0) }
        let x = try #require(body.joinX(board: board))
        #expect(abs(x - board.fretX(fret)) < 1e-6)
        #expect(abs(board.fret(at: x) - Double(fret)) < 1e-6)
        #expect(zip(before, body.points).allSatisfy { abs($1.x - $0.x - d) < 1e-9 && $1.y == $0.y })
        // The pocket and the heel follow it there.
        var n = neck; n.bodyJoinFret = fret
        #expect(abs(NeckPocketToolpath.length(board: board, neck: n, NeckPocketSettings(), body: body) - x) < 0.11)
        #expect(NeckModel(board: board, neck: n, shape: shape, body: body).heelEdge != nil)
    }

    @Test func farAwayBodyFallsBack() throws {
        // The body's neck end 400 mm past the heel: not plausible, so the heel ignores it.
        let body = roundBody(neckEnd: flatEnd + 400, radius: 200)
        var m = NeckModel(board: board, neck: neck, shape: shape, body: body)
        #expect(m.heelEdge == nil)
        #expect(m.heelStart(0) == m.heelFlatEnd)
        _ = try m.mesh()
        #expect(m.warnings.contains { $0.contains("doesn't follow the body") })
    }

    @Test func oldProjectsGetTheDefaultClearance() throws {
        var j = try JSONSerialization.jsonObject(with: ProjectFile().encoded()) as! [String: Any]
        var n = j["neck"] as! [String: Any]
        n.removeValue(forKey: "heelBodyClearance")
        n["heelTransition"] = 30.0
        j["neck"] = n
        let back = try ProjectFile.decode(JSONSerialization.data(withJSONObject: j))
        #expect(back.neck.heelBodyClearance == 5)
        #expect(back.neck.heelTransition == 30)
        var p = ProjectFile(); p.neck.heelBodyClearance = 7.5
        #expect(try ProjectFile.decode(p.encoded()).neck.heelBodyClearance == 7.5)
    }

    /// With a body the automatic pocket reaches the body's edge across its width (the furthest point), and the heel's
    /// full depth runs past it, so there's no "gap under the heel" warning. With no body it's the heel's flat, as before.
    @Test func autoPocketReachesTheBodyEdge() throws {
        let s = NeckPocketSettings()
        let body = roundBody(neckEnd: flatEnd - 10, radius: 60)
        #expect(NeckPocketToolpath.length(board: board, neck: neck, s) == flatEnd)
        let e = try #require(NeckPocketToolpath.bodyEdge(board: board, neck: neck, s, body: body))
        let len = NeckPocketToolpath.length(board: board, neck: neck, s, body: body)
        #expect(len >= e.far && len < e.far + 0.11)
        #expect(e.far > e.near + 1)   // the round end really is curved across the pocket
        #expect(!NeckPocketToolpath.warnings(board: board, neck: neck, s, body: body).contains { $0.contains("gap under it") })
        var manual = s; manual.manualLength = true; manual.length = e.far - 2
        #expect(NeckPocketToolpath.warnings(board: board, neck: neck, manual, body: body).contains { $0.contains("can't go in") })
        // A body far from the heel isn't used.
        #expect(NeckPocketToolpath.bodyEdge(board: board, neck: neck, s, body: roundBody(neckEnd: 600, radius: 60)) == nil)
    }
}
