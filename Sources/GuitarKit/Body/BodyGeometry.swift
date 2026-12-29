import Foundation
import simd

extension BodyGeometry {
    /// Which way a measured line runs: square to the axes, or at an angle.
    public enum Squareness: Equatable, Sendable { case horizontal, vertical, angled }

    /// Horizontal or vertical when the line is as good as square (within `tolerance` degrees), otherwise angled.
    public static func squareness(_ a: SIMD2<Double>, _ b: SIMD2<Double>, tolerance: Double = 0.05) -> Squareness {
        let d = b - a
        guard d.x != 0 || d.y != 0 else { return .angled }
        let up = atan2(abs(d.y), abs(d.x)) * 180 / .pi   // 0 horizontal ... 90 vertical
        return up <= tolerance ? .horizontal : up >= 90 - tolerance ? .vertical : .angled
    }

    /// `p` moved exactly level or upright with `fixed` when the line between them is within `degrees` of it.
    public static func snapped(_ p: SIMD2<Double>, to fixed: SIMD2<Double>, within degrees: Double = 10) -> SIMD2<Double> {
        switch squareness(fixed, p, tolerance: degrees) {
        case .horizontal: SIMD2(p.x, fixed.y)
        case .vertical: SIMD2(fixed.x, p.y)
        case .angled: p
        }
    }

    /// `points` made `k` times the size about `centre`.
    public static func scaled(_ points: [SIMD2<Double>], by k: Double, about centre: SIMD2<Double>) -> [SIMD2<Double>] {
        points.map { centre + ($0 - centre) * k }
    }

    public typealias P = SIMD2<Double>

    /// Smooth closed curve through `pts` (centripetal Catmull-Rom), `perSpan` samples per span, not repeating the first.
    /// The curve passes through every control point; centripetal parameterisation never loops or overshoots at
    /// tight corners.
    public static func smoothClosed(_ pts: [P], perSpan: Int) -> [P] {
        let n = pts.count
        guard n >= 3 else { return pts }
        let m = max(1, perSpan)
        var out: [P] = []
        out.reserveCapacity(n * m)
        for i in 0..<n {
            let p0 = pts[(i - 1 + n) % n], p1 = pts[i], p2 = pts[(i + 1) % n], p3 = pts[(i + 2) % n]
            func knot(_ a: P, _ b: P) -> Double { max(1e-6, simd_distance(a, b).squareRoot()) }
            let t0 = 0.0, t1 = t0 + knot(p0, p1), t2 = t1 + knot(p1, p2), t3 = t2 + knot(p2, p3)
            for s in 0..<m {
                let t = t1 + (t2 - t1) * Double(s) / Double(m)
                let a1 = p0 * ((t1 - t) / (t1 - t0)) + p1 * ((t - t0) / (t1 - t0))
                let a2 = p1 * ((t2 - t) / (t2 - t1)) + p2 * ((t - t1) / (t2 - t1))
                let a3 = p2 * ((t3 - t) / (t3 - t2)) + p3 * ((t - t2) / (t3 - t2))
                let b1 = a1 * ((t2 - t) / (t2 - t0)) + a2 * ((t - t0) / (t2 - t0))
                let b2 = a2 * ((t3 - t) / (t3 - t1)) + a3 * ((t - t1) / (t3 - t1))
                out.append(b1 * ((t2 - t) / (t2 - t1)) + b2 * ((t - t1) / (t2 - t1)))
            }
        }
        return out
    }

    /// Y = 0 crossings of a closed ring, as X values.
    public static func centreLineCrossings(_ ring: [P]) -> [Double] {
        var xs: [Double] = []
        let n = ring.count
        guard n >= 2 else { return [] }
        for i in 0..<n {
            let a = ring[i], b = ring[(i + 1) % n]
            if (a.y > 0) != (b.y > 0) { xs.append(a.x + (0 - a.y) / (b.y - a.y) * (b.x - a.x)) }
        }
        return xs
    }

    /// The body's neck-end edge across a pocket `halfWidth` either side of the centre line: on each of `lines` lines
    /// along X, the furthest crossing toward +X (the outer edge). Returns the nearest and the furthest of those, or nil
    /// if a line misses the body. A pocket open at X = `far` or beyond runs out of the body everywhere across its width.
    public static func edgeAcross(_ ring: [P], halfWidth: Double, lines: Int = 41) -> (near: Double, far: Double)? {
        let n = ring.count
        guard n >= 3, halfWidth >= 0, lines >= 2 else { return nil }
        var near = Double.infinity, far = -Double.infinity
        for k in 0..<lines {
            let y = -halfWidth + 2 * halfWidth * Double(k) / Double(lines - 1)
            var best = -Double.infinity
            for i in 0..<n {
                let a = ring[i], b = ring[(i + 1) % n]
                if (a.y > y) != (b.y > y) { best = max(best, a.x + (y - a.y) / (b.y - a.y) * (b.x - a.x)) }
            }
            guard best.isFinite else { return nil }
            near = min(near, best); far = max(far, best)
        }
        return (near, far)
    }

    /// The ring counter-clockwise, with near-duplicate neighbours dropped.
    public static func counterClockwise(_ ring: [P]) -> [P] {
        var r: [P] = []
        for p in ring where r.last.map({ simd_distance($0, p) > 1e-7 }) ?? true { r.append(p) }
        while r.count > 3, let f = r.first, let l = r.last, simd_distance(f, l) <= 1e-7 { r.removeLast() }
        return Geometry2D.signedArea(r) < 0 ? r.reversed() : r
    }

    /// Prism over a closed ring from z0 to z1, outward normals, watertight.
    public static func extrude(_ ring: [P], from z0: Double, to z1: Double) -> IndexedMesh {
        let r = counterClockwise(ring)
        let n = r.count
        guard n >= 3, z1 > z0 else { return IndexedMesh() }
        var m = IndexedMesh()
        m.vertices = r.map { SIMD3($0.x, $0.y, z0) } + r.map { SIMD3($0.x, $0.y, z1) }
        let caps = Geometry2D.triangulate(outer: r, holes: [])
        for t in caps {
            // Triangulation is CCW seen from +Z: right for the top, reversed for the bottom.
            m.triangles.append(SIMD3(t.x + Int32(n), t.y + Int32(n), t.z + Int32(n)))
            m.triangles.append(SIMD3(t.x, t.z, t.y))
        }
        for i in 0..<n {
            let j = (i + 1) % n
            let a = Int32(i), b = Int32(j), c = Int32(j + n), d = Int32(i + n)
            // CCW ring: the outside is to the right of a→b, so a, b, top-b faces outward.
            m.triangles.append(SIMD3(a, b, c))
            m.triangles.append(SIMD3(a, c, d))
        }
        return m
    }

    /// Control points for a traced outline: `count` points spread along it, denser where it bends, counter-clockwise.
    /// Each point's share is its length plus a weight for how sharply the outline turns there, so tight corners
    /// (cutaway horns, the neck joint) get points of their own and the smooth curve through them keeps the shape.
    public static func controlPoints(from ring: [P], count: Int) -> [P] {
        var r = counterClockwise(ring)
        guard r.count > 3 else { return r }
        let perimeter = (0..<r.count).reduce(0.0) { $0 + simd_distance(r[$1], r[($1 + 1) % r.count]) }
        r = Geometry2D.densify(ring: r, maxLen: max(0.2, perimeter / 2000))
        let n = r.count
        let k = max(4, count)
        guard n > k else { return r }
        // Turning at each point, measured over a few millimetres so pixel noise doesn't count as a corner.
        var seg = [Double](repeating: 0, count: n)
        for i in 0..<n { seg[i] = simd_distance(r[i], r[(i + 1) % n]) }
        let reach = max(1.0, perimeter / Double(k) / 3)
        func along(_ i: Int, _ dir: Int) -> P {
            var d = 0.0, j = i
            while d < reach {
                let nj = (j + dir + n) % n
                d += seg[dir > 0 ? j : nj]
                j = nj
                if j == i { break }
            }
            return r[j]
        }
        var turn = [Double](repeating: 0, count: n)
        for i in 0..<n {
            let u = r[i] - along(i, -1), v = along(i, 1) - r[i]
            let lu = simd_length(u), lv = simd_length(v)
            guard lu > 1e-9, lv > 1e-9 else { continue }
            turn[i] = acos(max(-1, min(1, simd_dot(u, v) / (lu * lv))))
        }
        // Weight: length, plus turning (spread over the window it was measured on). A closed convex outline turns
        // 2π in all, so this puts about half the points by length and half where it bends.
        let tc = perimeter / (2 * .pi)
        var w = [Double](repeating: 0, count: n)
        for i in 0..<n { w[i] = seg[i] + tc * turn[i] * seg[i] / (2 * reach) }
        let total = w.reduce(0, +)
        let step = total / Double(k)
        // Start at the sharpest point so a corner is always exactly on a control point.
        let start = turn.indices.max { turn[$0] < turn[$1] } ?? 0
        var idx: [Int] = []
        var acc = 0.0, next = 0.0
        for s in 0..<n where idx.count < k {
            let i = (start + s) % n
            if acc >= next - 1e-12 { idx.append(i); next += step }
            acc += w[i]
        }
        // Move each point onto the sharpest spot between its neighbours' halfway marks, if clearly sharper, so a
        // corner isn't rounded off by points landing either side of it.
        var snapped = idx
        for (q, i) in idx.enumerated() {
            let prev = idx[(q - 1 + idx.count) % idx.count], nxt = idx[(q + 1) % idx.count]
            let back = ((i - prev + n) % n) / 2, fwd = ((nxt - i + n) % n) / 2
            var best = i
            if back + fwd > 0 {
                for d in -back...fwd {
                    let j = (i + d + n) % n
                    if turn[j] > turn[best] * 1.5 + 0.05 { best = j }
                }
            }
            snapped[q] = best
        }
        return counterClockwise(snapped.map { r[$0] })
    }

    /// The control-point index to insert a new point after so it lands on the nearest span of the smooth outline.
    public static func insertionIndex(_ pts: [P], near p: P) -> Int {
        let n = pts.count
        guard n >= 3 else { return max(0, n - 1) }
        let per = 12
        let curve = smoothClosed(pts, perSpan: per)
        var best = 0, bd = Double.infinity
        for i in 0..<curve.count {
            let d = Geometry2D.segmentDistance(p, curve[i], curve[(i + 1) % curve.count])
            if d < bd { bd = d; best = i }
        }
        return best / per
    }

    /// The outline as 1:1 SVG (mm), in body coordinates: +X to the right, +Y up (the SVG's own y is flipped).
    public static func svg(_ ring: [P], name: String, lines: [BodyShape.PlanLine] = []) -> String {
        let r = counterClockwise(ring)
        guard !r.isEmpty else { return "" }
        let b = Geometry2D.bounds([r])
        let pad = 5.0
        let w = b.max.x - b.min.x + 2 * pad, h = b.max.y - b.min.y + 2 * pad
        func f(_ v: Double) -> String { String(format: "%.3f", v) }
        let pts = r.map { "\(f($0.x - b.min.x + pad)),\(f(b.max.y - $0.y + pad))" }.joined(separator: " ")
        let title = name.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
        // Where body (0, 0) is on the page: the centre line and the heel end of the board.
        let ox = -b.min.x + pad, oy = b.max.y + pad
        let extra = lines.filter { $0.points.count > 1 }.map { l in
            let q = l.points.map { "\(f($0.x - b.min.x + pad)),\(f(b.max.y - $0.y + pad))" }.joined(separator: " ")
            return "\n  <\(l.closed ? "polygon" : "polyline") id=\"\(l.layer)\" points=\"\(q)\" fill=\"none\" stroke=\"red\" stroke-width=\"0.25\"/>"
        }.joined()
        return """
        <?xml version="1.0" encoding="UTF-8"?>
        <svg xmlns="http://www.w3.org/2000/svg" width="\(f(w))mm" height="\(f(h))mm" viewBox="0 0 \(f(w)) \(f(h))">
          <title>\(title)</title>
          <!-- 1:1 in mm. Body origin (heel end of the fretboard on the centre line) at (\(f(ox)), \(f(oy))). -->
          <polygon points="\(pts)" fill="none" stroke="black" stroke-width="0.25"/>\(extra)
        </svg>

        """
    }

    /// The outline as a DXF (R12 / AC1009, mm, a closed POLYLINE), in body coordinates.
    public static func dxf(_ ring: [P], layer: String = "BODY", lines: [BodyShape.PlanLine] = []) -> String {
        let r = counterClockwise(ring)
        var s = "0\nSECTION\n2\nHEADER\n9\n$ACADVER\n1\nAC1009\n9\n$INSUNITS\n70\n4\n0\nENDSEC\n"
        s += "0\nSECTION\n2\nENTITIES\n"
        s += "0\nPOLYLINE\n8\n\(layer)\n66\n1\n10\n0.0\n20\n0.0\n30\n0.0\n70\n1\n"
        for p in r {
            s += String(format: "0\nVERTEX\n8\n%@\n10\n%.4f\n20\n%.4f\n30\n0.0\n", layer, p.x, p.y)
        }
        s += "0\nSEQEND\n8\n\(layer)\n"
        for l in lines where l.points.count > 1 {
            s += "0\nPOLYLINE\n8\n\(l.layer)\n66\n1\n10\n0.0\n20\n0.0\n30\n0.0\n70\n\(l.closed ? 1 : 0)\n"
            for p in l.points {
                s += String(format: "0\nVERTEX\n8\n%@\n10\n%.4f\n20\n%.4f\n30\n0.0\n", l.layer, p.x, p.y)
            }
            s += "0\nSEQEND\n8\n\(l.layer)\n"
        }
        s += "0\nENDSEC\n0\nEOF\n"
        return s
    }
}
