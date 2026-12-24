import Testing
@testable import FretboardKit

@Test func endChamferIsFenderOnly() {
    var p = FretboardParameters()
    let gibson = FretboardLayout(p)
    #expect(gibson.endChamferLength == 0)
    #expect(gibson.topZ(x: gibson.xEnd, y: 0) == p.thickness)
    p.fenderNut = true
    let L = FretboardLayout(p)
    #expect(L.endChamferLength == 5)
    // Full height up to the chamfer, then down a straight slope to the bottom edge at the end.
    #expect(abs(L.topZ(x: L.endChamferStartX, y: 0) - p.thickness) < 1e-9)
    #expect(abs(L.topZ(x: L.xEnd - 2.5, y: 0) - p.thickness / 2) < 1e-9)
    #expect(L.topZ(x: L.xEnd, y: 0) == 0)
    #expect(L.topZ(x: L.xEnd + 3, y: 0) == 0)
    // The nut slot and the wall behind it are untouched.
    #expect(L.topZ(x: L.xNut + 4.5, y: 0) == p.thickness)
    #expect(abs(L.endChamferAngle - 54.46) < 0.1)
    p.fenderEndChamfer = 0
    #expect(FretboardLayout(p).topZ(x: L.xEnd, y: 0) == p.thickness)
}

@Test func endChamferMeshIsWatertight() {
    var p = FretboardParameters()
    p.fenderNut = true
    let L = FretboardLayout(p)
    for slot in [nil, NutSlotSettings()] {
        let m = MeshBuilder.build(L, nutSlot: slot)
        #expect(m.isWatertight)
        #expect(m.triangles.allSatisfy { $0.x != $0.y && $0.y != $0.z && $0.z != $0.x })
        // Every vertex lies on or under the chamfer plane.
        #expect(m.vertices.allSatisfy { $0.z <= max(0, (L.xEnd - $0.x) * L.endChamferSlope) + 1e-6 })
    }
    // The chamfer removes about half the end block: width × thickness × length / 2.
    var square = p; square.fenderEndChamfer = 0
    let removed = MeshBuilder.build(FretboardLayout(square)).volume - MeshBuilder.build(L).volume
    let hw = L.taperHalfWidth(at: L.xEnd)
    let expected = 2 * hw * p.thickness * 5 / 2
    #expect(abs(removed - expected) < expected * 0.12)
}

@Test func endChamferIsFinishedWithRampsAlongTheBoard() {
    var p = FretboardParameters()
    p.fenderNut = true
    let L = FretboardLayout(p)
    let s = CNCSettings()
    let tp = ToolpathGenerator.generate(layout: L, settings: s)
    let T = s.stockThickness
    let ramps = tp.moves.filter { $0.op == .finishChamfer && $0.kind == .cut }
    #expect(!ramps.isEmpty)
    // Lines along X, side by side 0.5 mm apart across the whole end of the board.
    let ys = Set(ramps.map { Int(($0.to.y * 100).rounded()) })
    let hw = L.taperHalfWidth(at: L.xEnd)
    #expect(Double(ys.count) > 2 * hw / 0.5)
    #expect(ramps.contains { $0.to.z + T < p.thickness - 5 })
    // The cut follows the slope without gouging, and never goes below the outline's floor skin.
    for m in tp.moves where m.kind == .cut && [.finishChamfer, .finishSurface, .roughSurface].contains(m.op) {
        #expect(m.to.z + T >= L.topZ(x: m.to.x, y: m.to.y) - 1e-6)
        #expect(m.to.z >= -T + s.outlineFloorAllowance - 1e-9)
    }
    // Gibson boards get no chamfer pass.
    p.fenderNut = false
    #expect(!ToolpathGenerator.generate(layout: FretboardLayout(p), settings: s).moves.contains { $0.op == .finishChamfer })
}

@Test func endChamferMustLeaveTheNutSlotWall() {
    var p = FretboardParameters()
    p.fenderNut = true
    p.fenderEndChamfer = 5.3   // 10 − 5.3 − 4 = 0.7 mm of wall: allowed, with a warning
    #expect(NutSlotToolpath.validate(NutSlotSettings(), params: p).isEmpty)
    #expect(!NutSlotToolpath.warnings(NutSlotSettings(), params: p, cnc: CNCSettings()).isEmpty)
    p.fenderEndChamfer = 5.6   // 0.4 mm: refused
    #expect(!NutSlotToolpath.validate(NutSlotSettings(), params: p).isEmpty)
    p.fenderEndChamfer = 9.5
    #expect(!p.validate().isEmpty)
}
