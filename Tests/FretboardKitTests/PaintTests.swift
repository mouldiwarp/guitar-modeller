import Testing
import Foundation
import simd
@testable import FretboardKit

struct PaintTests {
    @Test func theWholeClassicChartIsThere() {
        #expect(RALColour.all.count == 216)
        #expect(Set(RALColour.all.map(\.number)).count == 216)
        let counts = Dictionary(grouping: RALColour.all, by: \.family).mapValues(\.count)
        #expect(counts == [1: 30, 2: 14, 3: 25, 4: 12, 5: 25, 6: 37, 7: 38, 8: 20, 9: 15])
        #expect(RALColour.all.allSatisfy { !$0.name.isEmpty })
        #expect(RALColour.find(9005)?.name == "Jet black")
        #expect(RALColour.find(1234) == nil)
    }

    @Test func searchByNumberOrName() {
        #expect(RALColour.search("9005").map(\.number) == [9005])
        #expect(RALColour.search("RAL 90").allSatisfy { String($0.number).contains("90") })
        #expect(RALColour.search("jet black").map(\.number) == [9005])
        #expect(RALColour.search("").count == 216)
        #expect(RALColour.search("zzz").isEmpty)
    }

    @Test func newDesignsAreRawWood() {
        let a = Appearance()
        #expect(a.bodyPaint == .natural && a.neckPaint == .natural)
        #expect(a.bodySheen == .matte && a.neckSheen == .matte)
    }

    @Test func savedDefaultsDoNotCarryALookOrAnOrder() throws {
        var d = DefaultsFile()
        d.project.appearance.bodyPaint = .sunburst3
        d.project.paint.order.customer = "Someone"
        let back = try DefaultsFile.decode(d.encoded())
        #expect(back.template.appearance == Appearance() && back.template.paint == PaintJob())
    }

    @Test func savedFinishesStayAsTheyWere() throws {
        // A project saved before matte and RAL: its sheen and finish are kept, with no RAL colour.
        var p = ProjectFile()
        p.appearance.bodyPaint = .sunburst3; p.appearance.bodySheen = .gloss
        var json = try #require(JSONSerialization.jsonObject(with: p.encoded()) as? [String: Any])
        json["paint"] = nil
        let back = try ProjectFile.decode(JSONSerialization.data(withJSONObject: json))
        #expect(back.appearance.bodyPaint == .sunburst3 && back.appearance.bodySheen == .gloss)
        #expect(back.appearance.bodyRAL == nil && back.paint == PaintJob())
    }

    @Test func choicesAreSavedWithTheProject() throws {
        var p = ProjectFile()
        p.appearance.bodyRAL = 3020
        p.appearance.neckSheen = .satin
        p.paint.references = ["fiestaRed": 3016]
        var s = CoatSystem(); s.base.ral = 9006; s.colour.note = "candy red dye coat"
        p.paint.coats = ["candyRed": s]
        p.paint.order.customer = "A. Player"; p.paint.order.bodyGloss = "10% gloss"
        p.hardware.neckPickup.ring = .cream
        let back = try ProjectFile.decode(p.encoded())
        #expect(back.appearance == p.appearance && back.paint == p.paint && back.hardware == p.hardware)
    }

    @Test func namedColoursHaveNoNumberUntilGivenOne() {
        var a = Appearance(); a.bodyPaint = .fiestaRed
        var job = PaintJob()
        #expect(a.finishLine(.body, job).ral == nil && a.finishLine(.body, job).needsNumber)
        #expect(a.finishTitle(.body, job) == "Fiesta red")
        job.references["fiestaRed"] = 3016
        #expect(a.finishLine(.body, job).ral?.number == 3016)
        #expect(a.finishTitle(.body, job) == "Fiesta red (RAL 3016 Coral red)")
        a.bodyRAL = 5015
        #expect(a.finishTitle(.body, job) == "RAL 5015 Sky blue")
        #expect(a.finishLine(.body, job).ral?.number == 5015)
        // Clear over wood needs no number.
        #expect(!Appearance().finishLine(.neck, job).needsNumber)
    }

    @Test func metallicFinishesListThreeCoats() {
        for p in [Paint.candyRed, .lakePlacid] {
            var a = Appearance(); a.bodyPaint = p
            let line = a.finishLine(.body, PaintJob())
            #expect(line.coats.map(\.name) == ["Base coat", "Colour coat", "Clear coat"])
            #expect(line.coats.allSatisfy { $0.entry == "Not set" })
        }
        var a = Appearance(); a.bodyPaint = .fiestaRed
        #expect(a.finishLine(.body, PaintJob()).coats.isEmpty)
    }

    @Test func theShopsNumbersFillOnlyTheGaps() {
        var mine = PaintJob(); mine.references = ["black": 9005]
        var shop = PaintJob(); shop.references = ["black": 9011, "white": 9010]
        #expect(mine.filled(from: shop).references == ["black": 9005, "white": 9010])
    }

    @Test func longNotesAreBrokenIntoLinesWithoutLosingAny() {
        let text = String(repeating: "word ", count: 300) + "\n\nlast " + String(repeating: "x", count: 200)
        let lines = PaintOrderText.lines(text, width: 88)
        #expect(lines.allSatisfy { $0.count <= 88 })
        #expect(lines.joined().filter { !$0.isWhitespace } == text.filter { !$0.isWhitespace })
        #expect(PaintOrderText.lines("", width: 88).isEmpty)
    }

    @Test func ringsGoRoundTheirPickups() throws {
        let L = FretboardLayout(FretboardParameters())
        for kind in Pickup.Kind.allCases {
            var s = BodyShape(name: "T", points: [SIMD2(78, 0), SIMD2(0, 160), SIMD2(-320, 0), SIMD2(0, -160)])
            s[.neck] = .standard(.neck, kind, board: L)
            let m = HardwareModel(board: L, strings: StringSpacing(), body: s, neckZ: 1)
            var h = Hardware(); h.neckPickup.on = true
            let bare = m.pickups(h).flatMap(\.positions)
            h.neckPickup.ring = .gold
            let ringed = m.pickups(h)
            let p = ringed.flatMap(\.positions)
            #expect(p.count > bare.count && ringed.contains { $0.material == .metal(.gold) })
            // The ring covers the rout.
            let rout = Geometry2D.bounds([try #require(s[.neck]).ring(board: L)])
            let all = (p.reduce(p[0]) { simd_min($0, $1) }, p.reduce(p[0]) { simd_max($0, $1) })
            #expect(all.0.x <= rout.min.x && all.0.y <= rout.min.y && all.1.x >= rout.max.x && all.1.y >= rout.max.y)
        }
    }
}
