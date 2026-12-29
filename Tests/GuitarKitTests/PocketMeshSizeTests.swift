import Foundation
import Testing
import simd
@testable import GuitarKit

/// The board in the Designer is rebuilt on every change, so markers and fret slots have to be cut into it quickly, and
/// without making a mesh that is slow to show. 3.1.0 made 1.3 million triangles of a slotted board.
@Suite struct PocketMeshSizeTests {
    struct Setup: Sendable, CustomTestStringConvertible {
        var testDescription: String
        var mode: MarkerMode
        var slots: Bool
    }
    @Test(arguments: [Setup(testDescription: "slots", mode: .none, slots: true), Setup(testDescription: "dots", mode: .dots, slots: false),
                      Setup(testDescription: "dots, inlay and slots", mode: .dotsAndInlay, slots: true)])
    func pocketsAddFewTriangles(_ s: Setup) throws {
        var p = FretboardParameters(); ReferenceToolpathTests.shop(&p)
        let L = FretboardLayout(p)
        let m = try ReferenceToolpathTests.markers(s.mode)
        var pockets = s.mode == .none ? [] : m.pockets(L, inlayCutter: 0.9)
        #expect(pockets.isEmpty || m.validate(L, inlayCutter: 0.9, pockets: pockets).isEmpty)
        if s.slots {
            var f = FretSlotSettings(); f.enabled = true
            pockets += MeshBuilder.fretSlotPockets(L, f, avoiding: pockets)
        }
        let plain = MeshBuilder.build(L)
        let start = Date()
        let cut = MeshBuilder.build(L, pockets: pockets)
        let took = Date().timeIntervalSince(start)
        print("MESHSIZE \(s.testDescription): \(plain.triangleCount) -> \(cut.triangleCount) triangles, \(String(format: "%.2f", took)) s, volume \(plain.volume - cut.volume)")
        #expect(cut.triangleCount < plain.triangleCount + 100_000)
        #expect(cut.isWatertight)
        // What was taken out is the pockets' own volume: area times depth, within what the polygons round off.
        let want = pockets.reduce(0.0) { sum, k in
            let area = abs(k.rings.map { Geometry2D.signedArea($0) }.max(by: { abs($0) < abs($1) }) ?? 0)
            let c = k.rings[0].reduce(.zero, +) / Double(k.rings[0].count)
            return sum + area * (L.topZ(x: c.x, y: c.y) - k.floorZ(L, c.x, c.y))
        }
        if s.mode != .dotsAndInlay { #expect(abs((plain.volume - cut.volume) - want) < want * 0.03) }
    }
}
