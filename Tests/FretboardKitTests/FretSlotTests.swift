import Testing
import simd
@testable import FretboardKit

private func slotSettings(_ configure: (inout CNCSettings) -> Void = { _ in }) -> CNCSettings {
    var s = CNCSettings()
    s.fretSlots.enabled = true
    configure(&s)
    return s
}

@Test func fretSlotsAreOptional() {
    let L = FretboardLayout(FretboardParameters())
    #expect(FretSlotToolpath.generate(layout: L, settings: CNCSettings()) == nil)
    #expect(FretSlotToolpath.pockets(L, FretSlotSettings()).isEmpty)
}

@Test func fretSlotDefaultsSuitFW57110() {
    let f = FretSlotSettings()
    #expect(f.kerf == 0.6 && f.bitDiameter == 0.6)
    #expect(abs(f.depth - (1.91 + 0.75)) < 1e-9)
    #expect(f.edgeStop == 1.5)
}

@Test(arguments: [false, true])
func fretSlotsStopShortOfTheEdgeAndFollowTheSurface(fender: Bool) throws {
    var p = FretboardParameters()
    p.fenderNut = fender
    let L = FretboardLayout(p)
    let s = slotSettings()
    let f = s.fretSlots
    #expect(s.validate(for: p).isEmpty)
    let job = try #require(FretSlotToolpath.generate(layout: L, settings: s))
    let off = p.thickness - s.stockThickness
    let cuts = job.toolpath.moves.filter { $0.kind == .cut }
    #expect(cuts.allSatisfy { $0.op == .fretSlots })
    let frets = Set((1...p.fretCount).map { L.fretX($0) })
    var reached = Set<Double>()
    for m in cuts {
        // Every cut is on a fret line, inside the slot ends, and never below the curved floor.
        #expect(frets.contains(m.to.x))
        let hw = L.outlineHalfWidth(at: m.to.x)
        #expect(abs(m.to.y) <= hw - f.edgeStop - f.kerf / 2 + 1e-9)
        let below = L.topZ(x: m.to.x, y: m.to.y) + off - m.to.z
        #expect(below >= -1e-9 && below <= f.depth + 1e-9)
        if abs(below - f.depth) < 1e-9 { reached.insert(m.to.x) }
    }
    #expect(reached.count == p.fretCount)
    // Full depth at the slot ends too, where the radius has dropped the surface: the floor is not flat.
    let floorZs = cuts.filter { abs(L.topZ(x: $0.to.x, y: $0.to.y) + off - $0.to.z - f.depth) < 1e-9 }.map(\.to.z)
    #expect((floorZs.max()! - floorZs.min()!) > 0.3)
    // No straight plunge below the surface: every downward move below the surface also travels in Y.
    var prev = job.toolpath.start
    for m in job.toolpath.moves {
        if m.kind == .cut, m.to.z < L.topZ(x: m.to.x, y: m.to.y) + off - 1e-6, m.to.z < prev.z - 1e-9 {
            #expect(abs(m.to.y - prev.y) > 1e-6)
        }
        prev = m.to
    }
    #expect(job.header.contains { $0.contains("TOOL CHANGE") })
}

@Test func fretSlotPathDoesNotDependOnTheBit() throws {
    let L = FretboardLayout(FretboardParameters())
    let a = try #require(FretSlotToolpath.generate(layout: L, settings: slotSettings { $0.fretSlots.bitDiameter = 0.5 }))
    let b = try #require(FretSlotToolpath.generate(layout: L, settings: slotSettings { $0.fretSlots.bitDiameter = 0.6 }))
    #expect(a.toolpath.moves.map(\.to) == b.toolpath.moves.map(\.to))
}

@Test func fretSlotsTooDeepAreRejected() {
    let p = FretboardParameters()
    let s = slotSettings { $0.fretSlots.tangDepth = p.thickness }
    #expect(!s.validate(for: p).isEmpty)
    #expect(FretSlotToolpath.generate(layout: FretboardLayout(p), settings: s) == nil)
}

@Test func fretSlotsSplitAroundTheSpokeWheelCutout() {
    var p = FretboardParameters()
    p.hasSpokeWheelTrussRod = true
    let L = FretboardLayout(p)
    var f = FretSlotSettings(); f.enabled = true
    for s in FretSlotToolpath.segments(L, f) where s.x - f.kerf / 2 < L.notchDepth {
        #expect(min(abs(s.y0), abs(s.y1)) >= L.notchHalfWidth + f.edgeStop + f.kerf / 2 - 1e-9)
    }
}

@Test func fretSlotsAreCutIntoTheMesh() {
    let L = FretboardLayout(FretboardParameters())
    var f = FretSlotSettings(); f.enabled = true
    let pockets = MeshBuilder.fretSlotPockets(L, f, avoiding: [])
    #expect(pockets.count == L.params.fretCount)
    let plain = MeshBuilder.build(L)
    let m = MeshBuilder.build(L, pockets: pockets)
    #expect(m.isWatertight)
    let removed = plain.volume - m.volume
    // Each slot: about kerf x length x depth.
    let expected = FretSlotToolpath.segments(L, f).reduce(0.0) { $0 + ($1.y1 - $1.y0 + f.kerf) * f.kerf * f.depth }
    #expect(abs(removed - expected) < expected * 0.05)
}
