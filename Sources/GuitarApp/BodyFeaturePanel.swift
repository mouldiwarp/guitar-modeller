import SwiftUI
import GuitarKit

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
            HStack {
                FieldCaption("Saddles from the last fret")
                Spacer()
                LedReadout(text: String(format: "%.1f mm", store.layout.xLastFret - (project.body.shape?.bridge ?? BridgeMarker()).x(store.layout)),
                           color: Theme.haze, size: 10.5)
            }
            NumberField(title: "Setback", value: bridge(\.setback))
                .help("Added to the scale length for intonation or your bridge. 0 marks the theoretical scale length.")
            NumberField(title: "String span", value: bridge(\.span))
                .help("Outer string to outer string at the saddles: about 52 mm for a tune-o-matic, 56 mm for a vintage Strat bridge.")
            note("The green line on the body is where the saddles go. It follows the Fretboard Designer's scale length. The heel end of the board stays where it is on the body, so most of a change in scale goes to the nut: with \(store.params.fretCount) frets the saddles move \(String(format: "%.1f", 10 * pow(2, -Double(store.params.fretCount) / 12))) mm for every 10 mm of scale.")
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
            note("Drag a pickup on the outline to move it, use its slider, or type either distance: from the scale-length line (the saddle line with Setback at 0) to the near edge of the cavity, or from the cavity to the heel pocket. Rout sizes are typical ones: check them against the pickup you will fit.")
        }
    }

    // MARK: Carves

    private var carveSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionLabel("Comfort carves")
            BevelControls()
            CarveControls(title: "Belly carve (back)", key: \.belly, standard: .belly)
            CarveControls(title: "Access carve (treble cutaway)", key: \.access, standard: AccessField.standard(cutaway),
                          curved: true, widths: Carve.accessWidths, lengths: Carve.accessLengths,
                          positionHelp: "Along the cutaway's edge: 0 is at the neck pocket, 1 the tip of the horn.")
            if project.body.shape?.access != nil, cutaway == nil { note("This body has no treble cutaway, so the access carve is not cut.") }
            note("The forearm and belly carves are on the bass side; the access carve is in the top, along the treble cutaway, and can start right at the neck pocket. On the outline, drag any line to move its carve. The forearm's square handles turn it. The belly's end handles make it longer or shorter, and its middle one sets how far it reaches in. The access carve's end handles sit where it meets the edge of the body; drag its middle handle anywhere to bend the curve, and pull the two arms out for a rounder bend or push them in for a more pointed one. See the carves in 3D with FRONT and BACK.")
        }
    }
}

private extension BodyFeatureSections {
    var cutaway: Cutaway? {
        project.body.shape.flatMap {
            Cutaway(outline: BodyGeometry.counterClockwise($0.outline()), board: store.layout, fit: project.pocket.fit,
                    bassSide: BodyTrace.bassSign(trebleOnPlusY: store.markers.strings.trebleOnPlusY))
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
                NumberField(title: "Scale line to cavity", value: fromScaleLine)
                    .help("From the scale line (the scale length from the nut) to the cavity's bridge-side edge. Setback doesn't move pickups.")
                NumberField(title: "Cavity to heel pocket", value: toHeel)
                    .help("From the cavity's neck-side edge to the heel end of the neck pocket: the wood left between them.")
                LevelSlider(value: slide, range: 0...max(1, room)).frame(height: 18)
                    .help("Moves the pickup along the body, from the scale line to the heel pocket.")
                HStack(spacing: 8) {
                    FieldCaption("Centre from scale line")
                    Spacer()
                    LedReadout(text: String(format: "%.1f mm", pickup?.fromSaddle ?? 0), color: Theme.haze, size: 10.5)
                    LatchButton(title: "DEFAULT", on: false, height: 18) { project.body.shape?[slot]?.place(board: store.layout, fit: project.pocket.fit) }
                        .frame(width: 66)
                        .help(slot == .bridge ? "Back to the starting place: the cavity 36.5 mm from the scale line."
                              : slot == .neck ? "Back to the starting place: 5 mm of wood between the cavity and the heel pocket."
                              : "Back to the starting place: halfway between the neck and bridge pickups' starting places.")
                }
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
        var new = Pickup.standard(slot, kind, board: store.layout, fit: project.pocket.fit)
        // Swapping the kind keeps where it is, unless it was still at its starting place.
        if let old = pickup {
            var untouched = old
            untouched.place(board: store.layout, fit: project.pocket.fit)
            if abs(untouched.fromSaddle - old.fromSaddle) > 0.02 { new.fromSaddle = old.fromSaddle; new.slant = old.slant }
        }
        project.body.shape?[slot] = new
    }

    private var fromScaleLine: Binding<Double> {
        Binding(get: { pickup.map { tidy($0.fromScaleLine(board: store.layout)) } ?? 0 },
                set: { project.body.shape?[slot]?.setFromScaleLine($0, board: store.layout) })
    }
    private var toHeel: Binding<Double> {
        Binding(get: { pickup.map { tidy($0.toHeel(board: store.layout, fit: project.pocket.fit)) } ?? 0 },
                set: { project.body.shape?[slot]?.setToHeel($0, board: store.layout, fit: project.pocket.fit) })
    }
    /// The slider: the same distance as `fromScaleLine`, in steps of 0.1 mm.
    private var slide: Binding<Double> {
        Binding(get: { fromScaleLine.wrappedValue }, set: { fromScaleLine.wrappedValue = ($0 * 10).rounded() / 10 })
    }
    /// How far the cavity can move between the scale line and the heel pocket.
    private var room: Double { fromScaleLine.wrappedValue + toHeel.wrappedValue }
    private func tidy(_ v: Double) -> Double { (v * 100).rounded() / 100 }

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
    var curved = false
    var widths = Carve.widths, lengths = Carve.lengths
    var positionHelp = "Along the body: 0 is the tail, 1 the neck end."

    private var carve: Carve? { project.body.shape?[keyPath: key] }

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            LampCheck(text: title, on: Binding(get: { carve != nil },
                                               set: { project.body.shape?[keyPath: key] = $0 ? standard : nil }))
            if carve != nil {
                row("Depth", \.depth, 1...25, 1, "mm")
                row("Reach in", \.width, widths, 1, "mm")
                row("Length", \.length, lengths, 1, "mm")
                row("Position", \.position, 0...1, 2, "")
                row("Scoop", \.scoop, -1...1, 2, "")
                if curved {
                    row("Bend", \.roundness, -1...1, 2, "")
                    row("Lean", \.lean, 0.15...0.85, 2, "")
                }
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
        .help(name == "Position" ? positionHelp
              : name == "Bend" ? "The line's curve at its middle: below zero more pointed, above zero rounder. The same as the arms of its middle handle."
              : name == "Lean" ? "Where the line reaches furthest in: lower is nearer the neck pocket, higher nearer the horn."
              : name == "Scoop" ? "Below zero rounds the edge over, zero is a flat bevel, above zero scoops it." : name)
    }
}
