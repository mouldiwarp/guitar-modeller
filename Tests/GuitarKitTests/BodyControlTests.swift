import Foundation
import Testing
import simd
@testable import GuitarKit

struct BodyControlTests {
    typealias P = SIMD2<Double>
    let T = BodyFeatureTests()
    var layout: FretboardLayout { T.layout }

    func fitted(_ kinds: [BodyControl.Kind], bassSide: Double, cavity: Bool = true) -> BodyShape {
        var s = T.shape
        s[.neck] = .standard(.neck, .humbucker, board: layout)
        s[.bridge] = .standard(.bridge, .humbucker, board: layout)
        if cavity { s.cavity = ControlCavity() }
        for k in kinds {
            let blocked = (s.pickups ?? []).map { $0.ring(board: layout, bassSide: bassSide) }
                + [NeckPocketToolpath.region(board: layout, neck: T.neck, T.pocket, body: s)]
            let at = s.placeForControl(k, board: layout, blocked: blocked, bassSide: bassSide)
            s.controls = (s.controls ?? []) + [BodyControl(k, at: at)]
        }
        return s
    }
    func build(_ s: BodyShape, _ bassSide: Double) -> (mesh: IndexedMesh, warnings: [String]) {
        s.build(board: layout, neck: T.neck, pocket: T.pocket, bassSide: bassSide)
    }
    func area(_ r: [P]) -> Double { abs(Geometry2D.signedArea(r)) }

    @Test(arguments: [1.0, -1.0]) func holesGoRightThrough(bassSide: Double) {
        let s = fitted([.volume, .tone, .toggle], bassSide: bassSide, cavity: false)
        var plain = s; plain.controls = nil
        let (m, warnings) = build(s, bassSide), p = build(plain, bassSide).mesh
        #expect(warnings.isEmpty, "\(warnings)")
        #expect(m.isWatertight)
        let holes = s.controls!.reduce(0) { $0 + area($1.ring) } * s.thickness
        #expect(abs(p.volume - m.volume - holes) < 0.5)
        for c in s.controls! {
            #expect(c.at.y * bassSide < 0 && c.hole == 6)
            let rim = m.vertices.filter { abs(simd_distance(P($0.x, $0.y), c.at) - 3) < 1e-6 }
            #expect(Set(rim.map { $0.z }) == [0, -s.thickness])
        }
    }

    @Test(arguments: [1.0, -1.0]) func theCavityIsCutBehindThem(bassSide: Double) throws {
        let s = fitted([.volume, .tone, .toggle], bassSide: bassSide), v = s.cavity!
        var plain = s; plain.controls = nil
        let (m, warnings) = build(s, bassSide), p = build(plain, bassSide).mesh
        #expect(warnings.isEmpty, "\(warnings)")
        #expect(m.isWatertight)
        let plan = s.controlPlan(outline: BodyGeometry.counterClockwise(s.outline()), blocked: [])
        #expect(plan.cavities.flatMap(\.drills).sorted() == [0, 1, 2])
        // The recess for the cover, the cavity on up to its roof, and the holes through that.
        var gone = s.controls!.reduce(0) { $0 + area($1.ring) } * v.roof
        for c in plan.cavities { gone += area(c.cover) * v.recess + area(c.inner) * (s.thickness - v.recess - v.roof) }
        #expect(abs(p.volume - m.volume - gone) < 1)
        for c in s.controls! {
            let rim = m.vertices.filter { abs(simd_distance(P($0.x, $0.y), c.at) - 3) < 1e-6 }
            #expect(Set(rim.map { $0.z }) == [0, -v.roof])
        }
    }

    @Test func controlsFarApartGetTheirOwnCavity() {
        var s = T.shape
        s.cavity = ControlCavity()
        s.controls = [BodyControl(.volume, at: P(-220, -80)), BodyControl(.tone, at: P(-255, -80)), BodyControl(.toggle, at: P(20, 90))]
        let ring = BodyGeometry.counterClockwise(s.outline())
        #expect(s.controlPlan(outline: ring, blocked: []).cavities.map(\.drills) == [[0, 1], [2]])
        #expect(build(s, 1).mesh.isWatertight && build(s, 1).warnings.isEmpty)
        s.cavity!.join = 400
        #expect(s.controlPlan(outline: ring, blocked: []).cavities.count == 1)
        // Never two that run into each other, however small `join` is.
        s.controls = [BodyControl(.volume, at: P(-220, -80)), BodyControl(.tone, at: P(-255, -80))]
        s.cavity!.join = 0
        #expect(s.controlPlan(outline: ring, blocked: []).cavities.count == 1)
    }

    @Test func whatCannotBeCutIsLeftOutAndSaid() {
        var s = T.shape
        s[.bridge] = .standard(.bridge, .humbucker, board: layout)
        s.cavity = ControlCavity()
        let pickup = s[.bridge]!.centre(board: layout)
        func check(_ at: P, _ word: String) {
            s.controls = [BodyControl(.volume, at: at)]
            let b = build(s, 1)
            #expect(b.mesh.isWatertight)
            #expect(b.warnings.contains { $0.contains(word) }, "\(at): \(b.warnings)")
        }
        check(P(-600, 0), "off the body")
        check(pickup, "pickup rout")
        check(pickup + P(0, -60), "Control cavity: it runs into")
        // Too near the edge for the cavity: the hole is still drilled, right through.
        let low = s.outline().filter { abs($0.x + 220) < 15 }.min { $0.y < $1.y }!
        check(P(low.x, low.y + 12), "too near the edge of the body")
        #expect(build(s, 1).mesh.vertices.contains { abs(simd_distance(P($0.x, $0.y), s.controls![0].at) - 3) < 1e-6 && $0.z == -45 })
        s.controls = [BodyControl(.volume, at: P(-220, -80)), BodyControl(.tone, at: P(-221, -80))]
        #expect(build(s, 1).warnings.contains { $0.contains("on top of another") })
        #expect(build(s, 1).mesh.isWatertight)
    }

    @Test(arguments: [0.0, 2.5]) func theCavityStandsUpToTheCarves(recess: Double) {
        var s = T.shape
        s.forearm = .forearm; s.belly = .belly
        s.cavity = ControlCavity(); s.cavity!.recess = recess
        // On the bass side, under both carves.
        s.controls = [BodyControl(.volume, at: P(-235, 95)), BodyControl(.tone, at: P(-200, 85), hole: 9.5)]
        let b = build(s, 1)
        #expect(b.mesh.isWatertight)
        #expect(b.warnings.contains { $0.hasPrefix("Control cavity") }, "\(b.warnings)")
        #expect(b.mesh.volume < T.build(T.shape).volume - 30_000)
    }

    @Test func controlsGoAlongWithTheBody() {
        var s = fitted([.volume], bassSide: 1)
        let at = s.controls![0].at, first = s.points[0]
        s.slide(by: P(7, 0))
        #expect(s.controls![0].at == at + P(7, 0) && s.points[0] == first + P(7, 0))
    }

    // MARK: Cavity shaped by hand

    @Test func handlesKeepTheAutomaticShape() {
        for c in [[P(0, 0)], [P(0, 0), P(38, 0)], [P(0, 0), P(38, 10), P(80, -15)], [P(0, 0), P(60, 0), P(30, 50)]] {
            for reach in [10.0, 19, 45] {
                let wall = ControlCavity.band(c, reach), h = ControlCavity.handles(for: wall), curve = ControlCavity.wall(h)
                #expect(h.count <= 20 && curve.allSatisfy { Geometry2D.ringDistance(wall, $0) < 1 }, "\(c) \(reach) \(h.count)")
                #expect(abs(area(curve) - area(wall)) < area(wall) * 0.02)
            }
        }
    }

    @Test(arguments: [1.0, -1.0], [0.0, 2.5]) func aCavityShapedByHandIsCut(bassSide: Double, recess: Double) throws {
        var s = fitted([.volume, .tone, .blade], bassSide: bassSide)
        s.cavity!.recess = recess
        let ring = BodyGeometry.counterClockwise(s.outline())
        let auto = s.controlPlan(outline: ring, blocked: []).cavities[0]
        var h = ControlCavity.handles(for: auto.inner)
        let middle = h.reduce(P.zero, +) / Double(h.count)
        // One handle pushed in, so the wall bends inward there, and one pulled out.
        let far = h.indices.max { simd_distance(h[$0], middle) < simd_distance(h[$1], middle) }!
        h[far] += simd_normalize(h[far] - middle) * 6
        let near = h.indices.min { simd_distance(h[$0], middle) < simd_distance(h[$1], middle) }!
        h[near] += simd_normalize(middle - h[near]) * 5
        s.cavityShapes = [h]
        let plan = s.controlPlan(outline: ring, blocked: [])
        #expect(plan.cavities.count == 1 && plan.cavities[0].shape == 0 && plan.cavities[0].drills.count == 3)
        let c = plan.cavities[0], v = s.cavity!
        if recess > 0 { #expect(c.cover.allSatisfy { abs(Geometry2D.ringDistance(c.inner, $0) - v.ledge) < 0.1 }) }
        let b = build(s, bassSide)
        #expect(b.warnings.isEmpty && b.mesh.isWatertight, "\(b.warnings)")
        var plain = s; plain.controls = nil
        let cut = s.controls!.flatMap(\.rings).reduce(0) { $0 + area($1) }
        let gone = cut * v.roof + area(c.cover) * recess + area(c.inner) * (s.thickness - recess - v.roof)
        #expect(abs(build(plain, bassSide).mesh.volume - b.mesh.volume - gone) < 1)
        #expect(try JSONDecoder().decode(BodyShape.self, from: JSONEncoder().encode(s)) == s)
        // It stays put when a control moves, goes along with the body, and goes when its controls do.
        s.controls![0].at.x += 1
        #expect(s.controlPlan(outline: ring, blocked: []).cavities[0].inner == c.inner)
        s.slide(by: P(7, 0))
        #expect(s.cavityShapes![0][0] == h[0] + P(7, 0))
        for k in s.controls! { #expect(s.cavityShapes != nil); s.removeControl(k.id) }
        #expect(s.controls == nil && s.cavityShapes == nil)
    }

    @Test func aHandShapeThatCannotBeCutIsLeftOutAndSaid() {
        var s = T.shape
        s.cavity = ControlCavity()
        s.controls = [BodyControl(.volume, at: P(-220, -80)), BodyControl(.tone, at: P(-255, -80))]
        let good = ControlCavity.handles(for: ControlCavity.band([P(-220, -80), P(-255, -80)], 19))
        func check(_ word: String?, _ change: (inout BodyShape) -> Void) {
            var t = s; t.cavityShapes = [good]; change(&t)
            let b = build(t, 1)
            #expect(b.mesh.isWatertight)
            if let word { #expect(b.warnings.contains { $0.contains(word) }, "\(word): \(b.warnings)") } else { #expect(b.warnings.isEmpty, "\(b.warnings)") }
        }
        check(nil) { _ in }
        check("crosses itself") { $0.cavityShapes![0].swapAt(0, good.count / 2) }
        check("too near the edge") { $0.cavityShapes![0] = good.map { P(-237, -80) + ($0 - P(-237, -80)) * 3 } }
        check("only partly inside") { $0.controls![0].at = P(-201, -80) }
        check("runs into another cavity") { $0.controls!.append(BodyControl(.toggle, at: P(-170, -80))) }
        check(nil) { $0.controls!.append(BodyControl(.toggle, at: P(20, 90))) }
        // Two hand shapes on top of each other.
        check("runs into another cavity") { $0.cavityShapes!.append(good) }
    }

    @Test(arguments: [1.0, -1.0]) func newControlsKeepClearOfAHandShape(bassSide: Double) {
        var s = fitted([.volume, .tone], bassSide: bassSide)
        let plan = s.controlPlan(outline: BodyGeometry.counterClockwise(s.outline()), blocked: [])
        s.cavityShapes = plan.cavities.map { ControlCavity.handles(for: $0.inner) }
        let blocked = (s.pickups ?? []).map { $0.ring(board: layout, bassSide: bassSide) }
            + [NeckPocketToolpath.region(board: layout, neck: T.neck, T.pocket, body: s)]
        s.controls!.append(BodyControl(.toggle, at: s.placeForControl(.toggle, board: layout, blocked: blocked, bassSide: bassSide)))
        let b = build(s, bassSide)
        #expect(b.mesh.isWatertight && b.warnings.isEmpty, "\(b.warnings) \(s.controls!.map(\.at))")
    }

    // MARK: Half circles for the cover

    func plan(_ s: BodyShape) -> ControlPlan { s.controlPlan(outline: BodyGeometry.counterClockwise(s.outline()), blocked: []) }

    @Test(arguments: [false, true]) func halfCirclesStandInTheCavity(byHand: Bool) throws {
        var s = T.shape
        s.cavity = ControlCavity()
        s.cavity!.reach = 25
        s.controls = [BodyControl(.volume, at: P(-200, -60)), BodyControl(.tone, at: P(-250, -60))]
        if byHand { s.shapeCavity(ControlCavity.handles(for: plan(s).cavities[0].inner), as: nil) }
        let before = build(s, 1), wall = plan(s).cavities[0].inner, cover = plan(s).cavities[0].cover
        // On the straight sides, an end, and near another so that the two overlap.
        for p in [P(-222, -30), P(-290, -60), P(-229, -30), P(-225, -100)] { #expect(s.addLug(near: p, plan(s)) != nil) }
        let q = plan(s), b = build(s, 1)
        #expect(q.lugs.count == 4 && q.lugs.allSatisfy { $0.problem == nil && Geometry2D.ringDistance(wall, $0.at) < 1e-6 && Geometry2D.contains(wall, $0.grip) && $0.lug.radius == 10 })
        #expect(b.mesh.isWatertight && b.warnings.isEmpty, "\(b.warnings)")
        // The cover keeps its shape; the wood stands up to the ledge.
        #expect(q.cavities[0].cover == cover && q.cavities[0].wall == wall)
        #expect(abs(b.mesh.volume - before.mesh.volume - (area(wall) - area(q.cavities[0].inner)) * (45 - 2.5 - 6)) < 1)
        #expect(b.mesh.vertices.contains { abs($0.z + 42.5) < 1e-6 && simd_distance(P($0.x, $0.y), q.lugs[0].at) < 10.1 && Geometry2D.contains(wall, P($0.x, $0.y)) })
        var one = s; one.coverLugs = [s.coverLugs![0]]
        #expect(abs(area(wall) - area(plan(one).cavities[0].inner) - .pi * 50) < (byHand ? 4 : 1))
        one.coverLugs![0].radius = 15
        #expect(abs(area(wall) - area(plan(one).cavities[0].inner) - .pi * 112.5) < (byHand ? 8 : 1))
        #expect(try JSONDecoder().decode(BodyShape.self, from: JSONEncoder().encode(s)) == s)
        #expect(s.planLines(board: layout, bassSide: 1).first { $0.layer == "CONTROL_CAVITY" }!.points == q.cavities[0].inner)
        // They go along with an automatic cavity and its body.
        let was = q.lugs.map(\.at)
        var t = s
        t.slide(by: P(9, 0))
        #expect(zip(plan(t).lugs, was).allSatisfy { simd_distance($0.at, $1 + P(9, 0)) < 1e-6 })
        t = s
        for i in t.controls!.indices { t.controls![i].at += P(6, -5) }
        #expect(zip(plan(t).lugs, was).allSatisfy { simd_distance($0.at, $1 + (byHand ? P(0, 0) : P(6, -5))) < 1e-6 })
        t = s; t.automaticCavities()
        #expect(t.coverLugs!.allSatisfy { $0.control != nil } && zip(plan(t).lugs, was).allSatisfy { simd_distance($0.at, $1) < 1.5 })
        t.moveLug(t.coverLugs![0].id, near: P(-220, -95), plan(t))
        #expect(plan(t).lugs[0].at.y < -80)
        t.removeControl(t.controls![0].id)
        #expect(t.coverLugs?.count == 4 && build(t, 1).mesh.isWatertight)
        t.removeControl(t.controls![0].id)
        #expect(t.coverLugs == nil)
    }

    @Test func halfCirclesFitAllRoundAnyWall() {
        var s = T.shape
        s.cavity = ControlCavity()
        s.controls = [BodyControl(.volume, at: P(-200, -60)), BodyControl(.tone, at: P(-235, -50)), BodyControl(.blade, at: P(-215, -30))]
        let wall = plan(s).cavities[0].inner
        for (n, p) in Geometry2D.densify(ring: wall, maxLen: 1).enumerated() {
            for r in [3.0, 10, 20] {
                guard let left = CoverLug.standing(p, r, in: wall) else { Issue.record("no join at \(p) \(r)"); continue }
                #expect(area(left) < area(wall))
                if n % 10 == 0 { #expect(ControlCavity.circle(p, r - 0.1, sides: 24).allSatisfy { !Geometry2D.contains(left, $0) }) }
            }
        }
    }

    @Test(arguments: [19.0, 26]) func halfCirclesKeepClearOfTheComponents(reach: Double) {
        var s = T.shape
        s.cavity = ControlCavity(); s.cavity!.reach = reach
        s.controls = [BodyControl(.volume, at: P(-200, -60)), BodyControl(.tone, at: P(-245, -60)), BodyControl(.blade, at: P(-130, -70)), BodyControl(.toggle, at: P(-222, -25))]
        #expect(Geometry2D.bounds([s.controls![0].component]).max.x == -187.5)
        s.addLug(near: P(-222, -95), plan(s))
        let id = s.coverLugs![0].id
        // Dragged anywhere, it ends up at least its radius and the gap from every part.
        for a in stride(from: 0.0, to: 360, by: 15) {
            for far in [20.0, 60, 150] {
                s.moveLug(id, near: P(-190, -55) + P(cos(a * .pi / 180), sin(a * .pi / 180)) * far, plan(s))
                let q = plan(s), l = q.lugs[0]
                #expect(l.problem == nil, "\(a) \(far): \(l.problem ?? "")")
                for c in s.controls! {
                    #expect(!Geometry2D.contains(c.component, l.at) && Geometry2D.ringDistance(c.component, l.at) >= 11.4)
                    #expect(c.component.allSatisfy { simd_distance($0, l.at) > 11.4 })
                }
            }
        }
        #expect(build(s, 1).mesh.isWatertight)
        // A pot moved up against it later: the wood is left out, not the pot's room.
        s.coverLugs = [CoverLug(at: plan(s).lugs[0].at)]
        let at = s.coverLugs![0].at
        s.controls![1].at = at + simd_normalize(P(-190, -55) - at) * 15
        #expect(plan(s).lugs[0].problem != nil || plan(s).lugs.allSatisfy { l in s.controls!.allSatisfy { Geometry2D.ringDistance($0.component, l.at) >= 11.4 } })
    }

    @Test func aHalfCircleThatCannotStandIsLeftOutAndSaid() {
        var s = T.shape
        s.cavity = ControlCavity()
        s.controls = [BodyControl(.volume, at: P(-200, -60)), BodyControl(.tone, at: P(-270, -60))]
        s.addLug(near: P(-235, -30), plan(s))
        func check(_ word: String?, _ change: (inout BodyShape) -> Void) {
            var t = s; change(&t)
            let b = build(t, 1)
            #expect(b.mesh.isWatertight && (word.map { w in b.warnings.contains { $0.contains(w) } } ?? b.warnings.isEmpty), "\(word ?? "none"): \(b.warnings)")
        }
        check(nil) { _ in }
        check(nil) { $0.cavity!.recess = 0 }
        check("too close to the volume pot") { $0.controls![0].at.x -= 25; $0.coverLugs![0].control = nil; $0.coverLugs![0].at = P(-225, -30) }
        check("There is room for a radius of") { $0.coverLugs![0].radius = 30 }
        // No room anywhere: one pot, and the wall 19 mm from its middle.
        check("too close to the tone pot") { $0.controls!.removeFirst(); $0.coverLugs = nil; $0.addLug(near: P(-270, -30), plan($0)) }
        check("in two") { $0.coverLugs![0].radius = 20; $0.addLug(near: P(-235, -90), plan($0)) }
    }

    // MARK: Blade switch

    @Test(arguments: [0.0, 25, -60, 90], [true, false]) func aBladeSwitchGetsASlot(angle: Double, cavity: Bool) {
        var s = T.shape
        if cavity { s.cavity = ControlCavity() }
        var c = BodyControl(.blade, at: P(-225, -70)); c.angle = angle
        let b0 = build(s, 1).mesh.volume
        s.controls = [c]
        let b = build(s, 1), v = ControlCavity()
        #expect(b.warnings.isEmpty && b.mesh.isWatertight, "\(b.warnings)")
        #expect(c.rings.count == 3 && c.rings.allSatisfy { Geometry2D.signedArea($0) > 0 })
        // A 29 x 3 slot with round ends, and 3.5 mm holes 41.3 mm apart.
        #expect(abs(area(c.ring) - (26 * 3 + .pi * 2.25)) < 0.1)
        #expect(abs(simd_distance(c.screwPlaces[0], c.screwPlaces[1]) - 41.3) < 1e-9)
        let cut = c.rings.reduce(0) { $0 + area($1) }
        var gone = cut * s.thickness
        if cavity {
            let k = s.controlPlan(outline: BodyGeometry.counterClockwise(s.outline()), blocked: []).cavities[0]
            #expect(c.rings.joined().allSatisfy { Geometry2D.contains(k.inner, $0) && Geometry2D.ringDistance(k.inner, $0) > 5 })
            gone = cut * v.roof + area(k.cover) * v.recess + area(k.inner) * (s.thickness - v.recess - v.roof)
        }
        #expect(abs(b0 - b.mesh.volume - gone) < 1)
    }

    @Test(arguments: [1.0, -1.0]) func aBladeSwitchFindsRoomAndSwapsWithAToggle(bassSide: Double) throws {
        var s = fitted([.volume, .tone, .blade], bassSide: bassSide)
        #expect(build(s, bassSide).warnings.isEmpty && build(s, bassSide).mesh.isWatertight, "\(build(s, bassSide).warnings)")
        #expect(s.planLines(board: layout, bassSide: bassSide).filter { $0.layer == "CONTROL_HOLES" }.count == 5)
        #expect(try JSONDecoder().decode(BodyShape.self, from: JSONEncoder().encode(s)) == s)
        s.controls![2].become(.toggle)
        #expect(s.controls![2].hole == 6 && s.controls![2].rings.count == 1 && build(s, bassSide).mesh.isWatertight)
        s.controls![2].become(.blade)
        #expect(s.controls![2].hole == 3)
    }

    @Test func aBladeSwitchThatCannotBeCutIsLeftOutAndSaid() {
        var s = T.shape
        func warnings(_ change: (inout BodyControl) -> Void) -> [String] {
            var c = BodyControl(.blade, at: P(-225, -70)); change(&c)
            s.controls = [c]
            #expect(build(s, 1).mesh.isWatertight)
            return build(s, 1).warnings
        }
        #expect(warnings { $0.screws = 25 }.contains { $0.contains("screw holes run into its slot") })
        #expect(warnings { $0.at = P(-600, 0) }.contains { $0.contains("slot is not cut") })
        #expect(warnings { $0.screws = 0 }.isEmpty && s.controls![0].rings.count == 1)
        #expect(warnings { $0.length = 10; $0.hole = 20 }.isEmpty)
    }

    @Test(arguments: [0.0, 40]) func theBladeStandsInItsSlot(angle: Double) {
        var s = T.shape
        var c = BodyControl(.blade, at: P(-225, -70)); c.angle = angle
        s.controls = [c]
        let pts = HardwareModel(board: layout, strings: MarkerSettings().strings, body: s, neckZ: 5).controls(.black).flatMap(\.positions)
        #expect(!pts.isEmpty && pts.allSatisfy { $0.z >= 0 && $0.z < 30 && simd_distance(P($0.x, $0.y), c.at) < 26 })
        let low = pts.filter { $0.z < 0.01 }.map { P($0.x, $0.y) }
        #expect(low.allSatisfy { p in Geometry2D.contains(c.ring, p) || c.screwPlaces.contains { simd_distance($0, p) < 4 } })
    }

    @Test func bodiesSavedBeforeControlsStillOpen() throws {
        var json = try JSONSerialization.jsonObject(with: JSONEncoder().encode(fitted([.volume], bassSide: 1))) as! [String: Any]
        #expect(try JSONDecoder().decode(BodyShape.self, from: JSONSerialization.data(withJSONObject: json)) .controls?.count == 1)
        json["controls"] = nil; json["cavity"] = nil
        let old = try JSONDecoder().decode(BodyShape.self, from: JSONSerialization.data(withJSONObject: json))
        #expect(old.controls == nil && old.cavity == nil)
        #expect(old[.neck]!.corner == nil && old[.neck]!.cornerRadius == 3 && old[.neck]!.overall == 86)
        var h = try JSONSerialization.jsonObject(with: JSONEncoder().encode(Hardware())) as! [String: Any]
        h["knobs"] = nil
        #expect(try JSONDecoder().decode(Hardware.self, from: JSONSerialization.data(withJSONObject: h)).knobStyle == .black)
    }

    @Test func plansCarryTheControls() {
        let s = fitted([.volume, .tone], bassSide: 1)
        let layers = s.planLines(board: layout, bassSide: 1).map(\.layer)
        #expect(layers.filter { $0 == "CONTROL_HOLES" }.count == 2)
        #expect(layers.contains("CONTROL_CAVITY") && layers.contains("CAVITY_COVER"))
    }

    @Test(arguments: KnobStyle.allCases) func knobsSitOnTheTop(style: KnobStyle) {
        let s = fitted([.volume, .toggle], bassSide: BodyTrace.bassSideY)
        let parts = HardwareModel(board: layout, strings: MarkerSettings().strings, body: s, neckZ: 5).controls(style)
        #expect(parts.isEmpty == (style == .off))
        let pts = parts.flatMap(\.positions)
        #expect(pts.allSatisfy { p in p.z >= 0 && p.z < 30 && s.controls!.contains { simd_distance($0.at, P(p.x, p.y)) < 14 } })
        // Each covers its hole.
        if style != .off { for c in s.controls! { #expect(pts.contains { simd_distance(P($0.x, $0.y), c.at) > c.hole / 2 + 3 && $0.z < 3 && simd_distance(P($0.x, $0.y), c.at) < 14 }) } }
    }

    // MARK: Rout shape

    @Test(arguments: Pickup.Kind.allCases) func routsKeepTheirTypicalShape(kind: Pickup.Kind) {
        let r = Pickup(slot: .neck, kind: kind, fromSaddle: 0).shapeRing, b = Geometry2D.bounds([r])
        let want: P = switch kind { case .humbucker: P(40, 86); case .p90: P(36, 87); case .single: P(22, 86) }
        #expect(simd_distance(b.max - b.min, want) < 1e-6)
    }

    @Test func theRoutsShapeCanBeChanged() {
        var s = T.shape
        s[.bridge] = .standard(.bridge, .humbucker, board: layout)
        let plain = build(s, 1).mesh.volume
        for (corner, tab, long) in [(0.0, 13.0, 7.0), (3, 30, 10), (6, 13, 0), (60, 90, 25), (12, 2, 3)] {
            s[.bridge]!.corner = corner; s[.bridge]!.tabWidth = tab; s[.bridge]!.tabLength = long
            let b = build(s, 1)
            #expect(b.mesh.isWatertight && b.warnings.isEmpty, "\(corner) \(tab) \(long): \(b.warnings)")
            let r = s[.bridge]!.shapeRing, box = Geometry2D.bounds([r])
            #expect(abs(box.max.y - box.min.y - 72 - 2 * long) < 1e-6)
        }
        s[.neck] = .standard(.neck, .humbucker, board: layout)
        let place = s[.neck]!.fromSaddle
        s[.neck]!.copyShape(of: s[.bridge]!)
        #expect(s[.neck]!.corner == 12 && s[.neck]!.fromSaddle == place)
        s[.neck] = nil; s[.bridge]!.resetShape()
        #expect(abs(build(s, 1).mesh.volume - plain) < 1e-6)
    }
}
