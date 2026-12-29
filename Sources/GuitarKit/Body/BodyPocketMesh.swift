import Foundation
import simd

// The body blank with the neck pocket cut into it, as one closed, watertight 2.5D solid:
//
//   top (Z = 0)        the outline less the pocket
//   pocket floor       the pocket inside the outline, at Z = -depth
//   pocket walls       the pocket's edge inside the body, from the floor up to the top
//   outer walls        the outline's edge: full height outside the pocket, floor to bottom across the pocket mouth
//   bottom             the outline, at Z = -thickness
//
// The pocket is clipped against the outline, so it can run out past the body's edge (open at the neck end) or stop
// short of it (closed), and an outline of any shape is handled the same way.

extension BodyShape {
    /// The body blank with the neck pocket cut in, for a board, a neck and the project's pocket settings (see
    /// `BodyGeometry.bodyWithPocket`). The pocket runs out to `NeckPocketToolpath.openEnd`, so where the body ends
    /// inside that it is open; a body that runs on past it leaves the pocket closed there, as the cutter would.
    /// A pocket with no depth gives the plain blank (`mesh()`).
    public func mesh(board L: FretboardLayout, neck: NeckParameters, pocket s: NeckPocketSettings, perSpan: Int = 16,
                     bassSide: Double = BodyTrace.bassSideY) -> IndexedMesh {
        build(board: L, neck: neck, pocket: s, bassSide: bassSide, perSpan: perSpan).mesh
    }

    /// The body with whatever is on it, and what had to be left off. `pocketed` false leaves the neck pocket uncut.
    public func build(board L: FretboardLayout, neck: NeckParameters, pocket s: NeckPocketSettings, pocketed: Bool = true,
                      bassSide: Double = BodyTrace.bassSideY, perSpan: Int = 16) -> (mesh: IndexedMesh, warnings: [String]) {
        let depth = pocketed ? NeckPocketToolpath.depth(board: L, neck: neck, s) : 0
        let ring = outline(perSpan: perSpan)
        let region = pocketed ? NeckPocketToolpath.region(board: L, neck: neck, s, body: self) : []
        var warnings: [String] = []
        if hasFeatures {
            let ccw = BodyGeometry.counterClockwise(ring), cut = depth > 0 ? region : []
            let routs = routs(board: L, outline: ccw, pocket: cut, fit: s.fit, bassSide: bassSide)
            warnings = routs.warnings + controlPlan(board: L, outline: ccw, routs: routs.kept.map(\.ring), pocket: cut,
                                                    fields: carveFields(board: L, fit: s.fit, outline: ccw, bassSide: bassSide)).warnings
            if let m = featureMesh(board: L, outline: ring, pocket: region, depth: depth, fit: s.fit, bassSide: bassSide) { return (m, warnings) }
            warnings = ["The pickup routs, controls and carves could not be cut into this outline, so they are left out."]
        }
        return (BodyGeometry.bodyWithPocket(outline: ring, thickness: thickness, pocket: region, depth: depth), warnings)
    }
}

extension NeckPocketToolpath {
    /// How far along X the pocket is cut: the passes run `runout` past the pocket's length and the cutter's edge a
    /// bit's width beyond the end of its centre line.
    public static func openEnd(board L: FretboardLayout, neck: NeckParameters, _ s: NeckPocketSettings, body: BodyShape? = nil) -> Double {
        length(board: L, neck: neck, s, body: body) + max(0, s.runout) + max(0, s.bitDiameter) + 0.5
    }

    /// The pocket's plan region as a closed counter-clockwise ring in body coordinates: the neck's outline moved out by
    /// `fit`, closed straight across at `openEnd` (or `xOpen` if given).
    public static func region(board L: FretboardLayout, neck: NeckParameters, _ s: NeckPocketSettings, xOpen: Double? = nil, body: BodyShape? = nil) -> [P] {
        let w = wall(L, offset: s.fit, to: xOpen ?? openEnd(board: L, neck: neck, s, body: body))
        return Geometry2D.signedArea(w) < 0 ? w.reversed() : w
    }
}

extension BodyGeometry {
    /// The blank `outline` from Z = 0 down to -`thickness` with the region `pocket` cut from Z = 0 down to -`depth`
    /// wherever it lies inside the outline. Closed and watertight, outward normals. `depth` is held to at least 0.5 mm
    /// under `thickness` (a pocket never cuts through); with no depth, or no pocket, this is `extrude`.
    public static func bodyWithPocket(outline: [P], thickness: Double, pocket: [P], depth: Double) -> IndexedMesh {
        let T = thickness
        let D = min(depth, T - 0.5)
        guard T > 0, D > 1e-3, pocket.count >= 3, outline.count >= 3 else { return extrude(outline, from: -T, to: 0) }
        let O = counterClockwise(outline)
        var Q = counterClockwise(pocket)
        // A crossing exactly at a vertex, or edges lying along each other, is nudged off by a hair and tried again.
        for attempt in 0..<6 {
            if let m = cut(O, Q, T: T, D: D) { return m }
            let e = 1e-5 * Double(attempt + 1)
            Q = Q.map { $0 + P(e * 0.731, e * 0.419) }
        }
        return extrude(O, from: -T, to: 0)
    }

    /// The pocket inside the outline (the floor's plan), as counter-clockwise rings; empty if they don't overlap.
    public static func clip(_ outline: [P], to pocket: [P]) -> [[P]] {
        let O = counterClockwise(outline), Q = counterClockwise(pocket)
        guard let ov = Overlay(O, Q) else { return [] }
        return ov.rings(ov.inside).map { $0.map { ov.pts[$0] } }
    }

    // MARK: Overlay

    /// The outline and the pocket with every crossing between them shared, and each piece of either edge sorted by
    /// whether it lies inside the other.
    struct Overlay {
        var pts: [P] = []
        /// The outline's vertex ids, crossings included, counter-clockwise.
        var outerRing: [Int] = []
        /// Outline pieces inside / outside the pocket, and pocket pieces inside the outline, as (from, to) ids.
        var oIn: [(Int, Int)] = [], oOut: [(Int, Int)] = [], qIn: [(Int, Int)] = []

        /// Boundary of the pocket inside the body (counter-clockwise).
        var inside: [(Int, Int)] { oIn + qIn }
        /// Boundary of the body less the pocket (counter-clockwise; holes clockwise).
        var outside: [(Int, Int)] { oOut + qIn.map { ($0.1, $0.0) } }

        /// nil when a crossing falls on (or too near) a vertex, or edges overlap: degenerate, try again nudged.
        init?(_ O: [P], _ Q: [P]) {
            let n = O.count, m = Q.count
            pts = O + Q
            var onO = [[(Double, Int)]](repeating: [], count: n), onQ = [[(Double, Int)]](repeating: [], count: m)
            let qb = (0..<m).map { j -> (P, P) in let c = Q[j], d = Q[(j + 1) % m]; return (simd_min(c, d), simd_max(c, d)) }
            let tol = 1e-9
            for i in 0..<n {
                let a = O[i], b = O[(i + 1) % n]
                let lo = simd_min(a, b), hi = simd_max(a, b)
                let r = b - a
                for j in 0..<m {
                    let (qlo, qhi) = qb[j]
                    if qhi.x < lo.x - 1e-7 || qlo.x > hi.x + 1e-7 || qhi.y < lo.y - 1e-7 || qlo.y > hi.y + 1e-7 { continue }
                    let c = Q[j], s = Q[(j + 1) % m] - c
                    let den = r.x * s.y - r.y * s.x
                    let w = c - a
                    let t = (w.x * s.y - w.y * s.x), u = (w.x * r.y - w.y * r.x)
                    if abs(den) < 1e-14 * max(1, simd_length_squared(r) * simd_length_squared(s)) {
                        // Parallel: degenerate only if they lie on one line and overlap.
                        if abs(t) < 1e-9 * max(1, simd_length(r) * simd_length(s)) {
                            let rr = simd_dot(r, r)
                            if rr > 0 {
                                let t0 = simd_dot(c - a, r) / rr, t1 = simd_dot(c + s - a, r) / rr
                                if max(t0, t1) > -tol && min(t0, t1) < 1 + tol { return nil }
                            }
                        }
                        continue
                    }
                    let tt = t / den, uu = u / den
                    if tt < -tol || tt > 1 + tol || uu < -tol || uu > 1 + tol { continue }
                    // Touching at or next to an end is ambiguous.
                    if tt < 1e-7 || tt > 1 - 1e-7 || uu < 1e-7 || uu > 1 - 1e-7 { return nil }
                    let id = pts.count
                    pts.append(a + r * tt)
                    onO[i].append((tt, id)); onQ[j].append((uu, id))
                }
            }
            func pieces(_ ring: [P], base: Int, _ on: [[(Double, Int)]], test: [P]) -> (inn: [(Int, Int)], out: [(Int, Int)], ids: [Int]) {
                var ids: [Int] = []
                for i in 0..<ring.count {
                    ids.append(base + i)
                    ids += on[i].sorted { $0.0 < $1.0 }.map(\.1)
                }
                var inn: [(Int, Int)] = [], out: [(Int, Int)] = []
                for k in 0..<ids.count {
                    let e = (ids[k], ids[(k + 1) % ids.count])
                    if Geometry2D.contains(test, (pts[e.0] + pts[e.1]) / 2) { inn.append(e) } else { out.append(e) }
                }
                return (inn, out, ids)
            }
            let po = pieces(O, base: 0, onO, test: Q)
            let pq = pieces(Q, base: n, onQ, test: O)
            outerRing = po.ids; oIn = po.inn; oOut = po.out; qIn = pq.inn
        }

        /// Links directed edges into closed rings of ids. nil if a vertex doesn't have exactly one way out.
        func rings(_ edges: [(Int, Int)]) -> [[Int]] {
            var next: [Int: Int] = [:]
            for (a, b) in edges {
                if next[a] != nil { return [] }
                next[a] = b
            }
            var used = Set<Int>(), out: [[Int]] = []
            for (start, _) in edges where !used.contains(start) {
                var ring: [Int] = [], v = start
                while !used.contains(v) {
                    used.insert(v); ring.append(v)
                    guard let w = next[v] else { return [] }
                    v = w
                }
                if v != start { return [] }
                out.append(ring)
            }
            return out
        }

        /// Triangles (as id triples, counter-clockwise seen from +Z) filling the region bounded by `edges`: each
        /// counter-clockwise ring with the clockwise rings inside it as holes. nil if the edges don't form rings.
        func fill(_ edges: [(Int, Int)]) -> [SIMD3<Int>]? {
            if edges.isEmpty { return [] }
            let rs = rings(edges)
            guard rs.reduce(0, { $0 + $1.count }) == edges.count else { return nil }
            let polys = rs.map { $0.map { pts[$0] } }
            let areas = polys.map(Geometry2D.signedArea)
            let outers = rs.indices.filter { areas[$0] > 0 }
            var holes = [Int: [Int]]()
            for h in rs.indices where areas[h] <= 0 {
                let probe = (polys[h][0] + polys[h][1]) / 2
                let owner = outers.filter { Geometry2D.contains(polys[$0], probe) }.min { areas[$0] < areas[$1] }
                guard let owner else { return nil }
                holes[owner, default: []].append(h)
            }
            var tris: [SIMD3<Int>] = []
            for o in outers {
                let hs = holes[o] ?? []
                let ids = rs[o] + hs.flatMap { rs[$0] }
                let t = Geometry2D.triangulate(outer: polys[o], holes: hs.map { polys[$0] })
                // Every vertex must be used, or a hole failed to join the outline.
                let expected = ids.count - 2 + 2 * hs.count
                guard t.count == expected else { return nil }
                tris += t.map { SIMD3(ids[Int($0.x)], ids[Int($0.y)], ids[Int($0.z)]) }
            }
            return tris
        }
    }

    static func cut(_ O: [P], _ Q: [P], T: Double, D: Double) -> IndexedMesh? {
        guard let ov = Overlay(O, Q) else { return nil }
        guard let top = ov.fill(ov.outside), let floor = ov.fill(ov.inside),
              let bottom = ov.fill(zip(ov.outerRing, ov.outerRing.dropFirst() + [ov.outerRing[0]]).map { ($0, $1) })
        else { return nil }
        var m = IndexedMesh()
        // Vertex per (id, level): 0 = top, 1 = pocket floor, 2 = bottom.
        var index: [Int: Int32] = [:]
        let zs = [0.0, -D, -T]
        func v(_ id: Int, _ level: Int) -> Int32 {
            let k = id * 3 + level
            if let i = index[k] { return i }
            let p = ov.pts[id]
            let i = Int32(m.vertices.count)
            m.vertices.append(SIMD3(p.x, p.y, zs[level]))
            index[k] = i
            return i
        }
        for t in top { m.triangles.append(SIMD3(v(t.x, 0), v(t.y, 0), v(t.z, 0))) }
        for t in floor { m.triangles.append(SIMD3(v(t.x, 1), v(t.y, 1), v(t.z, 1))) }
        for t in bottom { m.triangles.append(SIMD3(v(t.x, 2), v(t.z, 2), v(t.y, 2))) }
        // A wall on the directed edge a→b (solid to its left) between two levels, facing out to its right.
        func wall(_ a: Int, _ b: Int, lo: Int, hi: Int) {
            let al = v(a, lo), bl = v(b, lo), bh = v(b, hi), ah = v(a, hi)
            m.triangles.append(SIMD3(al, bl, bh))
            m.triangles.append(SIMD3(al, bh, ah))
        }
        // Outline outside the pocket: full height, in two bands so the pocket floor's level meets it edge to edge.
        for (a, b) in ov.oOut { wall(a, b, lo: 2, hi: 1); wall(a, b, lo: 1, hi: 0) }
        // Outline across the pocket mouth: bottom up to the floor.
        for (a, b) in ov.oIn { wall(a, b, lo: 2, hi: 1) }
        // Pocket walls: the solid (body less pocket) lies to the left of the pocket edge run backwards.
        for (a, b) in ov.qIn { wall(b, a, lo: 1, hi: 0) }
        return m
    }
}
