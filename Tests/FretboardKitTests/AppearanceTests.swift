import Testing
import Foundation
import simd
@testable import FretboardKit

struct AppearanceTests {
    @Test func savedWithTheProject() throws {
        var p = ProjectFile()
        p.appearance = try #require(Appearance.presets.first { $0.value.topWood != nil }).value
        let back = try ProjectFile.decode(p.encoded())
        #expect(back.appearance == p.appearance)
    }

    @Test func olderProjectsOpenWithTheDefaults() throws {
        var json = try #require(JSONSerialization.jsonObject(with: ProjectFile().encoded()) as? [String: Any])
        json["appearance"] = nil
        let p = try ProjectFile.decode(JSONSerialization.data(withJSONObject: json))
        #expect(p.appearance == Appearance())
    }

    @Test func maskFollowsTheEvenOddRule() {
        func square(_ r: Double) -> [SIMD2<Double>] { [SIMD2(-r, -r), SIMD2(r, -r), SIMD2(r, r), SIMD2(-r, r)] }
        let m = PlanMap.mask([square(5), square(2)])
        func at(_ x: Double, _ y: Double) -> UInt8 {
            m.bytes[Int((y - m.origin.y) / m.cell) * m.width + Int((x - m.origin.x) / m.cell)]
        }
        #expect(at(3.5, 0) == 255)
        #expect(at(0, 0) == 0)
        #expect(at(0, 3.5) == 255)
    }

    @Test func edgeDistanceGrowsInward() {
        let ring: [SIMD2<Double>] = [SIMD2(0, 0), SIMD2(100, 0), SIMD2(100, 100), SIMD2(0, 100)]
        let m = PlanMap.edgeDistance(ring)
        func mm(_ x: Double, _ y: Double) -> Double {
            Double(m.bytes[Int((y - m.origin.y) / m.cell) * m.width + Int((x - m.origin.x) / m.cell)]) / 2
        }
        #expect(abs(mm(50, 50) - 50) < 2)
        #expect(mm(3, 50) < 6)
    }
}
