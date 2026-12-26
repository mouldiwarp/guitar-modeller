import Foundation
import simd

/// Fret slots, cut with a small slitting end mill after a tool change. Optional: off by default.
///
/// Each slot is one centre-line pass per depth level, so the slot is the bit's width. The path is laid out for
/// `kerf` (the slot width the model is drawn with): a bit a little wider or narrower than that follows the same
/// path, and only the slot ends move by half the difference.
public struct FretSlotSettings: Equatable, Codable, Sendable {
    /// Writes the fret slot job.
    public var enabled = false
    /// The slot width the path and the model are laid out for.
    public var kerf = 0.6
    /// The bit fitted (header and feeds only; the path doesn't depend on it).
    public var bitDiameter = 0.6
    public var flutes = 2
    /// Fret tang depth: underside of the crown to the tip of the tang. FW57110 (Jescar 57110) = 0.075" = 1.91 mm.
    public var tangDepth = 1.91
    /// Extra depth for sanding the surface after slotting, so the slot still beds the fret.
    public var sandingAllowance = 0.75
    /// Board left beyond each slot end (hidden tangs): from the board edge to the end of the slot.
    public var edgeStop = 1.5
    public var depthPerPass = 0.25
    public var feed = 400.0
    public var plungeFeed = 100.0
    /// 0 = the same speed as the board cutter.
    public var spindleRPM = 0
    public init() {}

    /// Slot depth below the machined surface; the floor follows the surface.
    public var depth: Double { tangDepth + sandingAllowance }
}

/// One fret slot: Y from `y0` to `y1` at `x`.
public struct FretSlotSegment: Sendable, Equatable {
    public var fret: Int
    public var x: Double
    public var y0: Double
    public var y1: Double
}

public struct FretSlotJob: Sendable {
    public var toolpath: Toolpath
    public var header: [String]
    public var gcode: String { GCodeWriter.write(toolpath, header: header) }
}

public enum FretSlotToolpath {
    /// Each depth level ramps down over this length at the start of the pass, so the bit never plunges into
    /// the slot floor (except a light touch-down at the surface to start each slot).
    static let rampLength = 4.0
    /// Y spacing of the points along the curved floor.
    static let yStep = 1.0
    /// Clearance above the board top for moves between slots.
    static let hopHeight = 1.0

    public static func validate(_ f: FretSlotSettings, params: FretboardParameters) -> [String] {
        guard f.enabled else { return [] }
        var e: [String] = []
        if f.kerf <= 0 || f.bitDiameter <= 0 || f.tangDepth <= 0 || f.depthPerPass <= 0 || f.feed <= 0 || f.plungeFeed <= 0 || f.flutes <= 0 {
            e.append("Fret slot settings must be positive.")
        }
        if f.sandingAllowance < 0 || f.edgeStop < 0 { e.append("Fret slot allowance and edge stop cannot be negative.") }
        guard e.isEmpty else { return e }
        let L = FretboardLayout(params)
        // The thinnest board under a slot is at its ends, where the radius drops the surface.
        if let thin = segments(L, f).map({ min(L.topZ(x: $0.x, y: $0.y0), L.topZ(x: $0.x, y: $0.y1)) }).min(),
           thin - f.depth < 1.0 {
            e.append(String(format: "The fret slots are %.2f mm deep, which leaves less than 1 mm of board under their ends.", f.depth))
        }
        if segments(L, f).count < params.fretCount {
            e.append("The board is too narrow for the fret slots with this edge stop.")
        }
        return e
    }

    public static func warnings(_ f: FretSlotSettings, params: FretboardParameters) -> [String] {
        guard f.enabled, f.bitDiameter > 0, f.kerf > 0 else { return [] }
        var w: [String] = []
        if f.depthPerPass > f.bitDiameter / 2 + 1e-9 {
            w.append(String(format: "Fret slot passes of %.2f mm are heavy for a %.2f mm bit; use %.2f mm or less.", f.depthPerPass, f.bitDiameter, f.bitDiameter / 2))
        }
        if abs(f.bitDiameter - f.kerf) > 0.15 + 1e-9 {
            w.append(String(format: "The %.2f mm bit is far from the %.2f mm slot the path is laid out for; the slot ends move %.2f mm.", f.bitDiameter, f.kerf, abs(f.bitDiameter - f.kerf) / 2))
        }
        return w
    }

    /// The slots, fret 1 to the last fret. A slot over the spoke-wheel cutout is cut in two, stopping `edgeStop`
    /// from the cutout as from the board edge.
    public static func segments(_ L: FretboardLayout, _ f: FretSlotSettings) -> [FretSlotSegment] {
        let r = f.kerf / 2
        var out: [FretSlotSegment] = []
        for n in 1...max(1, L.params.fretCount) {
            let x = L.fretX(n)
            // Narrowest point of the board across the kerf.
            let hw = min(L.outlineHalfWidth(at: x - r), L.outlineHalfWidth(at: x + r))
            let outer = hw - f.edgeStop - r
            guard outer > rampLength / 2 else { continue }
            if x - r < L.notchDepth {
                let inner = L.notchHalfWidth(at: x - r) + f.edgeStop + r
                guard outer - inner > rampLength / 2 else { continue }
                out.append(FretSlotSegment(fret: n, x: x, y0: -outer, y1: -inner))
                out.append(FretSlotSegment(fret: n, x: x, y0: inner, y1: outer))
            } else {
                out.append(FretSlotSegment(fret: n, x: x, y0: -outer, y1: outer))
            }
        }
        return out
    }

    /// The slots as model pockets: kerf-wide with round ends, the floor `depth` below the surface.
    public static func pockets(_ L: FretboardLayout, _ f: FretSlotSettings) -> [Pocket] {
        guard f.enabled, validate(f, params: L.params).isEmpty else { return [] }
        let r = f.kerf / 2
        return segments(L, f).map { s in
            // Stadium, counter-clockwise: round end at y1, then round end at y0.
            let k = 8
            var ring: [SIMD2<Double>] = []
            for i in 0...k {
                let a = Double.pi * Double(i) / Double(k)
                ring.append(SIMD2(s.x + r * cos(a), s.y1 + r * sin(a)))
            }
            for i in 0...k {
                let a = Double.pi + Double.pi * Double(i) / Double(k)
                ring.append(SIMD2(s.x + r * cos(a), s.y0 + r * sin(a)))
            }
            return Pocket(rings: [ring], floor: .contoured(depth: f.depth))
        }
    }

    /// Nil unless the job is enabled and the settings are valid.
    public static func generate(layout L: FretboardLayout, settings cnc: CNCSettings) -> FretSlotJob? {
        let f = cnc.fretSlots
        guard f.enabled, validate(f, params: L.params).isEmpty else { return nil }
        let op = CutOperation.fretSlots
        let off = L.params.thickness - cnc.stockThickness      // model Z -> machine Z (Z0 = stock top)
        func z(_ x: Double, _ y: Double, _ d: Double) -> Double { L.topZ(x: x, y: y) - d + off }

        var levels: [Double] = []
        var d = 0.0
        while d < f.depth - 1e-9 { d = min(f.depth, d + f.depthPerPass); levels.append(d) }

        let safeZ = cnc.safeZ
        var mv = MarkerToolpath.Mover(pos: SIMD3(0, 0, safeZ), rapidFeed: cnc.rapidFeed, zFeed: f.plungeFeed, safeZ: safeZ)
        let segs = segments(L, f)
        // Nut to heel, each slot starting at the end nearer the last one.
        let hop = L.params.thickness + off + hopHeight
        let ordered = segs.sorted { $0.x != $1.x ? $0.x > $1.x : $0.y0 < $1.y0 }
        for (i, s) in ordered.enumerated() {
            let startLow = abs(mv.pos.y - s.y0) <= abs(mv.pos.y - s.y1)
            var ya = startLow ? s.y0 : s.y1, yb = startLow ? s.y1 : s.y0
            if i == 0 {
                mv.rapid(SIMD3(s.x, ya, safeZ), op)
            } else {
                mv.rapid(SIMD3(mv.pos.x, mv.pos.y, hop), op)
                mv.rapid(SIMD3(s.x, ya, hop), op)
            }
            mv.rapid(SIMD3(s.x, ya, z(s.x, ya, 0) + 0.3), op)
            mv.cut(SIMD3(s.x, ya, z(s.x, ya, 0)), op, feed: f.plungeFeed)       // touch down on the surface
            var prev = 0.0
            // Each level ramps from the previous depth to its own over `rampLength`, then follows the surface.
            // A last pass back at full depth cleans out the ramp.
            for lv in levels + [f.depth] {
                let len = abs(yb - ya), dir = yb > ya ? 1.0 : -1.0
                let ramp = min(rampLength, len)
                let steps = max(1, Int(ceil(len / yStep)))
                for k in 1...steps {
                    let t = len * Double(k) / Double(steps)
                    let y = ya + dir * t
                    let dd: Double = t < ramp ? prev + (lv - prev) * t / ramp : lv
                    mv.cut(SIMD3(s.x, y, z(s.x, y, dd)), op, feed: f.feed)
                }
                prev = lv
                swap(&ya, &yb)
            }
        }
        mv.retract(safeZ, op)
        mv.rapid(SIMD3(0, 0, safeZ), op)

        let ms = MarkerToolpath.machineSettings(cnc, cutter: f.bitDiameter, rpm: f.spindleRPM > 0 ? f.spindleRPM : cnc.spindleRPM)
        let tp = Toolpath(start: SIMD3(0, 0, safeZ), moves: mv.moves, settings: ms)
        var h: [String] = []
        h.append("; Guitar Modeller - fret slots - \(cnc.machine.title)")
        h.append("; TOOL CHANGE: fit the \(String(format: "%.2f", f.bitDiameter)) mm slitting bit. Same X/Y zero as the board job; re-probe Z0 (\(cnc.zZeroName)).")
        h.append("; Run AFTER the board job: the slot floors follow the machined surface.")
        h.append(String(format: "; %d slots on the centre line of each fret, laid out for a %.2f mm kerf; ends %.1f mm in from the board edge (hidden tangs)",
                        segs.count, f.kerf, f.edgeStop))
        h.append(String(format: "; Depth %.2f mm below the surface (tang %.2f + sanding %.2f), floor follows the radius", f.depth, f.tangDepth, f.sandingAllowance))
        h.append(String(format: "; %d levels of up to %.2f mm, ramped in, plus a clean-up pass. Feeds: X/Y %.0f, plunge %.0f mm/min",
                        levels.count, f.depthPerPass, f.feed, f.plungeFeed))
        h.append("; Estimated run time: " + GCodeWriter.formatTime(tp.totalTime))
        return FretSlotJob(toolpath: tp, header: h)
    }
}

extension MeshBuilder {
    /// The fret slot pockets to cut into the model, leaving out any slot that would overlap another pocket
    /// (the mesher can't cut overlapping pockets; the toolpath still cuts every slot).
    public static func fretSlotPockets(_ L: FretboardLayout, _ f: FretSlotSettings, avoiding others: [Pocket]) -> [Pocket] {
        fretSlotCuts(L, f, avoiding: others).map(\.pocket)
    }

    /// As `fretSlotPockets`, with the fret each slot is on.
    public static func fretSlotCuts(_ L: FretboardLayout, _ f: FretSlotSettings, avoiding others: [Pocket]) -> [(fret: Int, pocket: Pocket)] {
        let boxes = others.map { Geometry2D.bounds($0.rings) }
        let pockets = FretSlotToolpath.pockets(L, f)
        guard !pockets.isEmpty else { return [] }
        return zip(FretSlotToolpath.segments(L, f), pockets).compactMap { s, p in
            let b = Geometry2D.bounds(p.rings)
            let hit = boxes.contains { $0.min.x <= b.max.x && $0.max.x >= b.min.x && $0.min.y <= b.max.y && $0.max.y >= b.min.y }
            return hit ? nil : (s.fret, p)
        }
    }
}
