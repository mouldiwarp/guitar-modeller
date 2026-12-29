import Foundation
import simd

// The body with its neck pocket, pickup routs and carves as one closed solid. The top and back are height fields
// (flat except where a carve takes wood off), triangulated in plan and then lifted; pocket and routs have flat floors.

extension BodyShape {
    /// nil when the pieces can't be put together (the caller falls back to the body without them).
    func featureMesh(board L: FretboardLayout, outline: [SIMD2<Double>], pocket: [SIMD2<Double>], depth: Double,
                     fit: Double, bassSide: Double) -> IndexedMesh? {
        guard thickness > 1, outline.count >= 3 else { return nil }
        let ring = BodyGeometry.counterClockwise(outline)
        let routs = routs(board: L, outline: ring, pocket: depth > 0 ? pocket : [], fit: fit, bassSide: bassSide).kept
        let fields = carveFields(board: L, fit: fit, outline: ring, bassSide: bassSide)
        let controls = controlPlan(board: L, outline: ring, routs: routs.map(\.ring), pocket: depth > 0 ? pocket : [], fields: fields)
        // Only the holes and cavities that can be cut, the cavities told which of those holes open into them.
        let holes = controls.drills.indices.filter { controls.drills[$0].problem == nil }.flatMap { i in controls.drills[i].rings.map { (drill: i, ring: $0) } }
        let cavities = controls.cavities.filter { $0.problem == nil }.map { c in
            BodyGeometry.BackCavity(inner: c.inner, cover: c.cover, roof: max(2, cavity?.roof ?? 6), recess: (cavity?.recess ?? 0) < 0.1 ? 0 : cavity!.recess,
                                    holes: holes.indices.filter { c.drills.contains(holes[$0].drill) })
        }
        return BodyGeometry.featureSolid(outline: ring, thickness: thickness, pocket: pocket, depth: depth,
                                         routs: routs.map { ($0.ring, $0.pickup.depth) } + (controls.plate?.routs.map { ($0.ring, $0.depth) } ?? []),
                                         holes: holes.map(\.ring), cavities: cavities,
                                         top: fields.top.map { f in { f.depth(at: $0) } }, crease: fields.top?.line,
                                         scoop: fields.access.map { f in { f.depth(at: $0) } }, scoopLine: fields.access?.boundary() ?? [],
                                         back: fields.back.map { f in { f.depth(at: $0) } })
    }
}

extension BodyShape {
    func controlPlan(board L: FretboardLayout, outline ring: [SIMD2<Double>], routs: [[SIMD2<Double>]], pocket: [SIMD2<Double>],
                     fields: (top: BevelField?, back: CarveField?, access: AccessField?)) -> ControlPlan {
        controlPlan(outline: ring, blocked: routs + (pocket.count > 2 ? [pocket] : []),
                    top: fields.top == nil && fields.access == nil ? nil : { max(fields.top?.depth(at: $0) ?? 0, fields.access?.depth(at: $0) ?? 0) },
                    back: fields.back.map { f in { f.depth(at: $0) } })
    }
}

extension BodyGeometry {
    /// A cavity in the back up to `roof` below the top, with a ledge `recess` below the back between `cover` and `inner`
    /// (the same ring when there is no recess). `holes` are the drilled holes that open into it.
    struct BackCavity {
        var inner: [P], cover: [P], roof: Double, recess: Double, holes: [Int]
    }

    /// `routs` must lie inside the outline, clear of the pocket and each other, and so must `holes` (drilled right through) and
    /// `cavities`. `top` and `back` give the wood removed
    /// from each face at a plan point, and `scoop` more off the top, within `scoopLine`: the deeper of the two is cut.
    static func featureSolid(outline: [P], thickness T: Double, pocket: [P], depth: Double, routs: [([P], Double)],
                             holes: [[P]] = [], cavities: [BackCavity] = [],
                             top bevel: ((P) -> Double)?, crease: (P, P)?, scoop: ((P) -> Double)?, scoopLine: [P], back: ((P) -> Double)?) -> IndexedMesh? {
        let D = min(depth, T - 0.5)
        let step = 3.0
        let top: ((P) -> Double)? = bevel == nil && scoop == nil ? nil : { max(bevel?($0) ?? 0, scoop?($0) ?? 0) }
        // Where the bevel line crosses a ring there has to be a corner, so the walls turn with it.
        func ready(_ r: [P]) -> [P] {
            let dense = Geometry2D.densify(ring: r, maxLen: step)
            return crease.map { creased(dense, $0.0, $0.1) } ?? dense
        }
        let O = ready(counterClockwise(outline))
        let hasPocket = D > 1e-3 && pocket.count >= 3
        var Q = hasPocket ? ready(counterClockwise(pocket)) : []

        var overlay: Overlay?
        if hasPocket {
            for attempt in 0..<6 {
                overlay = Overlay(O, Q)
                if overlay != nil { break }
                let e = 1e-5 * Double(attempt + 1)
                Q = Q.map { $0 + P(e * 0.731, e * 0.419) }
            }
        } else {
            // No pocket: the overlay of the outline with one far away from it.
            let b = Geometry2D.bounds([O])
            let far = b.max + P(50, 50)
            overlay = Overlay(O, [far, far + P(1, 0), far + P(0, 1)])
        }
        guard var ov = overlay else { return nil }

        // The rout rings, as holes in the top. `limit` keeps a carved rim above its floor.
        var limit: [Int: Double] = [:]
        if hasPocket { for (a, b) in ov.qIn { limit[a] = D - 0.3; limit[b] = D - 0.3 } }
        var rims: [(ids: [Int], depth: Double)] = []
        var holeEdges: [(Int, Int)] = []
        for (r, d) in routs {
            let dense = ready(counterClockwise(r))
            let ids = Array(ov.pts.count..<(ov.pts.count + dense.count))
            ov.pts += dense
            let deep = max(1, min(d, T - 2))
            for i in ids { limit[i] = deep - 0.3 }
            rims.append((ids, deep))
            for k in ids.indices { holeEdges.append((ids[(k + 1) % ids.count], ids[k])) }
        }
        // Holes and back cavities, whose rings are shared by every level they pass through.
        let routEnd = ov.pts.count
        func add(_ r: [P]) -> [Int] {
            let dense = ready(counterClockwise(r))
            ov.pts += dense
            return Array((ov.pts.count - dense.count)..<ov.pts.count)
        }
        func forward(_ ids: [Int]) -> [(Int, Int)] { ids.indices.map { (ids[$0], ids[($0 + 1) % ids.count]) } }
        func hole(_ ids: [Int]) -> [(Int, Int)] { forward(ids).map { ($0.1, $0.0) } }
        let drills = holes.map(add)
        for ids in drills { holeEdges += hole(ids) }
        let backs = cavities.map { c -> (c: BackCavity, inner: [Int], cover: [Int]) in
            let inner = add(c.inner)
            return (c, inner, c.recess > 0 ? add(c.cover) : inner)
        }
        var backLimit: [Int: Double] = [:], backHoles: [(Int, Int)] = []
        for b in backs {
            for i in b.c.holes { for id in drills[i] { limit[id] = b.c.roof - 1 } }
            for id in b.cover { backLimit[id] = b.c.recess > 0 ? b.c.recess - 0.3 : T - b.c.roof - 2 }
            backHoles += hole(b.cover)
        }
        let open = drills.indices.filter { i in !backs.contains { $0.c.holes.contains(i) } }
        for i in open { backHoles += hole(drills[i]) }
        let outlineEdges = zip(ov.outerRing, ov.outerRing.dropFirst() + [ov.outerRing[0]]).map { ($0, $1) }
        guard var topTris = ov.fill(ov.outside + holeEdges),
              let pocketTris = ov.fill(hasPocket ? ov.inside : []),
              var bottomTris = ov.fill(outlineEdges + backHoles) else { return nil }
        var pts = ov.pts
        if let scoop { refine(&topTris, &pts, maxLen: 2, active: { scoop($0) > 0 }) }   // before the crease, which it could undo
        // The scoop ends on a line of mesh edges, not across the middle of triangles.
        let bends = scoopLine.enumerated().filter { $0.offset % 2 == 0 }.map(\.element)
        for (a, b) in zip(bends, bends.dropFirst()) { split(&topTris, &pts, along: a, b) }
        if let crease { split(&topTris, &pts, along: crease.0, crease.1) }
        if let back { refine(&bottomTris, &pts, active: { back($0) > 0 }) }

        // Heights. The back never comes up to within 1.5 mm of a floor, nor 2 mm of the top.
        var floors: [([P], Double)] = rims.map { (r: (ids: [Int], depth: Double)) in (r.ids.map { pts[$0] }, r.depth) }
        if hasPocket { floors.append((Q, D)) }
        func topZ(_ id: Int) -> Double {
            guard let want = top?(pts[id]), want > 0 else { return 0 }
            // Over a cavity the top never comes down to within 1 mm of it.
            let roof = backs.first { Geometry2D.contains($0.c.inner, pts[id]) || Geometry2D.ringDistance($0.c.inner, pts[id]) < 2 }?.c.roof
            return -max(0, min(want, limit[id] ?? T - 4, T - 4, roof.map { $0 - 1 } ?? T))
        }
        func bottomZ(_ id: Int) -> Double {
            guard let back else { return -T }
            let p = pts[id]
            var most = T - (top?(p) ?? 0) - 2
            let want = back(p)
            if want > 0 {
                for (r, d) in floors where Geometry2D.contains(r, p) || Geometry2D.ringDistance(r, p) < 4 { most = min(most, T - d - 1.5) }
            }
            return -T + max(0, min(want, most, backLimit[id] ?? T))
        }

        var m = IndexedMesh()
        // One vertex per (point, level): 0 top, 1 pocket floor, 2 bottom, 3 and up the rout floors, and from
        // `cavityLevel` each back cavity's ledge and ceiling.
        let cavityLevel = 3 + rims.count
        var index: [Int: Int32] = [:]
        func v(_ id: Int, _ level: Int) -> Int32 {
            let k = id * 256 + level
            if let i = index[k] { return i }
            let z = level == 0 ? topZ(id) : level == 1 ? -D : level == 2 ? bottomZ(id) : level < cavityLevel ? -rims[level - 3].depth
                : (level - cavityLevel) % 2 == 0 ? -T + backs[(level - cavityLevel) / 2].c.recess : -backs[(level - cavityLevel) / 2].c.roof
            let i = Int32(m.vertices.count)
            m.vertices.append(SIMD3(pts[id].x, pts[id].y, z))
            index[k] = i
            return i
        }
        func tri(_ a: Int32, _ b: Int32, _ c: Int32) { m.triangles.append(SIMD3(a, b, c)) }
        for t in topTris { tri(v(t.x, 0), v(t.y, 0), v(t.z, 0)) }
        for t in pocketTris { tri(v(t.x, 1), v(t.y, 1), v(t.z, 1)) }
        for t in bottomTris { tri(v(t.x, 2), v(t.z, 2), v(t.y, 2)) }

        // A wall on a→b (solid to its left) from level `lo` up to `hi`.
        func wall(_ a: Int, _ b: Int, lo: Int, hi: Int) {
            tri(v(a, lo), v(b, lo), v(b, hi))
            tri(v(a, lo), v(b, hi), v(a, hi))
        }
        // Where the outline meets the pocket the full-height wall has a corner at the floor's level.
        let crossings = O.count + Q.count
        func isCrossing(_ i: Int) -> Bool { hasPocket && i >= crossings && i < routEnd - rims.reduce(0) { $0 + $1.ids.count } }
        for (a, b) in ov.oOut {
            switch (isCrossing(a), isCrossing(b)) {
            case (false, false): wall(a, b, lo: 2, hi: 0)
            case (false, true):
                tri(v(a, 2), v(b, 2), v(b, 1)); tri(v(a, 2), v(b, 1), v(b, 0)); tri(v(a, 2), v(b, 0), v(a, 0))
            case (true, false):
                tri(v(a, 2), v(b, 2), v(a, 1)); tri(v(a, 1), v(b, 2), v(b, 0)); tri(v(a, 1), v(b, 0), v(a, 0))
            case (true, true):
                wall(a, b, lo: 2, hi: 1); wall(a, b, lo: 1, hi: 0)
            }
        }
        if hasPocket {
            for (a, b) in ov.oIn { wall(a, b, lo: 2, hi: 1) }
            for (a, b) in ov.qIn { wall(b, a, lo: 1, hi: 0) }
        }
        for (n, rim) in rims.enumerated() {
            let ids = rim.ids
            let flat = Geometry2D.triangulate(outer: ids.map { pts[$0] }, holes: [])
            guard flat.count == ids.count - 2 else { return nil }
            for t in flat { tri(v(ids[Int(t.x)], 3 + n), v(ids[Int(t.y)], 3 + n), v(ids[Int(t.z)], 3 + n)) }
            for k in ids.indices { wall(ids[(k + 1) % ids.count], ids[k], lo: 3 + n, hi: 0) }
        }
        for i in open { for (a, b) in hole(drills[i]) { wall(a, b, lo: 2, hi: 0) } }
        for (n, b) in backs.enumerated() {
            let ledge = cavityLevel + 2 * n, ceiling = ledge + 1
            guard let roof = ov.fill(forward(b.inner) + b.c.holes.flatMap { hole(drills[$0]) }) else { return nil }
            for t in roof { tri(v(t.x, ceiling), v(t.z, ceiling), v(t.y, ceiling)) }
            for i in b.c.holes { for (p, q) in hole(drills[i]) { wall(p, q, lo: ceiling, hi: 0) } }
            if b.c.recess > 0 {
                guard let shelf = ov.fill(forward(b.cover) + hole(b.inner)) else { return nil }
                for t in shelf { tri(v(t.x, ledge), v(t.z, ledge), v(t.y, ledge)) }
                for (p, q) in hole(b.cover) { wall(p, q, lo: 2, hi: ledge) }
                for (p, q) in hole(b.inner) { wall(p, q, lo: ledge, hi: ceiling) }
            } else {
                for (p, q) in hole(b.inner) { wall(p, q, lo: 2, hi: ceiling) }
            }
        }
        return m.isWatertight ? m : nil
    }

    /// `ring` with a point added wherever the segment a–b crosses one of its edges.
    static func creased(_ ring: [P], _ a: P, _ b: P) -> [P] {
        let d = b - a
        var out: [P] = []
        for i in 0..<ring.count {
            let p = ring[i], e = ring[(i + 1) % ring.count] - p
            out.append(p)
            let den = d.x * e.y - d.y * e.x
            guard abs(den) > 1e-12 else { continue }
            let w = p - a
            let t = (w.x * e.y - w.y * e.x) / den, u = (w.x * d.y - w.y * d.x) / den
            let margin = 0.02 / max(0.02, simd_length(e))
            if t > -1e-6, t < 1 + 1e-6, u > margin, u < 1 - margin { out.append(p + e * u) }
        }
        return out
    }

    /// Splits every interior edge that crosses the segment a–b, so the bevel's line is made of mesh edges.
    static func split(_ tris: inout [SIMD3<Int>], _ pts: inout [P], along a: P, _ b: P) {
        func key(_ i: Int, _ j: Int) -> UInt64 { UInt64(i) << 32 | UInt64(j) }
        func third(_ t: SIMD3<Int>, _ i: Int, _ j: Int) -> Int { t.x != i && t.x != j ? t.x : t.y != i && t.y != j ? t.y : t.z }
        let d = b - a, len = simd_length(d)
        guard len > 1e-6 else { return }
        let u = d / len, n = P(-u.y, u.x)
        while true {
            var map: [UInt64: Int] = [:]
            for (k, t) in tris.enumerated() { for (i, j) in [(t.x, t.y), (t.y, t.z), (t.z, t.x)] { map[key(i, j)] = k } }
            var touched = Set<Int>(), changed = false
            for k in tris.indices {
                for (i, j) in [(tris[k].x, tris[k].y), (tris[k].y, tris[k].z), (tris[k].z, tris[k].x)] {
                    if touched.contains(k) { break }
                    let si = simd_dot(pts[i] - a, n), sj = simd_dot(pts[j] - a, n)
                    guard si > 0.02, sj < -0.02, let o = map[key(j, i)], !touched.contains(o) else { continue }
                    let m = pts[i] + (pts[j] - pts[i]) * (si / (si - sj))
                    let along = simd_dot(m - a, u)
                    guard along > -0.02, along < len + 0.02 else { continue }
                    let c = third(tris[k], i, j), e = third(tris[o], i, j)
                    let id = pts.count
                    pts.append(m)
                    touched.insert(k); touched.insert(o)
                    tris[k] = SIMD3(i, id, c); tris.append(SIMD3(id, j, c))
                    tris[o] = SIMD3(j, id, e); tris.append(SIMD3(id, i, e))
                    changed = true
                }
            }
            if !changed { return }
        }
    }

    /// Makes a face fine enough to carve: interior edges are flipped toward well-shaped triangles, then those longer
    /// than `maxLen` across the carved area are split. Boundary edges are left alone, so the walls still meet them.
    static func refine(_ tris: inout [SIMD3<Int>], _ pts: inout [P], maxLen: Double = 4, active: (P) -> Bool) {
        func key(_ a: Int, _ b: Int) -> UInt64 { UInt64(a) << 32 | UInt64(b) }
        func third(_ t: SIMD3<Int>, _ a: Int, _ b: Int) -> Int { t.x != a && t.x != b ? t.x : t.y != a && t.y != b ? t.y : t.z }
        func edges(_ t: SIMD3<Int>) -> [(Int, Int)] { [(t.x, t.y), (t.y, t.z), (t.z, t.x)] }
        func owners() -> [UInt64: Int] {
            var map: [UInt64: Int] = [:]
            map.reserveCapacity(tris.count * 3)
            for (i, t) in tris.enumerated() { for (a, b) in edges(t) { map[key(a, b)] = i } }
            return map
        }
        /// True when `d` lies inside the circle through `a`, `b`, `c` (counter-clockwise).
        func inCircle(_ a: P, _ b: P, _ c: P, _ d: P) -> Bool {
            let x = a - d, y = b - d, z = c - d
            let det = simd_length_squared(x) * (y.x * z.y - y.y * z.x) - simd_length_squared(y) * (x.x * z.y - x.y * z.x)
                + simd_length_squared(z) * (x.x * y.y - x.y * y.x)
            return det > 1e-7
        }
        func flips() {
            for _ in 0..<80 {
                let map = owners()
                var touched = Set<Int>(), changed = false
                for i in tris.indices where !touched.contains(i) {
                    for (a, b) in edges(tris[i]) {
                        guard let j = map[key(b, a)], !touched.contains(j) else { continue }
                        let c = third(tris[i], a, b), d = third(tris[j], a, b)
                        let pa = pts[a], pb = pts[b], pc = pts[c], pd = pts[d]
                        // Only where the two make a convex quad, and the other diagonal is better.
                        guard Geometry2D.cross(pc, pa, pd) > 1e-9, Geometry2D.cross(pd, pb, pc) > 1e-9, inCircle(pa, pb, pc, pd),
                              map[key(c, d)] == nil, map[key(d, c)] == nil else { continue }
                        tris[i] = SIMD3(c, a, d); tris[j] = SIMD3(d, b, c)
                        touched.insert(i); touched.insert(j); changed = true
                        break
                    }
                }
                if !changed { return }
            }
        }
        flips()
        var carved: [UInt64: Bool] = [:]
        for _ in 0..<40 {
            let map = owners()
            var cands: [(Double, Int, Int)] = []
            for t in tris {
                for (a, b) in edges(t) where a < b && map[key(b, a)] != nil {
                    let l = simd_distance(pts[a], pts[b])
                    guard l > maxLen else { continue }
                    let k = key(a, b)
                    let on = carved[k] ?? [0.0, 0.25, 0.5, 0.75, 1].contains { active(pts[a] + (pts[b] - pts[a]) * $0) }
                    carved[k] = on
                    if on { cands.append((l, a, b)) }
                }
            }
            if cands.isEmpty { break }
            cands.sort { $0.0 > $1.0 }
            var touched = Set<Int>()
            for (_, a, b) in cands {
                guard let i = map[key(a, b)], let j = map[key(b, a)], !touched.contains(i), !touched.contains(j) else { continue }
                let c = third(tris[i], a, b), d = third(tris[j], a, b)
                let m = pts.count
                pts.append((pts[a] + pts[b]) / 2)
                touched.insert(i); touched.insert(j)
                tris[i] = SIMD3(a, m, c); tris.append(SIMD3(m, b, c))
                tris[j] = SIMD3(b, m, d); tris.append(SIMD3(m, a, d))
            }
            flips()
        }
    }
}
