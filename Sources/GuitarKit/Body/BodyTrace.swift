import Foundation
import simd

extension BodyTrace {
    public typealias P = SIMD2<Double>

    /// Sign of Y on the bass side in body (neck model) coordinates: +1 or -1.
    ///
    /// +1: the neck model's strings come from `StringSpacing.offsets`, which put string 1 (high E, treble) at -Y
    /// unless `trebleOnPlusY` (a left-handed board) is set, so on the default right-handed neck the bass side is +Y.
    /// Headstock outlines agree: `HeadstockShape` draws v positive on the bass side and `NeckModel` maps (u, v) to
    /// (xEnd + u, v). (The GM4 6-inline spans Y -55…+39: its tuners sit on the straight bass edge at +Y, and the
    /// wide paddle reaches out on the treble side, -Y.) A left-handed project should pass -1 (use `bassSign(…)`).
    public static let bassSideY: Double = 1

    /// The bass side's Y sign for a neck: `bassSideY`, or the other side for a left-handed board.
    public static func bassSign(trebleOnPlusY: Bool) -> Double { trebleOnPlusY ? -1 : 1 }

    /// Puts the picture into body coordinates from the board edges at the last fret: their distance is
    /// `boardWidth` mm, their midpoint is on the centre line at X = `xLastFret`, the bass edge on the bass side, and
    /// the centre line through the midpoint and `centreLinePoint`, which lies toward -X (the body). Mirrored if
    /// needed so the bass edge lands on the bass side. Scale comes from the board width alone (measured square to
    /// the centre line, so edge clicks a little off square still give the right scale).
    public static func placement(_ r: Reference, boardWidth: Double, xLastFret: Double) throws -> Placement {
        try placement(r, boardWidth: boardWidth, xLastFret: xLastFret, bassSide: bassSideY)
    }

    /// `placement` for either hand: `bassSide` is the Y sign of the bass side (see `bassSign`). With `mmPerPixel`, the
    /// scale is that (from a known distance on the picture) and the board edges only place the picture: the neck in the
    /// photo may then be any width.
    public static func placement(_ r: Reference, boardWidth: Double, xLastFret: Double, bassSide: Double,
                                 mmPerPixel: Double? = nil) throws -> Placement {
        let across = r.trebleEdge - r.bassEdge
        let span = simd_length(across)
        let mid = (r.bassEdge + r.trebleEdge) / 2
        let toBody = r.centreLinePoint - mid
        guard span >= 5, boardWidth > 0 else { throw TraceError.badReference }
        guard simd_length(toBody) >= max(10, span / 2) else { throw TraceError.centreTooClose }
        let e1 = -simd_normalize(toBody)           // +X: toward the headstock
        var f = P(-e1.y, e1.x)                      // square to it
        if simd_dot(f, r.bassEdge - mid) * bassSide < 0 { f = -f }   // the bass click on the bass side (mirrors if needed)
        let width = abs(simd_dot(across, f))
        guard width >= 5 else { throw TraceError.badReference }
        let s = mmPerPixel.flatMap { $0.isFinite && $0 > 0 ? $0 : nil } ?? boardWidth / width
        let L = simd_double2x2(rows: [e1 * s, f * s])
        return Placement(mmPerPixel: s, linear: L, offset: P(xLastFret, 0) - L * mid)
    }

    /// Pixels like the seed's colour, connected to it (flood fill in RGB with `tolerance` 0...1), with small holes
    /// filled. `rgba` is row-major from the top-left, 4 bytes a pixel.
    ///
    /// The seed's colour is the average of the 5×5 pixels round it. A pixel joins when its RGB distance from that
    /// colour is at most `tolerance` of the largest possible (black to white). Gaps of a couple of pixels along the
    /// edge are closed, and everything the fill surrounds (a pickguard, knobs, the bridge, a drawn line's inside) is
    /// taken in, so the result is the body's whole silhouette.
    public static func floodMask(rgba: [UInt8], width w: Int, height h: Int, seed: SIMD2<Int>, tolerance: Double) -> [Bool] {
        guard w > 0, h > 0, rgba.count >= w * h * 4, seed.x >= 0, seed.y >= 0, seed.x < w, seed.y < h else {
            return [Bool](repeating: false, count: max(0, w * h))
        }
        var sum = SIMD3<Double>(repeating: 0)
        var cnt = 0.0
        for j in max(0, seed.y - 2)...min(h - 1, seed.y + 2) {
            for i in max(0, seed.x - 2)...min(w - 1, seed.x + 2) {
                let k = (j * w + i) * 4
                sum += SIMD3(Double(rgba[k]), Double(rgba[k + 1]), Double(rgba[k + 2])); cnt += 1
            }
        }
        let c = sum / cnt
        let lim = max(0, min(1, tolerance)) * 255 * 3.0.squareRoot()
        let lim2 = Int((lim * lim).rounded(.down))
        let cr = Int(c.x.rounded()), cg = Int(c.y.rounded()), cb = Int(c.z.rounded())
        var mask = [Bool](repeating: false, count: w * h)
        var seen = [Bool](repeating: false, count: w * h)
        var stack: [Int32] = [Int32(seed.y * w + seed.x)]
        seen[seed.y * w + seed.x] = true
        rgba.withUnsafeBufferPointer { px in
            while let q = stack.popLast() {
                let k = Int(q)
                let o = k * 4
                let dr = Int(px[o]) - cr, dg = Int(px[o + 1]) - cg, db = Int(px[o + 2]) - cb
                guard dr * dr + dg * dg + db * db <= lim2 else { continue }
                mask[k] = true
                let i = k % w, j = k / w
                if i > 0, !seen[k - 1] { seen[k - 1] = true; stack.append(Int32(k - 1)) }
                if i + 1 < w, !seen[k + 1] { seen[k + 1] = true; stack.append(Int32(k + 1)) }
                if j > 0, !seen[k - w] { seen[k - w] = true; stack.append(Int32(k - w)) }
                if j + 1 < h, !seen[k + w] { seen[k + w] = true; stack.append(Int32(k + w)) }
            }
        }
        mask = close(mask, w, h, radius: 2)
        return fillHoles(mask, w, h)
    }

    /// The picture's background colour: the per-channel median of the pixels round its border.
    public static func borderColour(rgba: [UInt8], width w: Int, height h: Int) -> SIMD3<UInt8> {
        guard w > 0, h > 0, rgba.count >= w * h * 4 else { return SIMD3(255, 255, 255) }
        var r: [UInt8] = [], g: [UInt8] = [], b: [UInt8] = []
        func take(_ i: Int, _ j: Int) { let k = (j * w + i) * 4; r.append(rgba[k]); g.append(rgba[k + 1]); b.append(rgba[k + 2]) }
        for i in 0..<w { take(i, 0); take(i, h - 1) }
        for j in 0..<h { take(0, j); take(w - 1, j) }
        func median(_ v: [UInt8]) -> UInt8 { v.sorted()[v.count / 2] }
        return SIMD3(median(r), median(g), median(b))
    }

    /// The body found from the background instead of from the body's own colour: the background is everything joined
    /// to the picture's border whose colour is at most `tolerance` from the border's colour (`borderColour`), and the
    /// body is what it surrounds. Better than `floodMask` when the background is plain and the body is not (a
    /// sunburst, a figured top, a pickguard reaching the edge). Gaps are closed and holes filled as `floodMask` does.
    /// `seed` may be on the body or on the background: on the background (within `tolerance` of the border's colour)
    /// its colour becomes the background's and the fill starts there too; on the body only the region holding it is kept.
    public static func backgroundMask(rgba: [UInt8], width w: Int, height h: Int, seed: SIMD2<Int>?, tolerance: Double) -> [Bool] {
        guard w > 0, h > 0, rgba.count >= w * h * 4 else { return [Bool](repeating: false, count: max(0, w * h)) }
        var c = borderColour(rgba: rgba, width: w, height: h)
        let lim = max(0, min(1, tolerance)) * 255 * 3.0.squareRoot()
        let lim2 = Int((lim * lim).rounded(.down))
        var seedOnBackground = false
        if let seed, seed.x >= 0, seed.y >= 0, seed.x < w, seed.y < h {
            let p = patchColour(rgba: rgba, width: w, height: h, at: seed)
            let d = SIMD3<Int>(Int(p.x) - Int(c.x), Int(p.y) - Int(c.y), Int(p.z) - Int(c.z))
            if d.x * d.x + d.y * d.y + d.z * d.z <= lim2 { c = p; seedOnBackground = true }
        }
        let cr = Int(c.x), cg = Int(c.y), cb = Int(c.z)
        var bg = [Bool](repeating: false, count: w * h)
        var seen = [Bool](repeating: false, count: w * h)
        var stack: [Int32] = []
        func push(_ k: Int) { if !seen[k] { seen[k] = true; stack.append(Int32(k)) } }
        for i in 0..<w { push(i); push((h - 1) * w + i) }
        for j in 0..<h { push(j * w); push(j * w + w - 1) }
        if seedOnBackground, let seed { push(seed.y * w + seed.x) }
        rgba.withUnsafeBufferPointer { px in
            while let q = stack.popLast() {
                let k = Int(q), o = k * 4
                let dr = Int(px[o]) - cr, dg = Int(px[o + 1]) - cg, db = Int(px[o + 2]) - cb
                guard dr * dr + dg * dg + db * db <= lim2 else { continue }
                bg[k] = true
                let i = k % w, j = k / w
                if i > 0 { push(k - 1) }
                if i + 1 < w { push(k + 1) }
                if j > 0 { push(k - w) }
                if j + 1 < h { push(k + w) }
            }
        }
        var mask = bg.map { !$0 }
        mask = close(mask, w, h, radius: 2)
        mask = fillHoles(mask, w, h)
        if !seedOnBackground, let seed, seed.x >= 0, seed.y >= 0, seed.x < w, seed.y < h, mask[seed.y * w + seed.x] {
            mask = component(mask, w, h, at: seed.y * w + seed.x)
        }
        return mask
    }

    /// The average colour of the 5×5 pixels round `p`.
    static func patchColour(rgba: [UInt8], width w: Int, height h: Int, at p: SIMD2<Int>) -> SIMD3<UInt8> {
        var t = SIMD3<Int>(0, 0, 0), n = 0
        for j in max(0, p.y - 2)...min(h - 1, p.y + 2) {
            for i in max(0, p.x - 2)...min(w - 1, p.x + 2) {
                let k = (j * w + i) * 4
                t &+= SIMD3(Int(rgba[k]), Int(rgba[k + 1]), Int(rgba[k + 2])); n += 1
            }
        }
        return SIMD3(UInt8(t.x / n), UInt8(t.y / n), UInt8(t.z / n))
    }

    /// The centre of the mask's largest region, in pixels: which side of the board the body lies.
    public static func bodyCentre(mask: [Bool], width w: Int, height h: Int) -> SIMD2<Double>? {
        guard w > 0, h > 0, mask.count == w * h else { return nil }
        let m = largestComponent(mask, w, h)
        var sx = 0.0, sy = 0.0, n = 0.0
        for j in 0..<h { for i in 0..<w where m[j * w + i] { sx += Double(i); sy += Double(j); n += 1 } }
        return n > 0 ? SIMD2(sx / n, sy / n) : nil
    }

    /// The 4-connected region of `m` that holds pixel `start`.
    static func component(_ m: [Bool], _ w: Int, _ h: Int, at start: Int) -> [Bool] {
        var out = [Bool](repeating: false, count: m.count)
        guard m.indices.contains(start), m[start] else { return out }
        var stack: [Int32] = [Int32(start)]
        out[start] = true
        while let q = stack.popLast() {
            let k = Int(q), i = k % w, j = k / w
            for n in [i > 0 ? k - 1 : -1, i + 1 < w ? k + 1 : -1, j > 0 ? k - w : -1, j + 1 < h ? k + w : -1]
            where n >= 0 && m[n] && !out[n] { out[n] = true; stack.append(Int32(n)) }
        }
        return out
    }

    /// The body's outline from a mask: the largest region's outer edge, in body coordinates, with the neck
    /// (a strip about the centre line on the +X side narrower than `neckHalfWidth` * 2 plus a margin) cut off square
    /// where the body starts, smoothed and reduced to `controlPoints` control points, counter-clockwise.
    public static func outline(mask: [Bool], width w: Int, height h: Int, placement pl: Placement,
                               neckHalfWidth: Double, controlPoints: Int) throws -> [P] {
        guard w > 2, h > 2, mask.count >= w * h else { throw TraceError.emptyMask }
        var m = largestComponent(mask, w, h)
        guard m.contains(true) else { throw TraceError.emptyMask }
        guard var ring = silhouette(m, w, h, placement: pl) else { throw TraceError.noOutline }
        if let cut = neckCut(ring, neckHalfWidth: neckHalfWidth) {
            // Clear the neck's strip beyond the cut in the picture, and trace again.
            for j in 0..<h {
                for i in 0..<w where m[j * w + i] {
                    let b = pl.toBody(P(Double(i) + 0.5, Double(j) + 0.5))
                    if b.x > cut.x, abs(b.y) <= cut.halfWidth { m[j * w + i] = false }
                }
            }
            m = largestComponent(m, w, h)
            guard let r2 = silhouette(m, w, h, placement: pl) else { throw TraceError.noOutline }
            ring = squareCut(r2, at: cut.x, halfWidth: cut.halfWidth)
        }
        ring = Geometry2D.simplify(ring: BodyGeometry.counterClockwise(ring), tol: 0.05)
        guard ring.count >= 3 else { throw TraceError.noOutline }
        return BodyGeometry.controlPoints(from: ring, count: controlPoints)
    }

    // MARK: Pieces

    /// Where the neck stops and the body starts on the centre line: the X to cut at, and the half-width of the
    /// strip to clear past it. nil when there is no neck (the widest part at the centre line's +X end is wider than
    /// a neck).
    public static func neckCut(_ ring: [P], neckHalfWidth: Double) -> (x: Double, halfWidth: Double)? {
        guard let top = BodyGeometry.centreLineCrossings(ring).max() else { return nil }
        let limit = 2 * max(1, neckHalfWidth) + 6
        let step = 0.5
        var x = top - step
        var widest = 0.0
        var sawNeck = false
        let b = Geometry2D.bounds([ring])
        while x > b.min.x {
            guard let c = chord(ring, x: x) else { return nil }
            if c.hi - c.lo > limit {
                // Wider than a neck: the body starts here. A neck needs some length to count (not a pointed tail).
                guard sawNeck, top - x >= 15 else { return nil }
                return (x, max(widest, neckHalfWidth) + 1.5)
            }
            sawNeck = true
            widest = max(widest, abs(c.lo), abs(c.hi))
            x -= step
        }
        return nil
    }

    /// The span of the ring along the vertical line at `x` that contains Y = 0.
    static func chord(_ ring: [P], x: Double) -> (lo: Double, hi: Double)? {
        var ys: [Double] = []
        let n = ring.count
        for i in 0..<n {
            let a = ring[i], c = ring[(i + 1) % n]
            if (a.x > x) != (c.x > x) { ys.append(a.y + (x - a.x) / (c.x - a.x) * (c.y - a.y)) }
        }
        ys.sort()
        var k = 0
        while k + 1 < ys.count {
            if ys[k] <= 0, ys[k + 1] >= 0 { return (ys[k], ys[k + 1]) }
            k += 2
        }
        return nil
    }

    /// Points in the cleared strip past the cut (pixel fringe) are put back on the cut line, so the neck end is
    /// straight and square to the centre line.
    static func squareCut(_ ring: [P], at x: Double, halfWidth: Double) -> [P] {
        ring.map { p in (p.x > x && abs(p.y) <= halfWidth + 0.5) ? P(x, p.y) : p }
    }

    /// Outer edge of the mask (sub-pixel, slightly smoothed), mapped into body coordinates.
    static func silhouette(_ m: [Bool], _ w: Int, _ h: Int, placement pl: Placement) -> [P]? {
        let pad = 3
        // Cell (i + pad, j + pad) is pixel (i, j)'s centre.
        var g = Grid2D(w: w + 2 * pad, h: h + 2 * pad, origin: P(0.5 - Double(pad), 0.5 - Double(pad)), cell: 1)
        for j in 0..<h { for i in 0..<w where m[j * w + i] { g[i + pad, j + pad] = 1 } }
        g = InlayTracer.boxBlur(g, 1)
        let loops = Raster.contours(g, level: 0.5)
        guard let best = loops.max(by: { abs(Geometry2D.signedArea($0)) < abs(Geometry2D.signedArea($1)) }),
              best.count >= 3 else { return nil }
        return BodyGeometry.counterClockwise(best.map(pl.toBody))
    }

    static func largestComponent(_ m: [Bool], _ w: Int, _ h: Int) -> [Bool] {
        var label = [Int32](repeating: 0, count: w * h)
        var bestLabel: Int32 = 0, bestSize = 0
        var next: Int32 = 0
        var stack: [Int32] = []
        for s in 0..<(w * h) where m[s] && label[s] == 0 {
            next += 1
            label[s] = next
            stack.append(Int32(s))
            var size = 0
            while let q = stack.popLast() {
                let k = Int(q)
                size += 1
                let i = k % w, j = k / w
                if i > 0, m[k - 1], label[k - 1] == 0 { label[k - 1] = next; stack.append(Int32(k - 1)) }
                if i + 1 < w, m[k + 1], label[k + 1] == 0 { label[k + 1] = next; stack.append(Int32(k + 1)) }
                if j > 0, m[k - w], label[k - w] == 0 { label[k - w] = next; stack.append(Int32(k - w)) }
                if j + 1 < h, m[k + w], label[k + w] == 0 { label[k + w] = next; stack.append(Int32(k + w)) }
            }
            if size > bestSize { bestSize = size; bestLabel = next }
        }
        return label.map { $0 == bestLabel && bestLabel != 0 }
    }

    /// Morphological close (dilate then erode) with a square of `radius`.
    static func close(_ m: [Bool], _ w: Int, _ h: Int, radius r: Int) -> [Bool] {
        guard r > 0 else { return m }
        return morph(morph(m, w, h, r, dilate: true), w, h, r, dilate: false)
    }

    /// Separable square dilate/erode via running counts. Outside the picture counts as empty for both, so an
    /// erode doesn't eat into shapes that touch the edge more than a dilate grew them.
    static func morph(_ m: [Bool], _ w: Int, _ h: Int, _ r: Int, dilate: Bool) -> [Bool] {
        var a = [Bool](repeating: false, count: w * h)
        let need = dilate ? 1 : 2 * r + 1
        for j in 0..<h {
            var c = 0
            let row = j * w
            for i in 0..<min(w, r) where m[row + i] { c += 1 }
            for i in 0..<w {
                if i + r < w, m[row + i + r] { c += 1 }
                if i - r - 1 >= 0, m[row + i - r - 1] { c -= 1 }
                let inside = dilate ? c >= need : c >= min(need, min(w - 1, i + r) - max(0, i - r) + 1)
                a[row + i] = inside
            }
        }
        var b = [Bool](repeating: false, count: w * h)
        for i in 0..<w {
            var c = 0
            for j in 0..<min(h, r) where a[j * w + i] { c += 1 }
            for j in 0..<h {
                if j + r < h, a[(j + r) * w + i] { c += 1 }
                if j - r - 1 >= 0, a[(j - r - 1) * w + i] { c -= 1 }
                let inside = dilate ? c >= need : c >= min(need, min(h - 1, j + r) - max(0, j - r) + 1)
                b[j * w + i] = inside
            }
        }
        return b
    }

    /// Everything not reachable from the picture's border through empty pixels becomes part of the mask.
    static func fillHoles(_ m: [Bool], _ w: Int, _ h: Int) -> [Bool] {
        var outside = [Bool](repeating: false, count: w * h)
        var stack: [Int32] = []
        func push(_ k: Int) { if !m[k] && !outside[k] { outside[k] = true; stack.append(Int32(k)) } }
        for i in 0..<w { push(i); push((h - 1) * w + i) }
        for j in 0..<h { push(j * w); push(j * w + w - 1) }
        while let q = stack.popLast() {
            let k = Int(q), i = k % w, j = k / w
            if i > 0 { push(k - 1) }
            if i + 1 < w { push(k + 1) }
            if j > 0 { push(k - w) }
            if j + 1 < h { push(k + w) }
        }
        return outside.map { !$0 }
    }
}
