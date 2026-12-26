import Foundation
import simd

/// A bolt-on neck pocket cut into the body: its own job on its own stock.
///
/// Work origin: Z0 = the body surface, Y0 = the guitar's centre line, X0 = where the heel end of the fretboard sits
/// (ignoring the spoke-wheel cutout), +X toward the neck. The pocket is the neck's plan outline (the board's outline
/// with its rounded heel corners) moved out by `fit` on every side (0 = an exact fit; negative = smaller), open at the body edge (`length` from X0), and
/// cut with a flat end mill whose radius is under the corner radius, so the corners match the neck's.
public struct NeckPocketSettings: Equatable, Codable, Sendable {
    /// Height of the fretboard's top (on the centre line, at the heel) above the body surface; sets the automatic depth.
    public var boardAbove = 9.0
    /// Uses `depth` instead of the depth from `boardAbove`.
    public var manualDepth = false
    public var depth = 23.0
    /// Fit tolerance per side: 0 cuts the walls exactly on the neck's outline. + makes the pocket larger, - smaller,
    /// to calibrate for the machine and bit (a bit that deflects or cuts undersize leaves the pocket tight).
    public var fit = 0.0
    /// Uses `length` instead of the heel's flat (where the heel starts to curve up).
    public var manualLength = false
    /// X0 to the body edge, along the centre line.
    public var length = 75.0
    /// How far past the body edge the passes run, so the pocket is fully open there.
    public var runout = 6.0
    /// The block shown in the view (and the stock thickness assumed for the floor check).
    public var blockThickness = 45.0
    public var bitDiameter = 6.0
    public var flutes = 2
    /// Cutting length of the bit: it has to reach the floor.
    public var fluteLength = 25.0
    public var depthPerPass = 3.0
    /// Fraction of the bit diameter between raster lines.
    public var stepover = 0.45
    /// Wood the roughing leaves on the walls for the finishing passes to take off. Not a fit setting: the walls end
    /// up at `fit` whatever this is. Fixed, not shown in the app.
    public var finishAllowance = 0.25
    /// Ramp angle of the entry into each level.
    public var rampAngle = 4.0
    /// A last contour at full depth, with no material left, to take out the bit's deflection (looser fit).
    public var springPass = false
    public var feed = 1500.0
    public var finishFeed = 1000.0
    public var plungeFeed = 400.0
    /// 0 = the board cutter's speed.
    public var spindleRPM = 0
    public init() {}
}

public struct NeckPocketJob: Sendable {
    public var toolpath: Toolpath
    public var header: [String]
    public var gcode: String { GCodeWriter.write(toolpath, header: header) }
}

public enum NeckPocketToolpath {
    public typealias P = SIMD2<Double>

    /// Pocket depth: from the setting, or so the board top sits `boardAbove` over the body.
    public static func depth(board L: FretboardLayout, neck: NeckParameters, _ s: NeckPocketSettings) -> Double {
        s.manualDepth ? s.depth : autoDepth(board: L, neck: neck, s)
    }

    /// Heel bottom to the top of the board on the centre line, less `boardAbove`.
    public static func autoDepth(board L: FretboardLayout, neck: NeckParameters, _ s: NeckPocketSettings) -> Double {
        heelHeight(board: L, neck: neck) - s.boardAbove
    }

    /// The heel bottom to the board top, at the heel end on the centre line (the thickest point).
    public static func heelHeight(board L: FretboardLayout, neck: NeckParameters) -> Double {
        L.topZ(x: 0, y: 0) + (neck.heelDepth - L.params.thickness)
    }

    /// X0 to the body edge. Automatic: the body's edge across the pocket's width when there is a body (so the pocket
    /// always reaches out of the body), otherwise the end of the heel's flat.
    public static func length(board L: FretboardLayout, neck: NeckParameters, _ s: NeckPocketSettings, body: BodyShape? = nil) -> Double {
        if s.manualLength { return s.length }
        if let e = bodyEdge(board: L, neck: neck, s, body: body) { return (e.far * 10).rounded(.up) / 10 }
        return NeckModel.heelFlatEnd(board: L, neck: neck)
    }

    /// The body's neck-end edge across the pocket (its half width at the centre-line edge plus `fit`): the nearest and
    /// furthest X along lines across it. nil with no body, or one that doesn't reach across the pocket near the heel.
    public static func bodyEdge(board L: FretboardLayout, neck: NeckParameters, _ s: NeckPocketSettings, body: BodyShape?) -> (near: Double, far: Double)? {
        guard let body, let centre = body.neckEdgeX else { return nil }
        guard let e = body.neckEdge(halfWidth: L.taperHalfWidth(at: centre) + s.fit) else { return nil }
        let flat = NeckModel.heelFlatEnd(board: L, neck: neck)
        guard e.far > L.cornerRadius + s.bitDiameter + 5, e.far < flat + 80 else { return nil }
        return e
    }

    /// Model Z of the neck and board (board bottom at 0) to body Z (surface at 0) with the neck in the pocket.
    public static func neckZOffset(board L: FretboardLayout, neck: NeckParameters, _ s: NeckPocketSettings) -> Double {
        (neck.heelDepth - L.params.thickness) - depth(board: L, neck: neck, s)
    }

    public static func validate(board L: FretboardLayout, neck: NeckParameters, _ s: NeckPocketSettings, body: BodyShape? = nil) -> [String] {
        var e: [String] = []
        if s.bitDiameter <= 0 || s.depthPerPass <= 0 || s.feed <= 0 || s.finishFeed <= 0 || s.plungeFeed <= 0 || s.flutes <= 0
            || s.blockThickness <= 0 || s.fluteLength <= 0 || s.rampAngle <= 0 {
            e.append("Neck pocket settings must be positive.")
        }
        if s.finishAllowance < 0 || s.runout < 0 { e.append("The finish allowance and run-out cannot be negative.") }
        if !(-1...1).contains(s.fit) { e.append("The fit tolerance must be between -1 and +1 mm a side.") }
        if !(0.1...0.9).contains(s.stepover) { e.append("Pocket stepover must be between 10% and 90%.") }
        guard e.isEmpty else { return e }
        let d = depth(board: L, neck: neck, s)
        if d <= 0.5 { e.append("The pocket is too shallow: the board would sit above the heel. Lower the board height or set a depth.") }
        if d > s.blockThickness - 3 { e.append(String(format: "The pocket is %.1f mm deep, leaving less than 3 mm of the %.0f mm body under it.", d, s.blockThickness)) }
        let len = length(board: L, neck: neck, s, body: body)
        if len < L.cornerRadius + s.bitDiameter + 5 { e.append("The pocket is too short.") }
        if 2 * (L.taperHalfWidth(at: len) + s.fit) < s.bitDiameter + 2 * s.finishAllowance + 1 {
            e.append("The pocket is too narrow for the bit.")
        }
        return e
    }

    public static func warnings(board L: FretboardLayout, neck: NeckParameters, _ s: NeckPocketSettings, body: BodyShape? = nil) -> [String] {
        guard validate(board: L, neck: neck, s, body: body).isEmpty else { return [] }
        var w: [String] = []
        let r = s.bitDiameter / 2, d = depth(board: L, neck: neck, s)
        if r > L.cornerRadius + s.fit + 1e-9 {
            w.append(String(format: "The %.1f mm bit leaves %.2f mm radius corners; the neck's are %.2f mm, so it won't seat into them. Use a bit under %.1f mm.",
                            s.bitDiameter, r, L.cornerRadius + s.fit, 2 * (L.cornerRadius + s.fit)))
        }
        if d > s.fluteLength + 1e-9 {
            w.append(String(format: "The pocket is %.1f mm deep but the bit cuts %.1f mm: it needs a longer bit.", d, s.fluteLength))
        }
        let len = length(board: L, neck: neck, s, body: body)
        if let e = bodyEdge(board: L, neck: neck, s, body: body) {
            // With a body the heel is full depth to the body's edge plus the clearance on every line, so it can't leave a
            // gap inside the body; what matters is that the pocket reaches out of the body.
            if len < e.far - 0.05 {
                w.append(String(format: "The pocket ends at %.1f mm but the body's edge across it reaches %.1f mm: the neck can't go in. Lengthen the pocket or set it to automatic.", len, e.far))
            }
        } else if case let flat = NeckModel.heelFlatEnd(board: L, neck: neck), len > flat + 0.5 {
            w.append(String(format: "The pocket runs %.1f mm past the flat of the heel (%.1f mm), where the heel curves up: there will be a gap under it there.", len - flat, flat))
        }
        if d > neck.heelDepth - L.params.thickness + 1e-9 {
            w.append("The pocket is deeper than the heel below the board: the board sits down in the pocket.")
        }
        if s.depthPerPass > s.bitDiameter * 0.75 + 1e-9 {
            w.append(String(format: "%.1f mm passes are heavy for a %.1f mm bit at full width; use %.1f mm or less.", s.depthPerPass, s.bitDiameter, s.bitDiameter * 0.75))
        }
        if s.fit > 0.2 { w.append(String(format: "+%.2f mm a side is a loose fit for a neck pocket.", s.fit)) }
        return w
    }

    // MARK: Geometry

    /// The neck's plan outline offset outward by `d` (negative = inward), from the open end on the -Y side round the heel
    /// to the open end on the +Y side (clockwise seen from above), stopping at `xOpen`. The spoke-wheel cutout is ignored.
    public static func wall(_ L: FretboardLayout, offset d: Double, to xOpen: Double) -> [P] {
        let s = L.slope, sq = (1 + s * s).squareRoot()
        func side(_ x: Double) -> Double { L.taperHalfWidth(at: x) + d * sq }    // offset of the straight taper
        let rc = L.cornerRadius, R = rc + d
        var plus: [P] = []    // +Y half, heel centre to the open end
        if rc > 0 && R > 1e-6 {
            let cy = L.cornerCenterY
            plus.append(P(-d, 0))
            let a0 = Double.pi, a1 = L.cornerEndAngle
            let n = max(4, Int(ceil((a0 - a1) * R / 0.15)))
            for i in 0...n {
                let a = a0 + (a1 - a0) * Double(i) / Double(n)
                plus.append(P(rc + R * cos(a), cy + R * sin(a)))
            }
        } else {
            // The corner shrinks to the meeting point of the offset heel edge and side.
            plus.append(P(-d, 0))
            plus.append(P(-d, side(-d)))
        }
        plus.append(P(xOpen, side(xOpen)))
        let minus = plus.reversed().map { P($0.x, -$0.y) }
        // Drop the duplicated heel centre point.
        return Array(minus.dropLast()) + plus
    }

    /// The span in X of the closed region `ring` (the wall closed across the open end) along the line at `y`.
    static func span(_ ring: [P], y: Double) -> (Double, Double)? {
        var xs: [Double] = []
        for i in 0..<ring.count {
            let a = ring[i], b = ring[(i + 1) % ring.count]
            if (a.y <= y) != (b.y <= y) {
                xs.append(a.x + (y - a.y) / (b.y - a.y) * (b.x - a.x))
            }
        }
        guard let lo = xs.min(), let hi = xs.max(), hi > lo else { return nil }
        return (lo, hi)
    }

    // MARK: Block

    /// The body block for the view: `margin` round the pocket, `blockThickness` deep, its top at Z0, ending at the body edge.
    public static func blockMesh(board L: FretboardLayout, neck: NeckParameters, _ s: NeckPocketSettings, margin: Double = 30, body: BodyShape? = nil) -> IndexedMesh {
        let len = length(board: L, neck: neck, s, body: body), D = max(0, min(depth(board: L, neck: neck, s), s.blockThickness - 0.1))
        let H = s.blockThickness
        let hw = (0...20).map { L.outlineHalfWidth(at: len * Double($0) / 20) }.max() ?? 30
        let x0 = -margin, W = hw + margin
        var m = IndexedMesh()
        // Pocket wall, clockwise from the -Y edge to the +Y edge.
        let w = wall(L, offset: s.fit, to: len).map { P(min($0.x, len), $0.y) }
        // The block's plan less the pocket, counter-clockwise: along the -Y edge, in round the pocket, back along +Y.
        var ring: [P] = [P(x0, -W), P(len, -W)] + w + [P(len, W), P(x0, W)]
        if Geometry2D.signedArea(ring) < 0 { ring.reverse() }
        prism(&m, ring, z0: -D, z1: 0)
        if D > 0 { prism(&m, [P(x0, -W), P(len, -W), P(len, W), P(x0, W)], z0: -H, z1: -D) }
        return m
    }

    /// A closed prism over the counter-clockwise polygon `ring` from z0 to z1.
    static func prism(_ m: inout IndexedMesh, _ ring: [P], z0: Double, z1: Double) {
        let n = ring.count, base = Int32(m.vertices.count)
        for p in ring { m.vertices.append(SIMD3(p.x, p.y, z0)) }
        for p in ring { m.vertices.append(SIMD3(p.x, p.y, z1)) }
        for t in Geometry2D.triangulate(outer: ring, holes: []) {
            m.triangles.append(SIMD3(base + t.x + Int32(n), base + t.y + Int32(n), base + t.z + Int32(n)))   // top, up
            m.triangles.append(SIMD3(base + t.x, base + t.z, base + t.y))                                    // bottom, down
        }
        for i in 0..<n {
            let a = base + Int32(i), b = base + Int32((i + 1) % n)
            m.triangles.append(SIMD3(a, b, b + Int32(n)))
            m.triangles.append(SIMD3(a, b + Int32(n), a + Int32(n)))
        }
    }

    // MARK: Toolpath

    /// Nil unless the settings are valid.
    public static func generate(board L: FretboardLayout, neck: NeckParameters, settings s: NeckPocketSettings, cnc: CNCSettings, body: BodyShape? = nil) -> NeckPocketJob? {
        guard validate(board: L, neck: neck, s, body: body).isEmpty else { return nil }
        let r = s.bitDiameter / 2, D = depth(board: L, neck: neck, s), len = length(board: L, neck: neck, s, body: body)
        let xOpen = len + s.runout + r + 0.5
        let roughWall = wall(L, offset: s.fit - r - s.finishAllowance, to: xOpen)
        let finishWall = wall(L, offset: s.fit - r, to: xOpen)
        let clear = cnc.safeZ, hop = 1.0
        let rough = CutOperation.pocketClear, fin = CutOperation.pocketFinish

        var levels: [Double] = []
        var z = 0.0
        while z > -D + 1e-9 { z = max(-D, z - s.depthPerPass); levels.append(z) }

        var mv = MarkerToolpath.Mover(pos: SIMD3(0, 0, clear), rapidFeed: cnc.rapidFeed, zFeed: s.plungeFeed, safeZ: clear)

        // Raster lines along X, stepping across Y.
        let yMax = roughWall.map { abs($0.y) }.max() ?? 0
        let step = s.stepover * s.bitDiameter
        let n = max(1, Int(ceil(2 * yMax / step)))
        let ys = (1..<n).map { -yMax + 2 * yMax * Double($0) / Double(n) }
        let spans = ys.compactMap { y in span(roughWall, y: y).map { (y, $0.0, $0.1) } }

        var prev = 0.0
        for lv in levels {
            guard let first = spans.first else { break }
            // In at the open end over the last level's floor, then ramp down along the first line.
            let a = SIMD3(first.2, first.0, prev), b = SIMD3(first.1, first.0, prev)
            mv.retract(prev + hop, rough)
            if prev == 0 { mv.retract(clear, rough) }
            mv.rapid(SIMD3(a.x, a.y, mv.pos.z), rough)
            mv.rapid(SIMD3(a.x, a.y, prev + 0.5), rough)
            mv.cut(SIMD3(a.x, a.y, prev), rough, feed: s.plungeFeed)
            ramp(&mv, from: a, to: b, down: prev - lv, angle: s.rampAngle, op: rough, feed: s.feed)
            // Zigzag from the heel end of the first line.
            var atHeel = true
            for (y, x0, x1) in spans.dropFirst() {
                if atHeel {
                    mv.cut(SIMD3(x0, y, lv), rough, feed: s.feed)
                    mv.cut(SIMD3(x1, y, lv), rough, feed: s.feed)
                } else {
                    mv.cut(SIMD3(x1, y, lv), rough, feed: s.feed)
                    mv.cut(SIMD3(x0, y, lv), rough, feed: s.feed)
                }
                atHeel.toggle()
            }
            // Round the walls at the roughing offset, from the -Y open end.
            let c0 = roughWall[0]
            mv.cut(SIMD3(xOpen, mv.pos.y, lv), rough, feed: s.feed)
            mv.cut(SIMD3(c0.x, c0.y, lv), rough, feed: s.feed)
            for p in roughWall.dropFirst() { mv.cut(SIMD3(p.x, p.y, lv), rough, feed: s.feed) }
            prev = lv
        }

        // Finish the walls level by level, climb (clockwise), each from the open end so there is no mark on the wall.
        var finLevels = levels
        if s.springPass { finLevels.append(-D) }
        for lv in finLevels {
            // Across the open end, above this level and the last, then down past the body edge.
            let c0 = finishWall[0]
            let hz = min(0, max(mv.pos.z, lv)) + hop
            mv.retract(hz, fin)
            mv.rapid(SIMD3(c0.x, c0.y, mv.pos.z), fin)
            if mv.pos.z > lv + 0.5 { mv.rapid(SIMD3(c0.x, c0.y, lv + 0.5), fin) }
            mv.cut(SIMD3(c0.x, c0.y, lv), fin, feed: s.plungeFeed)
            for p in finishWall.dropFirst() { mv.cut(SIMD3(p.x, p.y, lv), fin, feed: s.finishFeed) }
        }
        mv.retract(clear, fin)
        mv.rapid(SIMD3(0, 0, clear), fin)

        var ms = MarkerToolpath.machineSettings(cnc, cutter: s.bitDiameter, rpm: s.spindleRPM > 0 ? s.spindleRPM : cnc.spindleRPM)
        ms.zZero = .workpieceTop
        ms.stockThickness = s.blockThickness
        let tp = Toolpath(start: SIMD3(0, 0, clear), moves: mv.moves, settings: ms)
        var h: [String] = []
        h.append("; Guitar Modeller - neck pocket - \(cnc.machine.title)")
        h.append("; SEPARATE JOB on the body, not the fretboard stock.")
        h.append("; Work origin: Z0 = BODY SURFACE. Y0 = guitar centre line. X0 = where the heel end of the fretboard sits")
        h.append("; (its square end, ignoring any spoke-wheel cutout). +X runs toward the neck; the pocket is open at the body edge.")
        h.append(String(format: "; Pocket %.2f mm deep (board top %.2f mm above the body), %.2f mm from X0 to the body edge; passes run %.1f mm past it.",
                        D, heelHeight(board: L, neck: neck) - D, len, xOpen - r - len))
        h.append(String(format: "; Walls: the neck outline %@%.3f mm a side (fit tolerance; 0 = exact); heel corners %.2f mm radius.",
                        s.fit < 0 ? "-" : "+", abs(s.fit), L.cornerRadius + s.fit))
        h.append(String(format: "; Cutter: %.2f mm flat end mill, needs %.1f mm of cut. %d levels of up to %.2f mm, %.0f%% stepover, %.2f mm left for the finish walls.",
                        s.bitDiameter, D, levels.count, s.depthPerPass, s.stepover * 100, s.finishAllowance))
        h.append(String(format: "; Finish walls: climb (clockwise), one per level%@. Entry: %.0f° ramps.", s.springPass ? " and a spring pass at full depth" : "", s.rampAngle))
        h.append(String(format: "; Feeds: rough %.0f, finish %.0f, plunge %.0f, rapid %.0f mm/min", s.feed, s.finishFeed, s.plungeFeed, cnc.rapidFeed))
        h.append("; Estimated run time: " + GCodeWriter.formatTime(tp.totalTime))
        for w in warnings(board: L, neck: neck, s, body: body) { h.append("; WARNING: " + w) }
        return NeckPocketJob(toolpath: tp, header: h)
    }

    /// Ramps from `a` (at a.z) down by `down` along a→b, back and forth as needed, ending at depth.
    static func ramp(_ mv: inout MarkerToolpath.Mover, from a: SIMD3<Double>, to b: SIMD3<Double>, down: Double,
                     angle: Double, op: CutOperation, feed: Double) {
        let segLen = simd_distance(SIMD2(a.x, a.y), SIMD2(b.x, b.y))
        guard down > 1e-9, segLen > 1e-6 else { mv.cut(SIMD3(a.x, a.y, a.z - down), op, feed: feed); return }
        let drop = segLen * tan(angle * .pi / 180)
        let zEnd = a.z - down
        var z = a.z, toB = true
        while z > zEnd + 1e-9 {
            let start = toB ? a : b, target = toB ? b : a
            if z - drop < zEnd {
                // Last leg: reach depth part way along.
                let q = start + (target - start) * ((z - zEnd) / drop)
                mv.cut(SIMD3(q.x, q.y, zEnd), op, feed: feed)
                z = zEnd
            } else {
                z -= drop
                mv.cut(SIMD3(target.x, target.y, z), op, feed: feed)
                toB.toggle()
            }
        }
        // Clean the ramped line out at depth, ending at b.
        mv.cut(SIMD3(a.x, a.y, zEnd), op, feed: feed)
        mv.cut(SIMD3(b.x, b.y, zEnd), op, feed: feed)
    }
}
