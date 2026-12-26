import Foundation
import simd

// What the finished guitar is made of and finished with, for the 3D views. Colours are sRGB, 0...1. The grain itself
// is drawn by the app's shader from these numbers: no pictures of wood are stored.

public typealias RGB = SIMD3<Double>

private func hex(_ v: Int) -> RGB { RGB(Double((v >> 16) & 255), Double((v >> 8) & 255), Double(v & 255)) / 255 }

public enum Wood: String, Codable, CaseIterable, Sendable {
    case alder, swampAsh, basswood, mahogany, korina, maple, flameMaple, quiltMaple, roastedMaple, walnut, koa
    case rosewood, pauFerro, ebony, wenge

    public struct Grain: Sendable {
        public var light: RGB, dark: RGB
        /// Distance between growth rings in mm, how thin and hard their dark edge is (0...1) and how strong (0...1).
        public var rings: Double, sharpness: Double, contrast: Double
        /// Open pores (ash, mahogany) and fine streaks along the grain, 0...1.
        public var pores: Double, streaks: Double
        /// 0 none, 1 flame, 2 quilt.
        public var figure: Int = 0
    }

    public var title: String {
        switch self {
        case .alder: "Alder"
        case .swampAsh: "Swamp ash"
        case .basswood: "Basswood"
        case .mahogany: "Mahogany"
        case .korina: "Korina"
        case .maple: "Maple"
        case .flameMaple: "Flame maple"
        case .quiltMaple: "Quilted maple"
        case .roastedMaple: "Roasted maple"
        case .walnut: "Walnut"
        case .koa: "Koa"
        case .rosewood: "Rosewood"
        case .pauFerro: "Pau ferro"
        case .ebony: "Ebony"
        case .wenge: "Wenge"
        }
    }

    public var grain: Grain {
        func g(_ l: Int, _ d: Int, _ rings: Double, _ sharp: Double, _ contrast: Double, _ pores: Double, _ streaks: Double, _ figure: Int = 0) -> Grain {
            Grain(light: hex(l), dark: hex(d), rings: rings, sharpness: sharp, contrast: contrast, pores: pores, streaks: streaks, figure: figure)
        }
        return switch self {
        case .alder: g(0xC99A6B, 0x99673F, 7, 0.5, 0.55, 0.1, 0.35)
        case .swampAsh: g(0xD9B98A, 0x8A6239, 9, 0.75, 0.85, 0.7, 0.3)
        case .basswood: g(0xDCC39B, 0xC2A478, 6, 0.4, 0.3, 0.05, 0.25)
        case .mahogany: g(0x9A5433, 0x6B331E, 11, 0.3, 0.45, 0.55, 0.55)
        case .korina: g(0xCDA66B, 0x9C743F, 10, 0.4, 0.5, 0.45, 0.45)
        case .maple: g(0xE8CB95, 0xC89F66, 5, 0.6, 0.4, 0.0, 0.25)
        case .flameMaple: g(0xE6C688, 0xC0945A, 6, 0.6, 0.3, 0.0, 0.2, 1)
        case .quiltMaple: g(0xE3C283, 0xB88B52, 8, 0.5, 0.25, 0.0, 0.2, 2)
        case .roastedMaple: g(0x9C6B3F, 0x6E4426, 5, 0.6, 0.55, 0.0, 0.3)
        case .walnut: g(0x6E4A30, 0x332014, 9, 0.55, 0.75, 0.35, 0.6)
        case .koa: g(0xB0713A, 0x5C3016, 8, 0.45, 0.7, 0.3, 0.55, 1)
        case .rosewood: g(0x5A3424, 0x24130D, 6, 0.55, 0.75, 0.45, 0.7)
        case .pauFerro: g(0x7A4E30, 0x37200F, 6, 0.55, 0.7, 0.3, 0.6)
        case .ebony: g(0x241C18, 0x0C0908, 5, 0.4, 0.5, 0.1, 0.35)
        case .wenge: g(0x46301F, 0x140D08, 3.5, 0.7, 0.85, 0.6, 0.6)
        }
    }

    public static let bodies: [Wood] = [.alder, .swampAsh, .basswood, .mahogany, .korina, .maple, .walnut, .koa]
    public static let tops: [Wood] = [.maple, .flameMaple, .quiltMaple, .koa, .walnut]
    public static let necks: [Wood] = [.maple, .roastedMaple, .flameMaple, .mahogany, .korina, .walnut, .wenge, .rosewood]
    public static let boards: [Wood] = [.rosewood, .maple, .roastedMaple, .ebony, .pauFerro, .wenge]
}

public enum Paint: String, Codable, CaseIterable, Sendable {
    case natural, amber, butterscotch, sunburst2, sunburst3, cherryBurst, tobaccoBurst
    case transRed, transBlue, transGreen, transBlack
    case black, white, cream, fiestaRed, candyRed, lakePlacid, sonicBlue, surfGreen, shellPink

    public struct Coat: Sendable {
        public init(tint: RGB, edge: RGB? = nil, edgeFull: Double = 0, edgeClear: Double = 0, middle: RGB? = nil, solid: RGB? = nil) {
            self.tint = tint; self.edge = edge; self.edgeFull = edgeFull; self.edgeClear = edgeClear; self.middle = middle; self.solid = solid
        }
        /// Multiplied into the wood at the middle of the top (white leaves it as it is).
        public var tint: RGB
        /// The colour taken on toward the edge and on the sides, and how far in it starts and finishes (mm).
        public var edge: RGB? = nil
        public var edgeFull = 0.0, edgeClear = 0.0
        /// A second colour between the edge and the middle (three-tone burst).
        public var middle: RGB? = nil
        /// A solid paint that hides the wood.
        public var solid: RGB? = nil
    }

    public var title: String {
        switch self {
        case .natural: "Natural"
        case .amber: "Vintage amber"
        case .butterscotch: "Butterscotch blonde"
        case .sunburst2: "2-tone sunburst"
        case .sunburst3: "3-tone sunburst"
        case .cherryBurst: "Cherry burst"
        case .tobaccoBurst: "Tobacco burst"
        case .transRed: "Trans red"
        case .transBlue: "Trans blue"
        case .transGreen: "Trans green"
        case .transBlack: "Trans black"
        case .black: "Black"
        case .white: "Olympic white"
        case .cream: "Cream"
        case .fiestaRed: "Fiesta red"
        case .candyRed: "Candy apple red"
        case .lakePlacid: "Lake Placid blue"
        case .sonicBlue: "Sonic blue"
        case .surfGreen: "Surf green"
        case .shellPink: "Shell pink"
        }
    }

    public var coat: Coat {
        let white = RGB(1, 1, 1)
        return switch self {
        case .natural: Coat(tint: white)
        case .amber: Coat(tint: hex(0xF7D48C))
        case .butterscotch: Coat(tint: hex(0xF7C964))
        case .sunburst2: Coat(tint: hex(0xF6C268), edge: hex(0x1A0B05), edgeFull: 6, edgeClear: 70)
        case .sunburst3: Coat(tint: hex(0xF6C268), edge: hex(0x160A06), edgeFull: 8, edgeClear: 85, middle: hex(0x8E2314))
        case .cherryBurst: Coat(tint: hex(0xF4B45A), edge: hex(0x6E1210), edgeFull: 10, edgeClear: 80)
        case .tobaccoBurst: Coat(tint: hex(0xD9A055), edge: hex(0x231308), edgeFull: 10, edgeClear: 85)
        case .transRed: Coat(tint: hex(0xC23A2C))
        case .transBlue: Coat(tint: hex(0x3A78C8))
        case .transGreen: Coat(tint: hex(0x3C9A6A))
        case .transBlack: Coat(tint: hex(0x4A4440))
        case .black: Coat(tint: white, solid: hex(0x0D0D0E))
        case .white: Coat(tint: white, solid: hex(0xEDE9DC))
        case .cream: Coat(tint: white, solid: hex(0xE8D9AE))
        case .fiestaRed: Coat(tint: white, solid: hex(0xD33B2C))
        case .candyRed: Coat(tint: white, solid: hex(0x8E0F18))
        case .lakePlacid: Coat(tint: white, solid: hex(0x1F5A92))
        case .sonicBlue: Coat(tint: white, solid: hex(0x9FC4D6))
        case .surfGreen: Coat(tint: white, solid: hex(0x9BCFB6))
        case .shellPink: Coat(tint: white, solid: hex(0xE8B4A8))
        }
    }

    public static let necks: [Paint] = [.natural, .amber, .butterscotch, .transBlack, .black]
}

public enum Sheen: String, Codable, CaseIterable, Sendable {
    case gloss, satin, matte
    public var title: String { rawValue.capitalized }
}

public enum InlayStock: String, Codable, CaseIterable, Sendable {
    case pearl, cream, abalone, black
    public var title: String {
        switch self {
        case .pearl: "Pearl"
        case .cream: "Cream"
        case .abalone: "Abalone"
        case .black: "Black"
        }
    }
    public var colour: RGB {
        switch self {
        case .pearl: hex(0xE9EDEC)
        case .cream: hex(0xE6D7B0)
        case .abalone: hex(0x7FB7B0)
        case .black: hex(0x101010)
        }
    }
}

public enum FretStock: String, Codable, CaseIterable, Sendable {
    case nickel, stainless, gold
    public var title: String {
        switch self {
        case .nickel: "Nickel silver"
        case .stainless: "Stainless"
        case .gold: "Gold (EVO)"
        }
    }
    public var colour: RGB {
        switch self {
        case .nickel: hex(0xC9C3B4)
        case .stainless: hex(0xD8DCE0)
        case .gold: hex(0xD9B66A)
        }
    }
}

/// Saved with the project.
public struct Appearance: Codable, Equatable, Sendable {
    public var bodyWood = Wood.alder
    /// A cap on the body's top, if any.
    public var topWood: Wood? = nil
    /// New designs start as raw wood.
    public var bodyPaint = Paint.natural
    public var bodySheen = Sheen.matte
    public var neckWood = Wood.maple
    public var neckPaint = Paint.natural
    public var neckSheen = Sheen.matte
    /// A colour off the RAL chart, in place of the named finish.
    public var bodyRAL: Int? = nil
    public var neckRAL: Int? = nil
    public var boardWood = Wood.rosewood
    public var inlay = InlayStock.pearl
    public var frets = FretStock.nickel
    public init() {}

    public static let presets: [(name: String, value: Appearance)] = {
        func make(_ f: (inout Appearance) -> Void) -> Appearance { var a = Appearance(); f(&a); return a }
        func vintage(_ a: inout Appearance) { a.bodyPaint = .sunburst3; a.bodySheen = .gloss; a.neckPaint = .amber; a.neckSheen = .satin }
        return [
            ("Raw wood", Appearance()),
            ("Vintage sunburst", make(vintage)),
            ("Butterscotch blonde", make { vintage(&$0); $0.bodyWood = .swampAsh; $0.bodyPaint = .butterscotch; $0.boardWood = .maple; $0.inlay = .black }),
            ("Flame top", make { vintage(&$0); $0.bodyWood = .mahogany; $0.topWood = .flameMaple; $0.bodyPaint = .cherryBurst; $0.neckWood = .mahogany; $0.neckPaint = .natural; $0.inlay = .cream }),
            ("Surf green", make { vintage(&$0); $0.bodyPaint = .surfGreen }),
            ("Natural walnut", make { vintage(&$0); $0.bodyWood = .walnut; $0.bodyPaint = .natural; $0.bodySheen = .satin; $0.neckWood = .roastedMaple; $0.neckPaint = .natural; $0.boardWood = .ebony }),
        ]
    }()
}

/// Grey pictures the shader reads, one byte a cell, row 0 at the lowest y.
public struct PlanMap: Sendable {
    public var width: Int, height: Int
    public var origin: SIMD2<Double>
    public var cell: Double
    public var bytes: [UInt8]

    public init(width: Int = 1, height: Int = 1, origin: SIMD2<Double> = .zero, cell: Double = 1, bytes: [UInt8] = [0]) {
        self.width = width; self.height = height; self.origin = origin; self.cell = cell; self.bytes = bytes
    }

    /// Distance from the ring's edge, inside it, at 1 byte per 0.5 mm (held at 127.5 mm).
    public static func edgeDistance(_ ring: [SIMD2<Double>], cell: Double = 2) -> PlanMap {
        make([ring], cell: cell) { p in
            Geometry2D.contains(ring, p) ? UInt8(min(255, Geometry2D.ringDistance(ring, p) * 2)) : 0
        }
    }

    /// 255 inside any of the rings (the even-odd rule, so islands stay wood).
    public static func mask(_ rings: [[SIMD2<Double>]], cell: Double = 0.25) -> PlanMap {
        var m = blank(rings, cell: cell)
        guard m.width > 1 else { return m }
        // Row by row: fill between each pair of crossings, so detailed artwork stays quick.
        for j in 0..<m.height {
            let y = m.origin.y + (Double(j) + 0.5) * cell
            var xs: [Double] = []
            for r in rings where r.count > 2 {
                for k in 0..<r.count {
                    let a = r[k], b = r[(k + 1) % r.count]
                    if (a.y > y) != (b.y > y) { xs.append(a.x + (y - a.y) / (b.y - a.y) * (b.x - a.x)) }
                }
            }
            xs.sort()
            for k in stride(from: 0, to: xs.count - 1, by: 2) {
                let from = max(0, Int(((xs[k] - m.origin.x) / cell - 0.5).rounded(.up)))
                let to = min(m.width - 1, Int(((xs[k + 1] - m.origin.x) / cell - 0.5).rounded(.down)))
                if from <= to { for i in from...to { m.bytes[j * m.width + i] = 255 } }
            }
        }
        return m
    }

    private static func blank(_ rings: [[SIMD2<Double>]], cell: Double) -> PlanMap {
        guard rings.contains(where: { $0.count > 2 }) else { return PlanMap() }
        let b = Geometry2D.bounds(rings)
        let origin = b.min - SIMD2(cell, cell) * 2
        let w = min(4096, Int((b.max.x - origin.x) / cell) + 3), h = min(4096, Int((b.max.y - origin.y) / cell) + 3)
        return PlanMap(width: w, height: h, origin: origin, cell: cell, bytes: [UInt8](repeating: 0, count: w * h))
    }

    private static func make(_ rings: [[SIMD2<Double>]], cell: Double, _ value: (SIMD2<Double>) -> UInt8) -> PlanMap {
        var m = blank(rings, cell: cell)
        guard m.width > 1 else { return m }
        for j in 0..<m.height {
            for i in 0..<m.width { m.bytes[j * m.width + i] = value(m.origin + SIMD2(Double(i) + 0.5, Double(j) + 0.5) * cell) }
        }
        return m
    }
}
