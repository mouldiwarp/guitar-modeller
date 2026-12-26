import CoreImage
import CoreVideo
import Foundation
import simd
import Vision

/// Separates the guitar from its surroundings in an imported photo: Apple's on-device subject mask, then its edges
/// snapped to the edges in the picture. Nothing leaves the Mac and nothing is written to disk.
///
/// Pixels are row-major from the top-left; `rgba` is 4 bytes a pixel, a mask or alpha 1 byte a pixel.
public enum SubjectCutout {
    /// The flat colour a removed background is filled with (chroma green).
    public static let fill: SIMD3<UInt8> = SIMD3(0, 177, 64)

    /// The subject's alpha (255 = subject), or nil when no subject is found. With several, the largest.
    @available(macOS 14.0, *)
    public static func alpha(of image: CGImage, rgba: [UInt8]) throws -> [UInt8]? {
        let handler = VNImageRequestHandler(cgImage: image)
        let request = VNGenerateForegroundInstanceMaskRequest()
        try handler.perform([request])
        guard let result = request.results?.first, let largest = largestInstance(result.instanceMask) else { return nil }
        let buffer = try result.generateScaledMaskForImage(forInstances: IndexSet(integer: largest), from: handler)
        let w = image.width, h = image.height
        guard CVPixelBufferGetWidth(buffer) == w, CVPixelBufferGetHeight(buffer) == h,
              CVPixelBufferGetPixelFormatType(buffer) == kCVPixelFormatType_OneComponent32Float else { return nil }
        CVPixelBufferLockBaseAddress(buffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(buffer) else { return nil }
        let stride = CVPixelBufferGetBytesPerRow(buffer)
        var coarse = [Float](repeating: 0, count: w * h)
        for j in 0..<h {
            let row = (base + j * stride).assumingMemoryBound(to: Float.self)
            for i in 0..<w { coarse[j * w + i] = row[i] }
        }
        return refine(coarse, rgba: rgba, width: w, height: h)
    }

    /// The label (1...) covering most pixels of Vision's instance mask.
    @available(macOS 14.0, *)
    private static func largestInstance(_ buffer: CVPixelBuffer) -> Int? {
        CVPixelBufferLockBaseAddress(buffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(buffer) else { return nil }
        var count = [Int](repeating: 0, count: 256)
        let stride = CVPixelBufferGetBytesPerRow(buffer)
        for j in 0..<CVPixelBufferGetHeight(buffer) {
            let row = (base + j * stride).assumingMemoryBound(to: UInt8.self)
            for i in 0..<CVPixelBufferGetWidth(buffer) { count[Int(row[i])] += 1 }
        }
        count[0] = 0
        guard let best = count.indices.max(by: { count[$0] < count[$1] }), count[best] > 0 else { return nil }
        return best
    }

    /// Sharpens a soft, roughly right mask (0...1) against the picture with a colour guided filter. Only a narrow
    /// band about the mask's edge can change: well inside stays subject, well outside stays background.
    public static func refine(_ coarse: [Float], rgba: [UInt8], width w: Int, height h: Int) -> [UInt8] {
        guard w > 1, h > 1, coarse.count == w * h, rgba.count >= w * h * 4 else { return [] }
        let size = Double(max(w, h)) / 2000
        let radius = max(4, Int((8 * size).rounded()))
        let band = max(3, Int((6 * size).rounded()))
        let eps = 1e-4

        // The filter's coefficients vary slowly, so they are worked out at half size.
        let sw = (w + 1) / 2, sh = (h + 1) / 2, r = max(2, radius / 2)
        var I = [SIMD3<Double>](repeating: .zero, count: sw * sh)
        var p = [Double](repeating: 0, count: sw * sh)
        for j in 0..<sh {
            for i in 0..<sw {
                var c = SIMD3<Double>.zero, m = 0.0, n = 0.0
                for y in (2 * j)..<min(h, 2 * j + 2) {
                    for x in (2 * i)..<min(w, 2 * i + 2) {
                        let k = y * w + x
                        c += SIMD3(Double(rgba[k * 4]), Double(rgba[k * 4 + 1]), Double(rgba[k * 4 + 2]))
                        m += Double(coarse[k]); n += 1
                    }
                }
                I[j * sw + i] = c / (n * 255); p[j * sw + i] = m / n
            }
        }
        let meanI = mean(I, sw, sh, r)
        let meanP = mean(p.map { SIMD3($0, 0, 0) }, sw, sh, r).map(\.x)
        let meanIp = mean(zip(I, p).map { $0 * $1 }, sw, sh, r)
        let diag = mean(I.map { $0 * $0 }, sw, sh, r)                                   // rr, gg, bb
        let off = mean(I.map { SIMD3($0.x * $0.y, $0.x * $0.z, $0.y * $0.z) }, sw, sh, r) // rg, rb, gb
        var a = [SIMD3<Double>](repeating: .zero, count: sw * sh)
        var b = [SIMD3<Double>](repeating: .zero, count: sw * sh)
        for k in 0..<(sw * sh) {
            let m = meanI[k]
            let v = diag[k] - m * m + SIMD3(repeating: eps)
            let c = off[k] - SIMD3(m.x * m.y, m.x * m.z, m.y * m.z)
            let cov = simd_double3x3(rows: [SIMD3(v.x, c.x, c.y), SIMD3(c.x, v.y, c.z), SIMD3(c.y, c.z, v.z)])
            a[k] = cov.inverse * (meanIp[k] - m * meanP[k])
            b[k] = SIMD3(meanP[k] - simd_dot(a[k], m), 0, 0)
        }
        a = mean(a, sw, sh, r)
        b = mean(b, sw, sh, r)

        let hard = coarse.map { $0 > 0.5 }
        let core = BodyTrace.morph(hard, w, h, band, dilate: false)
        let near = BodyTrace.morph(hard, w, h, band, dilate: true)
        var out = [UInt8](repeating: 0, count: w * h)
        for j in 0..<h {
            let fy = max(0, min(Double(sh - 1), (Double(j) - 0.5) / 2))
            let y0 = Int(fy), y1 = min(sh - 1, y0 + 1), ty = fy - Double(y0)
            for i in 0..<w {
                let k = j * w + i
                if core[k] { out[k] = 255; continue }
                if !near[k] { continue }
                let fx = max(0, min(Double(sw - 1), (Double(i) - 0.5) / 2))
                let x0 = Int(fx), x1 = min(sw - 1, x0 + 1), tx = fx - Double(x0)
                func lerp(_ v: [SIMD3<Double>]) -> SIMD3<Double> {
                    let top = v[y0 * sw + x0] * (1 - tx) + v[y0 * sw + x1] * tx
                    let bottom = v[y1 * sw + x0] * (1 - tx) + v[y1 * sw + x1] * tx
                    return top * (1 - ty) + bottom * ty
                }
                let c = SIMD3(Double(rgba[k * 4]), Double(rgba[k * 4 + 1]), Double(rgba[k * 4 + 2])) / 255
                let q = simd_dot(lerp(a), c) + lerp(b).x
                out[k] = UInt8(max(0, min(1, (q - 0.5) * 2.2 + 0.5)) * 255)
            }
        }
        return out
    }

    /// The picture with everything outside `alpha` replaced by `colour`, still opaque.
    public static func composite(rgba: [UInt8], alpha: [UInt8], over colour: SIMD3<UInt8> = fill) -> [UInt8] {
        var out = rgba
        for k in 0..<min(alpha.count, rgba.count / 4) {
            let a = Int(alpha[k])
            for c in 0..<3 { out[k * 4 + c] = UInt8((Int(rgba[k * 4 + c]) * a + Int(colour[c]) * (255 - a) + 127) / 255) }
            out[k * 4 + 3] = 255
        }
        return out
    }

    /// Mean over the (2r+1)² window round each pixel, the window clipped at the picture's edges.
    static func mean(_ v: [SIMD3<Double>], _ w: Int, _ h: Int, _ r: Int) -> [SIMD3<Double>] {
        var rows = v, out = v
        for j in 0..<h {
            var sum = SIMD3<Double>.zero, n = 0.0
            for i in 0..<min(w, r) { sum += v[j * w + i]; n += 1 }
            for i in 0..<w {
                if i + r < w { sum += v[j * w + i + r]; n += 1 }
                if i - r - 1 >= 0 { sum -= v[j * w + i - r - 1]; n -= 1 }
                rows[j * w + i] = sum / n
            }
        }
        for i in 0..<w {
            var sum = SIMD3<Double>.zero, n = 0.0
            for j in 0..<min(h, r) { sum += rows[j * w + i]; n += 1 }
            for j in 0..<h {
                if j + r < h { sum += rows[(j + r) * w + i]; n += 1 }
                if j - r - 1 >= 0 { sum -= rows[(j - r - 1) * w + i]; n -= 1 }
                out[j * w + i] = sum / n
            }
        }
        return out
    }
}
