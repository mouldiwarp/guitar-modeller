import Foundation
import Testing
import simd
@testable import GuitarKit

/// The tuned fretboard jobs exactly as version 3.1.0 cut them. The files in `Reference/` were written from that version,
/// before any of this moved into SwarfPath's engine, so a job that comes out differently is a change to a real cut.
///
/// To write them again after a change that is meant: `GUITAR_WRITE_REFERENCE=1 swift test --filter ReferenceToolpathTests`,
/// and say in the commit what changed and why.
///
/// Each file is zlib-compressed text, one move a line: operation, R(apid) or C(ut), X, Y, Z in 0.1 µm and the feed in
/// 0.001 mm/min. Z0 is the top of the blank (the G-code's Z zero setting is applied when it is written).
@Suite struct ReferenceToolpathTests {
    static let folder = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Reference")

    struct Case: Sendable, CustomTestStringConvertible {
        var name: String
        var make: @Sendable () throws -> Toolpath?
        var testDescription: String { name }
    }

    static func board(_ p: (inout FretboardParameters) -> Void = { _ in }, _ c: (inout CNCSettings) -> Void = { _ in }) -> Toolpath {
        var params = FretboardParameters(), cnc = CNCSettings()
        p(&params); c(&cnc)
        return ToolpathGenerator.generate(layout: FretboardLayout(params), settings: cnc)
    }

    /// The settings of a board cut in the shop on the FoxAlien.
    @Sendable static func shop(_ p: inout FretboardParameters) {
        p.scaleLength = 628.65; p.fretCount = 22; p.nutWidth = 43; p.lastFretWidth = 58; p.thickness = 6.25
        p.fenderNut = true; p.fenderEndChamfer = 5; p.radiusFirstFretInches = 9.5; p.radiusLastFretInches = 14
        p.hasSpokeWheelTrussRod = true; p.cutoutDepth = 6
    }
    @Sendable static func shop(_ c: inout CNCSettings) {
        c.select(.foxalien)
        c.zZero = .spoilboard
        c.stockLength = 520; c.stockWidth = 80; c.stockThickness = 12; c.stockHeelMargin = 20
        c.roughFeed = CNCSettings.StageFeed(xy: 2500, z: 1000); c.finishFeed = CNCSettings.StageFeed(xy: 2420, z: 970); c.outlineFeed = CNCSettings.StageFeed(xy: 2420, z: 970)
        c.roughDepthPerPass = 1.5; c.roughAllowance = 0.75; c.roughOverlap = 0.4; c.trenchWidthFactor = 1.75
        c.tabHeight = 3; c.outlineSpringPass = true; c.spindleRPM = 18000
    }
    static func markers(_ mode: MarkerMode) throws -> MarkerSettings {
        var m = DefaultsFile().template.markers
        m.mode = mode
        if mode.hasInlay { m.inlay.artwork = try DefaultInlayTests().artwork() }
        return m
    }

    static let cases: [Case] = [
        Case(name: "board-default") { board() },
        Case(name: "board-shop") { board(shop, shop) },
        Case(name: "board-fender") { board { $0.fenderNut = true } },
        Case(name: "board-square-end") { board { $0.fenderNut = true; $0.fenderEndChamfer = 0 } },
        Case(name: "board-no-cutout") { board { $0.hasSpokeWheelTrussRod = false } },
        Case(name: "board-foxalien") { board({ _ in }) { $0.select(.foxalien) } },
        Case(name: "board-conventional-trimmed") { board({ _ in }) { $0.climbOutline = false; $0.outlineTrim = 0.1; $0.outlineSpringPass = true } },
        Case(name: "board-no-tabs") { board({ _ in }) { $0.tabCount = 0; $0.outlineTrim = -0.1 } },
        Case(name: "nut-slot") {
            var p = FretboardParameters(); p.fenderNut = true
            return NutSlotToolpath.generate(layout: FretboardLayout(p), settings: CNCSettings())?.toolpath
        },
        Case(name: "nut-slot-shop") {
            var p = FretboardParameters(), c = CNCSettings(); shop(&p); shop(&c)
            return NutSlotToolpath.generate(layout: FretboardLayout(p), settings: c)?.toolpath
        },
        Case(name: "fret-slots") {
            var c = CNCSettings(); c.fretSlots.enabled = true
            return FretSlotToolpath.generate(layout: FretboardLayout(FretboardParameters()), settings: c)?.toolpath
        },
        Case(name: "fret-slots-shop") {
            var p = FretboardParameters(), c = CNCSettings(); shop(&p); shop(&c); c.fretSlots.enabled = true
            return FretSlotToolpath.generate(layout: FretboardLayout(p), settings: c)?.toolpath
        },
        Case(name: "dots") {
            MarkerToolpath.dots(layout: FretboardLayout(FretboardParameters()), markers: try markers(.dots), settings: DotCutSettings(), cnc: CNCSettings())?.toolpath
        },
        Case(name: "dots-wide") {
            var m = try markers(.dots); m.dotDiameter = 8
            return MarkerToolpath.dots(layout: FretboardLayout(FretboardParameters()), markers: m, settings: DotCutSettings(), cnc: CNCSettings())?.toolpath
        },
        Case(name: "inlay-board-origin") {
            MarkerToolpath.inlay(layout: FretboardLayout(FretboardParameters()), markers: try markers(.inlayOnly), settings: InlayCutSettings(), cnc: CNCSettings())?.toolpath
        },
        Case(name: "neck-pocket") {
            NeckPocketToolpath.generate(board: FretboardLayout(FretboardParameters()), neck: NeckParameters(), settings: NeckPocketSettings(), cnc: CNCSettings())?.toolpath
        },
        Case(name: "neck-pocket-tight") {
            var s = NeckPocketSettings(); s.fit = -0.1
            return NeckPocketToolpath.generate(board: FretboardLayout(FretboardParameters()), neck: NeckParameters(), settings: s, cnc: CNCSettings())?.toolpath
        },
    ]

    struct Line: Equatable { var op: String, kind: String, v: [Int] }

    static func lines(_ t: Toolpath) -> [Line] {
        func q(_ d: Double) -> Int { Int((d * 10_000).rounded()) }
        return t.moves.map { Line(op: "\($0.op)", kind: $0.kind == .rapid ? "R" : "C", v: [q($0.to.x), q($0.to.y), q($0.to.z), Int(($0.feed * 1000).rounded())]) }
    }

    @Test(arguments: cases) func cutsExactlyWhatVersion310Cut(_ c: Case) throws {
        let now = Self.lines(try #require(try c.make()))
        let url = Self.folder.appendingPathComponent(c.name + ".moves.z")
        if ProcessInfo.processInfo.environment["GUITAR_WRITE_REFERENCE"] == "1" {
            try FileManager.default.createDirectory(at: Self.folder, withIntermediateDirectories: true)
            let text = now.map { "\($0.op) \($0.kind) " + $0.v.map(String.init).joined(separator: " ") }.joined(separator: "\n")
            try (Data(text.utf8) as NSData).compressed(using: .zlib).write(to: url)
            return
        }
        let text = String(decoding: try (Data(contentsOf: url) as NSData).decompressed(using: .zlib) as Data, as: UTF8.self)
        let was = text.split(separator: "\n").map { l -> Line in
            let f = l.split(separator: " ").map(String.init)
            return Line(op: f[0], kind: f[1], v: f[2...].map { Int($0)! })
        }
        try #require(was.count > 5 && was.count == now.count)
        // Within 0.2 µm: rounding can fall either way.
        let first = zip(was, now).enumerated().first { _, m in
            m.0.op != m.1.op || m.0.kind != m.1.kind || zip(m.0.v, m.1.v).contains { abs($0 - $1) > 2 }
        }
        #expect(first == nil, "first difference at move \(first?.offset ?? -1): \(String(describing: first?.element))")
    }
}

/// The machine can be parked anywhere when a file starts: the first move must say both X and Y, at the safe height.
/// A single dot sits on the centre line, and 3.1.0 left its Y0 out.
@Test(arguments: Machine.allCases, ReferenceToolpathTests.cases) func theFirstMoveSaysWhereToGo(_ machine: Machine, _ c: ReferenceToolpathTests.Case) throws {
    var t = try #require(try c.make())
    t.settings.select(machine)
    let g = GCodeWriter.write(t, header: ["; test"]).split(separator: "\n")
    let first = try #require(g.first { $0.hasPrefix("G0 X") || $0.hasPrefix("G1 ") || $0.hasPrefix("G0 Y") })
    #expect(first.hasPrefix("G0 X") && first.contains(" Y"), "\(first)")
    // Nothing goes down before the machine is in place.
    let z = g[..<(g.firstIndex(of: first)!)].filter { $0.hasPrefix("G0 Z") }
    #expect(z.count == 1)
    let height = GCodeWriter.n(t.settings.safeZ + t.settings.zOffset)
    #expect(!first.contains(" Z") || first.contains(" Z\(height)"), "\(first)")
}
