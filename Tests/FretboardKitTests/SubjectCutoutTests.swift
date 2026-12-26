import XCTest
@testable import FretboardKit

final class SubjectCutoutTests: XCTestCase {
    func testRefineSnapsARoughMaskToThePicturesEdge() {
        let w = 120, h = 80
        // A dark block on a light ground; the rough mask overshoots its left edge by 2 px.
        func inside(_ i: Int, _ j: Int) -> Bool { i >= 40 && i < 90 && j >= 20 && j < 60 }
        var rgba = [UInt8](repeating: 255, count: w * h * 4)
        var rough = [Float](repeating: 0, count: w * h)
        for j in 0..<h {
            for i in 0..<w {
                let k = j * w + i
                let v: UInt8 = inside(i, j) ? 40 : 220
                rgba[k * 4] = v; rgba[k * 4 + 1] = v; rgba[k * 4 + 2] = v
                if i >= 38 && i < 90 && j >= 20 && j < 60 { rough[k] = 1 }
            }
        }
        let a = SubjectCutout.refine(rough, rgba: rgba, width: w, height: h)
        XCTAssertLessThan(a[40 * w + 38], 96)
        XCTAssertGreaterThan(a[40 * w + 42], 192)
        XCTAssertEqual(a[40 * w + 65], 255)
        XCTAssertEqual(a[5 * w + 5], 0)
    }

    func testCompositeFillsOutsideTheSubject() {
        let rgba: [UInt8] = [10, 20, 30, 255, 10, 20, 30, 255]
        let out = SubjectCutout.composite(rgba: rgba, alpha: [255, 0])
        XCTAssertEqual(out, [10, 20, 30, 255, 0, 177, 64, 255])
    }
}
