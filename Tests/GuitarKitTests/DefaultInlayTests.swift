import CoreGraphics
import Foundation
import ImageIO
import Testing
@testable import GuitarKit

/// The bundled 12th-fret design has to work as it comes.
struct DefaultInlayTests {
    func artwork() throws -> InlayArtwork {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../Assets/default-inlay.png").standardized
        let source = try #require(CGImageSourceCreateWithURL(url as CFURL, nil)), cg = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
        let k = 600 / Double(max(cg.width, cg.height)), w = Int(Double(cg.width) * k), h = Int(Double(cg.height) * k)
        var bytes = [UInt8](repeating: 255, count: w * h)
        bytes.withUnsafeMutableBytes { buf in
            let ctx = CGContext(data: buf.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w,
                                space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)!
            ctx.setFillColor(gray: 1, alpha: 1)
            ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
            ctx.interpolationQuality = .high
            ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
        }
        return try #require(InlayTracer.trace(gray: bytes, width: w, height: h, options: .init()))
    }

    @Test(arguments: [56.0, 58], [MarkerMode.dotsAndInlay, .inlayOnly]) func itFitsAtItsDefaultSize(lastFret: Double, mode: MarkerMode) throws {
        var p = DefaultsFile().template.params, m = DefaultsFile().template.markers
        p.lastFretWidth = lastFret
        m.mode = mode
        m.inlay.artwork = try artwork()
        #expect(m.inlay.height == 50 && abs(m.inlay.width - 50 * m.inlay.artwork!.aspect) < 0.1)
        let L = FretboardLayout(p)
        #expect(m.validate(L, inlayCutter: DefaultsFile().template.inlay.cutterDiameter) == [])
        // The 58 mm it used to start at did not fit.
        m.inlay.height = 58; m.inlay.width = 58 * m.inlay.artwork!.aspect
        #expect(m.validate(L, inlayCutter: 0.9) != [])
    }

    @Test func aSizeInTheDefaultsIsKeptButTheOldFactoryOneIsNot() throws {
        var d = DefaultsFile()
        d.project.markers.inlay.width = 40; d.project.markers.inlay.height = 20
        #expect(try DefaultsFile.decode(d.encoded()).project.markers.inlay.height == 50)
        d.project.markers.inlay.height = 46
        #expect(try DefaultsFile.decode(d.encoded()).project.markers.inlay.height == 46)
    }
}
