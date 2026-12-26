import SwiftUI
import FretboardKit

/// What goes onto the body once its outline is settled: the bridge position, pickups and comfort carves.
struct BodyFeatureSections: View {
    @EnvironmentObject var store: ModelStore
    @EnvironmentObject var project: ProjectController

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            bridgeSection
            pickupSection
            carveSection
        }
    }

    private func note(_ text: String) -> some View {
        Text(text).font(.system(size: 10.5)).foregroundStyle(Theme.dim).fixedSize(horizontal: false, vertical: true)
    }

    // MARK: Bridge

    private var bridgeSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionLabel("Bridge position")
            HStack {
                FieldCaption("Saddles from the nut")
                Spacer()
                LedReadout(text: String(format: "%.1f mm", store.layout.xNut - (project.body.shape?.bridge ?? BridgeMarker()).x(store.layout)),
                           color: Theme.haze, size: 10.5)
            }
            NumberField(title: "Setback", value: bridge(\.setback))
                .help("Added to the scale length for intonation or your bridge. 0 marks the theoretical scale length.")
            NumberField(title: "String span", value: bridge(\.span))
                .help("Outer string to outer string at the saddles: about 52 mm for a tune-o-matic, 56 mm for a vintage Strat bridge.")
            note("The green line on the body is where the saddles go. It follows the Fretboard Designer's scale length.")
        }
    }

    private func bridge(_ key: WritableKeyPath<BridgeMarker, Double>) -> Binding<Double> {
        Binding(get: { (project.body.shape?.bridge ?? BridgeMarker())[keyPath: key] },
                set: { v in
                    var b = project.body.shape?.bridge ?? BridgeMarker()
                    b[keyPath: key] = v
                    project.body.shape?.bridge = b
                })
    }

    // MARK: Pickups

    private var pickupSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionLabel("Pickups")
            ForEach([Pickup.Slot.neck, .middle, .bridge], id: \.self) { slot in
                PickupRow(slot: slot)
            }
            note("Drag a pickup on the outline to move it, or type its distance from the scale-length line, toward the neck (the saddle line with Setback at 0). Rout sizes are typical ones: check them against the pickup you will fit.")
        }
    }

    // MARK: Carves

    private var carveSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionLabel("Comfort carves")
            BevelControls()
            CarveControls(title: "Belly carve (back)", key: \.belly, standard: .belly)
            note("Both are on the bass side. On the outline, drag the forearm line to move it, or a square handle to turn it. See the carves in 3D with FRONT and BACK.")
        }
    }
}

private struct PickupRow: View {
    @EnvironmentObject var store: ModelStore
    @EnvironmentObject var project: ProjectController
    let slot: Pickup.Slot
    @State private var showSize = false

    private var pickup: Pickup? { project.body.shape?[slot] }

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 4) {
                FieldCaption(slot.rawValue).frame(width: 46, alignment: .leading)
                LatchButton(title: "NONE", on: pickup == nil, tint: Theme.haze, height: 20) { project.body.shape?[slot] = nil }
                ForEach(Pickup.Kind.allCases, id: \.self) { kind in
                    LatchButton(title: kind == .single ? "SINGLE" : kind == .p90 ? "P90" : "HUMB", on: pickup?.kind == kind,
                                tint: Theme.gold, height: 20) { choose(kind) }
                }
            }
            if pickup != nil {
                NumberField(title: "From scale line", value: value(\.fromSaddle))
                    .help("From the theoretical saddle line (the scale length from the nut) toward the neck. Setback doesn't move pickups.")
                NumberField(title: "Slant", value: value(\.slant), unit: "°")
                    .help("Turns the pickup so its treble end is nearer the bridge.")
                LatchButton(title: showSize ? "HIDE ROUT SIZE" : "ROUT SIZE", on: showSize, tint: Theme.haze, height: 18) { showSize.toggle() }
                if showSize {
                    NumberField(title: "Width", value: value(\.width))
                    NumberField(title: "Length", value: value(\.length))
                    NumberField(title: "Depth", value: value(\.depth))
                }
            }
        }
    }

    private func choose(_ kind: Pickup.Kind) {
        guard pickup?.kind != kind else { return }
        var new = Pickup.standard(slot, kind, board: store.layout)
        // Swapping the kind keeps where it is.
        if let old = pickup { new.fromSaddle = old.fromSaddle; new.slant = old.slant }
        project.body.shape?[slot] = new
    }

    private func value(_ key: WritableKeyPath<Pickup, Double>) -> Binding<Double> {
        Binding(get: { pickup?[keyPath: key] ?? 0 }, set: { project.body.shape?[slot]?[keyPath: key] = $0 })
    }
}

private struct BevelControls: View {
    @EnvironmentObject var project: ProjectController
    private var bevel: Bevel? { project.body.shape?.forearm }

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            LampCheck(text: "Forearm carve (top)", on: Binding(get: { bevel != nil },
                                                               set: { project.body.shape?.forearm = $0 ? .forearm : nil }))
            if bevel != nil {
                row("Angle", \.angle, Bevel.angles, 1, "°", "The line's angle to the strings; above zero it runs out toward the neck.")
                row("Along", \.position, 0.05...0.6, 2, "", "Where the line is along the body: 0 is the tail, 1 the neck end.")
                row("From edge", \.inset, 10...180, 1, "mm", "How far in from the bass edge the line is, at that place along the body.")
                row("Depth", \.depth, 1...25, 1, "mm", "How far below the top the flat face is at the deepest point of the edge.")
                LatchButton(title: "RESET THIS CARVE", on: false, height: 18) { project.body.shape?.forearm = .forearm }
            }
        }
    }

    private func row(_ name: String, _ field: WritableKeyPath<Bevel, Double>, _ range: ClosedRange<Double>, _ decimals: Int,
                     _ unit: String, _ help: String) -> some View {
        let value = Binding(get: { (bevel ?? .forearm)[keyPath: field] }, set: { project.body.shape?.forearm?[keyPath: field] = $0 })
        return HStack(spacing: 6) {
            FieldCaption(name).frame(width: 62, alignment: .leading)
            LevelSlider(value: value, range: range).frame(height: 18)
            SliderValueBox(value: value, range: range, decimals: decimals, unit: unit)
        }
        .help(help)
    }
}

private struct CarveControls: View {
    @EnvironmentObject var project: ProjectController
    let title: String
    let key: WritableKeyPath<BodyShape, Carve?>
    let standard: Carve

    private var carve: Carve? { project.body.shape?[keyPath: key] }

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            LampCheck(text: title, on: Binding(get: { carve != nil },
                                               set: { project.body.shape?[keyPath: key] = $0 ? standard : nil }))
            if carve != nil {
                row("Depth", \.depth, 1...25, 1, "mm")
                row("Reach in", \.width, 20...180, 1, "mm")
                row("Length", \.length, 60...450, 1, "mm")
                row("Position", \.position, 0...1, 2, "")
                row("Scoop", \.scoop, -1...1, 2, "")
                LatchButton(title: "RESET THIS CARVE", on: false, height: 18) { project.body.shape?[keyPath: key] = standard }
            }
        }
    }

    private func row(_ name: String, _ field: WritableKeyPath<Carve, Double>, _ range: ClosedRange<Double>, _ decimals: Int, _ unit: String) -> some View {
        let value = Binding(get: { (carve ?? standard)[keyPath: field] },
                            set: { project.body.shape?[keyPath: key]?[keyPath: field] = $0 })
        return HStack(spacing: 6) {
            FieldCaption(name).frame(width: 62, alignment: .leading)
            LevelSlider(value: value, range: range).frame(height: 18)
            SliderValueBox(value: value, range: range, decimals: decimals, unit: unit)
        }
        .help(name == "Position" ? "Along the body: 0 is the tail, 1 the neck end."
              : name == "Scoop" ? "Below zero rounds the edge over, zero is a flat bevel, above zero scoops it." : name)
    }
}
