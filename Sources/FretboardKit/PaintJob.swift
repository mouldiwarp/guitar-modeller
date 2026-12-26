import Foundation

// What is needed to order the paint: the supplier's RAL numbers, the coats of a metallic finish, and the order's
// details. All saved with the project.

public enum FinishPart: String, CaseIterable, Sendable {
    case body, neck
    public var title: String { rawValue.capitalized }
}

/// One coat of a metallic finish. Left blank until the shop fills it in.
public struct CoatEntry: Codable, Equatable, Sendable {
    public var ral: Int? = nil
    public var note = ""
    public init() {}
    public var title: String {
        let colour = RALColour.find(ral)?.title
        let parts = [colour, note.isEmpty ? nil : note].compactMap { $0 }
        return parts.isEmpty ? "Not set" : parts.joined(separator: ", ")
    }
}

/// Base, colour and clear, for the finishes that are built up that way.
public struct CoatSystem: Codable, Equatable, Sendable {
    public var base = CoatEntry(), colour = CoatEntry(), clear = CoatEntry()
    public init() {}
}

public struct PaintOrder: Codable, Equatable, Sendable {
    public var customer = ""
    public var supplier = ""
    public var notes = ""
    /// Optional, as the supplier words it: "10% gloss".
    public var bodyGloss = ""
    public var neckGloss = ""
    public init() {}
}

public struct PaintJob: Codable, Equatable, Sendable {
    /// The shop's own RAL numbers for the named finishes, by `Paint.rawValue`. Empty until confirmed on a fan deck.
    public var references: [String: Int] = [:]
    public var coats: [String: CoatSystem] = [:]
    public var order = PaintOrder()
    public init() {}

    /// This job with anything it hasn't got taken from the shop's remembered numbers.
    public func filled(from shop: PaintJob) -> PaintJob {
        var j = self
        j.references.merge(shop.references) { mine, _ in mine }
        j.coats.merge(shop.coats) { mine, _ in mine }
        return j
    }
}

/// One part's finish as it goes on the order.
public struct FinishLine: Equatable, Sendable {
    public var part: FinishPart
    public var wood: String
    public var finish: String
    public var ral: RALColour?
    /// A named colour with no RAL number yet.
    public var needsNumber: Bool
    public var sheen: Sheen
    public var glossLevel: String
    /// Filled for the metallic finishes: base, colour, clear.
    public var coats: [(name: String, entry: String)]

    public static func == (a: FinishLine, b: FinishLine) -> Bool {
        a.part == b.part && a.wood == b.wood && a.finish == b.finish && a.ral == b.ral && a.needsNumber == b.needsNumber
            && a.sheen == b.sheen && a.glossLevel == b.glossLevel && a.coats.map(\.entry) == b.coats.map(\.entry)
    }
}

extension Paint {
    /// Built up as base, colour and clear coats.
    public var isMetallic: Bool { self == .candyRed || self == .lakePlacid }
    /// Only clear over the wood: there is no colour to order.
    public var isClear: Bool { self == .natural }
}

extension Appearance {
    public func ral(_ part: FinishPart) -> Int? { part == .body ? bodyRAL : neckRAL }
    public func paint(_ part: FinishPart) -> Paint { part == .body ? bodyPaint : neckPaint }

    /// The finish's name with its RAL number, as shown wherever the finish is.
    public func finishTitle(_ part: FinishPart, _ job: PaintJob) -> String {
        if let c = RALColour.find(ral(part)) { return c.title }
        let p = paint(part)
        guard let c = RALColour.find(job.references[p.rawValue]) else { return p.title }
        return "\(p.title) (\(c.title))"
    }

    public func finishLine(_ part: FinishPart, _ job: PaintJob) -> FinishLine {
        let p = paint(part), chart = RALColour.find(ral(part))
        var coats: [(name: String, entry: String)] = []
        if chart == nil, p.isMetallic {
            let s = job.coats[p.rawValue] ?? CoatSystem()
            coats = [("Base coat", s.base.title), ("Colour coat", s.colour.title), ("Clear coat", s.clear.title)]
        }
        let number = chart ?? RALColour.find(job.references[p.rawValue])
        var wood = (part == .body ? bodyWood : neckWood).title
        if part == .body, let top = topWood { wood += " with \(top.title.lowercased()) top" }
        return FinishLine(part: part, wood: wood, finish: chart == nil ? p.title : "Solid colour", ral: number,
                          needsNumber: number == nil && !p.isClear && coats.isEmpty,
                          sheen: part == .body ? bodySheen : neckSheen,
                          glossLevel: part == .body ? job.order.bodyGloss : job.order.neckGloss, coats: coats)
    }

    public var hasMatte: Bool { bodySheen == .matte || neckSheen == .matte }
}

public enum PaintOrderText {
    public static let matchByNumber = "Match to the RAL number, not the screen or print"
    /// `text` broken into lines of at most `width` characters, at spaces where it can be. Nothing is dropped.
    public static func lines(_ text: String, width: Int) -> [String] {
        var out: [String] = []
        for paragraph in text.split(separator: "\n", omittingEmptySubsequences: false) {
            var line = ""
            for word in paragraph.split(separator: " ") {
                var w = String(word)
                if !line.isEmpty, line.count + 1 + w.count > width { out.append(line); line = "" }
                while w.count > width { out.append(String(w.prefix(width))); w = String(w.dropFirst(width)) }
                line += line.isEmpty ? w : " " + w
            }
            out.append(line)
        }
        while out.last == "" { out.removeLast() }
        return out
    }

    public static let matte = "Matte can't be polished to remove scratches, and may go shiny where it's rubbed."
}
