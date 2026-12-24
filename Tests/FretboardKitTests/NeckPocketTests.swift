import Testing
import Foundation
import simd
@testable import FretboardKit

@Suite struct NeckPocketTests {
    let L = FretboardLayout(FretboardParameters())
    let neck = NeckParameters()

    @Test func autoDepthPutsTheBoardNineMillimetresAboveTheBody() {
        let s = NeckPocketSettings()
        let d = NeckPocketToolpath.depth(board: L, neck: neck, s)
        #expect(abs(d - (neck.heelDepth - 9)) < 1e-9)
        // With the neck in place, the board top (model z = thickness) is 9 mm over Z0.
        let off = NeckPocketToolpath.neckZOffset(board: L, neck: neck, s)
        #expect(abs(L.topZ(x: 0, y: 0) + off - 9) < 1e-9)
        // The heel bottom sits on the floor.
        #expect(abs(-(neck.heelDepth - L.params.thickness) + off - -d) < 1e-9)
        var m = s; m.manualDepth = true; m.depth = 20
        #expect(NeckPocketToolpath.depth(board: L, neck: neck, m) == 20)
    }

    @Test func wallIsTheOutlinePlusClearanceWithMatchingCorners() {
        let c = 0.05, r = 3.0, len = 75.0
        let pocket = NeckPocketToolpath.wall(L, offset: c, to: len)
        // Every point of the pocket wall is `c` outside the board outline.
        for p in pocket where p.x > 0.01 && p.x < len - 0.01 {
            let hw = L.outlineHalfWidth(at: p.x)
            #expect(abs(p.y) > hw)
        }
        #expect(abs(pocket.map(\.x).min()! - -c) < 1e-9)
        // The cutter centre stays r inside the wall all the way round, corners included.
        let centre = NeckPocketToolpath.wall(L, offset: c - r, to: len)
        for p in centre where p.x < len - 5 {
            var best = Double.infinity
            for i in 0..<(pocket.count - 1) { best = min(best, Geometry2D.segmentDistance(p, pocket[i], pocket[i + 1])) }
            #expect(abs(best - r) < 0.01)
        }
        // Clockwise: from the -Y open end round the heel.
        #expect(centre.first!.y < 0 && centre.last!.y > 0)
        #expect(Geometry2D.signedArea(centre + [SIMD2(len, centre.last!.y)]) < 0)
    }

    @Test func toolpathStaysInsideThePocketAndReachesTheFloor() throws {
        let s = NeckPocketSettings()
        let job = try #require(NeckPocketToolpath.generate(board: L, neck: neck, settings: s, cnc: CNCSettings()))
        let D = NeckPocketToolpath.depth(board: L, neck: neck, s)
        let len = NeckPocketToolpath.length(board: L, neck: neck, s)
        let r = s.bitDiameter / 2
        let xOpen = len + s.runout + r + 0.5
        let region = NeckPocketToolpath.wall(L, offset: s.fit - r + 0.001, to: xOpen + 1)
        let ring = region + [SIMD2(xOpen + 1, region.last!.y)]
        var prev = job.toolpath.start
        for m in job.toolpath.moves {
            if m.to.z < -1e-6 || prev.z < -1e-6 {
                // Below the surface: every point (and so every straight move, the region being convex) inside the pocket.
                #expect(Geometry2D.contains(ring, SIMD2(m.to.x, m.to.y)))
            }
            #expect(m.to.z >= -D - 1e-9)
            prev = m.to
        }
        let minZ = job.toolpath.moves.map(\.to.z).min()!
        #expect(abs(minZ - -D) < 1e-9)
        #expect(job.toolpath.moves.contains { $0.op == .pocketFinish && abs($0.to.z - -D) < 1e-9 })
        // The finish walls touch the outline + fit: the extreme finish point at the heel is x = r - c.
        let finX = job.toolpath.moves.filter { $0.op == .pocketFinish && $0.kind == .cut }.map(\.to.x).min()!
        #expect(abs(finX - (r - s.fit)) < 1e-6)
        // No move plunges straight down into uncut wood below the surface faster than the plunge feed.
        for m in job.toolpath.moves where m.kind == .cut { #expect(m.feed <= s.feed + 1e-9) }
        #expect(job.gcode.contains("BODY SURFACE"))
        #expect(job.toolpath.settings.zZero == .workpieceTop)
    }

    /// 0 = an exact fit; + makes the pocket larger and - smaller, by the same amount on every wall.
    @Test(arguments: [-0.3, -0.05, 0.0, 0.1, 0.4])
    func fitToleranceMovesTheFinishedWalls(fit: Double) throws {
        #expect(NeckPocketSettings().fit == 0)
        var s = NeckPocketSettings(); s.fit = fit
        let job = try #require(NeckPocketToolpath.generate(board: L, neck: neck, settings: s, cnc: CNCSettings()))
        let r = s.bitDiameter / 2
        let moves = job.toolpath.moves
        let fin = moves.filter { $0.op == .pocketFinish && $0.kind == .cut }
        // Heel wall: the cutter's edge at x = -fit.
        #expect(abs(fin.map(\.to.x).min()! - r - -fit) < 1e-6)
        // Side walls, at x = 40: the cutter's edge `fit` outside the neck's side.
        let x = 40.0, hw = L.taperHalfWidth(at: x)
        var side = 0.0
        for i in 1..<moves.count where moves[i].op == .pocketFinish && moves[i].kind == .cut {
            let a = moves[i - 1].to, b = moves[i].to
            guard (a.x - x) * (b.x - x) <= 0, abs(b.x - a.x) > 1e-9 else { continue }
            side = max(side, abs(a.y + (b.y - a.y) * (x - a.x) / (b.x - a.x)))
        }
        let s1 = sqrt(1 + L.slope * L.slope)
        #expect(abs(side + r * s1 - (hw + fit * s1)) < 1e-6)
        #expect(job.gcode.contains(String(format: "%@%.3f mm a side", fit < 0 ? "-" : "+", abs(fit))))
        // The roughing never touches the finished wall.
        let rough = job.toolpath.moves.filter { $0.op == .pocketClear && $0.to.z < -1e-6 }.map(\.to.x).min()!
        #expect(rough - r > -fit + s.finishAllowance - 1e-6)
    }

    @Test func rampsNeverDropFasterThanTheRampAngle() throws {
        let s = NeckPocketSettings()
        let job = try #require(NeckPocketToolpath.generate(board: L, neck: neck, settings: s, cnc: CNCSettings()))
        var prev = job.toolpath.start
        var deepest = 0.0
        for m in job.toolpath.moves {
            let d = m.to - prev
            let xy = (d.x * d.x + d.y * d.y).squareRoot()
            // Cutting into new depth (below anything cut before) only on a ramp.
            if m.kind == .cut && m.op == .pocketClear && m.to.z < deepest - 1e-6 && d.z < -1e-6 {
                #expect(xy > 0)
                #expect(-d.z / xy <= tan(s.rampAngle * .pi / 180) + 1e-6)
            }
            deepest = min(deepest, m.to.z)
            prev = m.to
        }
    }

    @Test func checksDepthBitAndLength() {
        var s = NeckPocketSettings()
        s.manualDepth = true; s.depth = 43
        #expect(!NeckPocketToolpath.validate(board: L, neck: neck, s).isEmpty)
        s = NeckPocketSettings(); s.bitDiameter = 12
        #expect(NeckPocketToolpath.warnings(board: L, neck: neck, s).contains { $0.contains("won't seat") })
        s = NeckPocketSettings(); s.manualLength = true; s.length = NeckModel.heelFlatEnd(board: L, neck: neck) + 10
        #expect(NeckPocketToolpath.warnings(board: L, neck: neck, s).contains { $0.contains("curves up") })
        s = NeckPocketSettings(); s.fluteLength = 15
        #expect(NeckPocketToolpath.warnings(board: L, neck: neck, s).contains { $0.contains("longer bit") })
        #expect(NeckPocketToolpath.warnings(board: L, neck: neck, NeckPocketSettings()).isEmpty)
    }

    @Test func blockIsTheBoxLessThePocket() {
        let s = NeckPocketSettings()
        let m = NeckPocketToolpath.blockMesh(board: L, neck: neck, s, margin: 30)
        let len = NeckPocketToolpath.length(board: L, neck: neck, s)
        let D = NeckPocketToolpath.depth(board: L, neck: neck, s)
        let b0 = m.boundsMin, b1 = m.boundsMax
        let box = (b1.x - b0.x) * (b1.y - b0.y) * s.blockThickness
        let w = NeckPocketToolpath.wall(L, offset: s.fit, to: len)
        let area = -Geometry2D.signedArea(w + [SIMD2(len, w.last!.y)])
        #expect(abs(m.volume - (box - area * D)) < 1)
        #expect(abs(b1.z) < 1e-9 && abs(b0.z + s.blockThickness) < 1e-9)
    }

    @Test func oldProjectsGetTheDefaultPocket() throws {
        let data = try JSONSerialization.data(withJSONObject: ["version": 1])
        #expect(try ProjectFile.decode(data).pocket == NeckPocketSettings())
    }
}
