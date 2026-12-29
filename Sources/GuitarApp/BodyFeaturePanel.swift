import SwiftUI
import GuitarKit

/// What goes onto the body once its outline is settled: the bridge position, pickups, controls and comfort carves.
struct BodyFeatureSections: View {
    @EnvironmentObject var store: ModelStore
    @EnvironmentObject var project: ProjectController
    let editor: BodyEditor

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            bridgeSection
            pickupSection
            ControlSection(editor: editor)
            PlateSection(editor: editor)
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
            note("Drag a pickup on the outline to move it, use its slider, or type either distance: from the scale-length line (the saddle line with Setback at 0) to the near edge of the cavity, or from the cavity to the heel pocket. Rout sizes are typical ones: check them against the pickup you will fit with ROUT SHAPE.")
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
    @State private var showShape = false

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
                LatchButton(title: "ROUT SHAPE…", on: false, tint: Theme.haze, height: 20) { showShape = true }
                    .help("Opens this rout on its own, drawn large with its dimensions, to check and change its size and shape.")
                    .sheet(isPresented: $showShape) { RoutSheet(slot: slot).environmentObject(project) }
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

/// Knobs and switches, and the cavity behind them.
private struct ControlSection: View {
    @EnvironmentObject var store: ModelStore
    @EnvironmentObject var project: ProjectController
    let editor: BodyEditor

    private var controls: [BodyControl] { project.body.shape?.controls ?? [] }
    private var bassSide: Double { BodyTrace.bassSign(trebleOnPlusY: store.markers.strings.trebleOnPlusY) }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionLabel("Knobs and switches")
            HStack(spacing: 4) {
                ForEach([BodyControl.Kind.volume, .tone, .toggle], id: \.self) { kind in
                    LatchButton(title: "+ \(kind.isSwitch ? "SWITCH" : kind.title.uppercased())", on: false, tint: Theme.gold, height: 22) { add(kind) }
                }
            }
            ForEach(controls) { c in row(c) }
            if !controls.isEmpty {
                LampCheck(text: "Control cavity (back)", on: Binding(get: { project.body.shape?.cavity != nil },
                                                                     set: { project.body.shape?.cavity = $0 ? ControlCavity() : nil }))
                if project.body.shape?.cavity != nil {
                    slider("Reach", \.reach, 10...45, "From the middle of each control to the cavity's wall.")
                    slider("Top wood", \.roof, 2...20, "Wood left between the top and the cavity, which the controls are bolted through. Check it against your pots' and switch's thread length.")
                    slider("Ledge", \.ledge, 2...15, "How wide the ledge for the cover is, all round the cavity.")
                    slider("Cover", \.recess, 0...6, "How deep the cover is let into the back: its thickness. 0 leaves the ledge off.")
                    slider("Share", \.join, 0...200, "Controls no further apart than this share one cavity. One further off gets its own.")
                    if project.body.shape?.cavityShapes != nil {
                        LatchButton(title: "BACK TO THE AUTOMATIC SHAPE", on: false, height: 20) {
                            if let s = project.body.shape { editor.pushControls(s) }
                            project.body.shape?.automaticCavities()
                        }
                        note("Shaped by hand: the cavity stays where it is when the controls move, and Reach and Share no longer change it.")
                    } else {
                        note("Drag the round handles on the cavity's edge to shape it by hand. Double-click the edge to add one, ⌥-click one to remove it.")
                    }
                    lugRows
                }
            }
            Text("Each knob or toggle switch is a hole from the top right through the body, 6 mm unless you change it. A blade switch is a slot with two screw holes: its sizes are typical, so check them against yours. Drag them on the outline. The cavity follows them. Choose the knobs' look in step 4 (Guitar).")
                .font(.system(size: 10.5)).foregroundStyle(Theme.dim).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func note(_ text: String) -> some View {
        Text(text).font(.system(size: 10.5)).foregroundStyle(Theme.dim).fixedSize(horizontal: false, vertical: true)
    }

    private var lugs: [CoverLug] { project.body.shape?.coverLugs ?? [] }

    /// Why any of the half circles can't be cut.
    private var problems: [UUID: String] {
        guard !lugs.isEmpty, let s = project.body.shape else { return [:] }
        let ring = BodyGeometry.counterClockwise(s.outline())
        let pocket = project.body.showNeck ? NeckPocketToolpath.region(board: store.layout, neck: project.neck, project.pocket, body: s) : []
        let routs = s.routs(board: store.layout, outline: ring, pocket: pocket, fit: project.pocket.fit, bassSide: bassSide).kept
        let plan = s.controlPlan(outline: ring, blocked: routs.map(\.ring) + (pocket.count > 2 ? [pocket] : []))
        return Dictionary(uniqueKeysWithValues: plan.lugs.compactMap { l in l.problem.map { (l.lug.id, $0) } })
    }

    @ViewBuilder private var lugRows: some View {
        let problems = problems
        FieldCaption("Half circles for the cover")
        if lugs.count > 1 {
            NumberField(title: "Radius, all", value: Binding(get: { lugs.first?.radius ?? CoverLug.standardRadius }, set: { v in
                for i in lugs.indices { project.body.shape?.coverLugs?[i].radius = clamp(v, CoverLug.radii) }
            }))
        }
        ForEach(Array(lugs.enumerated()), id: \.element.id) { n, l in
            HStack(spacing: 6) {
                NumberField(title: "Radius \(n + 1)", value: Binding(get: { lugs.first { $0.id == l.id }?.radius ?? l.radius }, set: { v in
                    if let i = lugs.firstIndex(where: { $0.id == l.id }) { project.body.shape?.coverLugs?[i].radius = clamp(v, CoverLug.radii) }
                }))
                LatchButton(title: "REMOVE", on: false, tint: Theme.danger, height: 18) {
                    if let s = project.body.shape { editor.pushControls(s) }
                    project.body.shape?.removeLug(l.id)
                }
                .frame(width: 66)
            }
            if let problem = problems[l.id] {
                Text(problem).font(.system(size: 10.5)).foregroundStyle(Theme.danger).fixedSize(horizontal: false, vertical: true)
            }
        }
        note("Click the outer dashed line, the cover's edge, to leave a half circle of wood standing in the cavity there, level with the ledge, for a magnet or a screw. Drag its dot along the wall; ⌥-click it to remove it. It keeps clear of the dotted outlines: full-size (24 mm) pots, not minis, and the switches.")
    }

    private func row(_ c: BodyControl) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(c.kind.title.uppercased()).font(Theme.caption(10.5)).tracking(1).foregroundStyle(Theme.amber)
                Spacer()
                LatchButton(title: "REMOVE", on: false, tint: Theme.danger, height: 18) {
                    if let s = project.body.shape { editor.pushControls(s) }
                    project.body.shape?.removeControl(c.id)
                }
                .frame(width: 66)
            }
            if c.kind.isSwitch {
                HStack(spacing: 4) {
                    ForEach([BodyControl.Kind.toggle, .blade], id: \.self) { kind in
                        LatchButton(title: kind.rawValue.uppercased(), on: c.kind == kind, height: 20) {
                            if let i = controls.firstIndex(where: { $0.id == c.id }) { project.body.shape?.controls?[i].become(kind) }
                        }
                    }
                }
            }
            NumberField(title: c.kind == .blade ? "Slot width" : "Hole", value: value(c, get: { $0.hole }, set: { $0.hole = min(BodyControl.holes.upperBound, max(BodyControl.holes.lowerBound, $1)) }))
            if c.kind == .blade {
                NumberField(title: "Slot length", value: value(c, get: { $0.slotLength }, set: { $0.length = clamp($1, BodyControl.lengths) }))
                NumberField(title: "Between screws", value: value(c, get: { $0.screwSpan }, set: { $0.screws = clamp($1, BodyControl.screwSpans) }))
                    .help("Between the middles of the two screw holes. 0 leaves them out.")
                NumberField(title: "Screw hole", value: value(c, get: { $0.screwDiameter }, set: { $0.screwHole = clamp($1, BodyControl.screwHoles) }))
                NumberField(title: "Angle", value: value(c, get: { -($0.angle ?? 0) * bassSide }, set: { $0.angle = clamp(-$1 * bassSide, -180...180) }), unit: "°")
                    .help("0 is in line with the strings. Above zero turns its neck end toward the treble side.")
            }
            NumberField(title: "From saddle line", value: value(c, get: { $0.at.x - saddle }, set: { $0.at.x = $1 + saddle }))
                .help("Along the body from the saddle line: above zero toward the neck, below zero toward the tail.")
            NumberField(title: "From centre line", value: value(c, get: { -$0.at.y * bassSide }, set: { $0.at.y = -$1 * bassSide }))
                .help("Above zero on the treble side, below zero on the bass side.")
        }
    }

    private func clamp(_ v: Double, _ r: ClosedRange<Double>) -> Double { min(r.upperBound, max(r.lowerBound, v)) }

    private var saddle: Double { (project.body.shape?.bridge ?? BridgeMarker()).x(store.layout) }

    private func value(_ c: BodyControl, get: @escaping (BodyControl) -> Double, set: @escaping (inout BodyControl, Double) -> Void) -> Binding<Double> {
        Binding(get: { (get(controls.first { $0.id == c.id } ?? c) * 100).rounded() / 100 },
                set: { v in
                    guard let i = controls.firstIndex(where: { $0.id == c.id }) else { return }
                    set(&project.body.shape!.controls![i], v)
                })
    }

    private func add(_ kind: BodyControl.Kind) {
        guard let shape = project.body.shape else { return }
        let pocket = NeckPocketToolpath.region(board: store.layout, neck: project.neck, project.pocket, body: shape)
        let blocked = (shape.pickups ?? []).map { $0.ring(board: store.layout, bassSide: bassSide) } + [pocket]
        let at = shape.placeForControl(kind, board: store.layout, blocked: blocked, bassSide: bassSide)
        if controls.isEmpty, shape.cavity == nil { project.body.shape?.cavity = ControlCavity() }
        project.body.shape?.controls = controls + [BodyControl(kind, at: at)]
    }

    private func slider(_ name: String, _ key: WritableKeyPath<ControlCavity, Double>, _ range: ClosedRange<Double>, _ help: String) -> some View {
        let value = Binding(get: { (project.body.shape?.cavity ?? ControlCavity())[keyPath: key] },
                            set: { project.body.shape?.cavity?[keyPath: key] = $0 })
        return HStack(spacing: 6) {
            FieldCaption(name).frame(width: 62, alignment: .leading)
            LevelSlider(value: value, range: range).frame(height: 18)
            SliderValueBox(value: value, range: range, decimals: 1, unit: "mm")
        }
        .help(help)
    }
}

/// A Telecaster-style control plate and the cavity under it.
private struct PlateSection: View {
    @EnvironmentObject var store: ModelStore
    @EnvironmentObject var project: ProjectController
    let editor: BodyEditor

    private var plate: ControlPlate? { project.body.shape?.plate }
    private var bassSide: Double { BodyTrace.bassSign(trebleOnPlusY: store.markers.strings.trebleOnPlusY) }
    private var saddle: Double { (project.body.shape?.bridge ?? BridgeMarker()).x(store.layout) }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            SectionLabel("Telecaster control plate")
            LampCheck(text: "Control plate and cavity (top)", on: Binding(get: { plate != nil }, set: { $0 ? add() : remove() }))
            if let p = plate {
                HStack(spacing: 4) {
                    LatchButton(title: "SWITCH AT NECK END", on: !p.reversed, height: 20) { project.body.shape?.plate?.reversed = false }
                    LatchButton(title: "REVERSED", on: p.reversed, height: 20) { project.body.shape?.plate?.reversed = true }
                }
                field("From saddle line", get: { $0.at.x - saddle }, set: { $0.at.x = $1 + saddle })
                field("From centre line", get: { -$0.at.y * bassSide }, set: { $0.at.y = -$1 * bassSide })
                    .help("Above zero on the treble side, below zero on the bass side.")
                field("Angle", unit: "°", get: { -$0.angle * bassSide }, set: { $0.angle = clamp(-$1 * bassSide, -180...180) })
                    .help("0 is in line with the strings. Above zero turns its neck end toward the treble side.")
                field("Cavity depth", get: { $0.depth }, set: { $0.depth = clamp($1, ControlPlate.depths) })
                    .help("From the top. At least 4 mm of wood is always left under it.")
                field("Cavity length", get: { $0.cavityLength }, set: { $0.cavityLength = clamp($1, ControlPlate.lengths) })
                field("Cavity width", get: { $0.cavityWidth }, set: { $0.cavityWidth = clamp($1, ControlPlate.widths) })
                field("Plate length", get: { $0.length }, set: { $0.length = clamp($1, ControlPlate.lengths) })
                field("Plate width", get: { $0.width }, set: { $0.width = clamp($1, ControlPlate.widths) })
                field("Between screws", get: { $0.screws }, set: { $0.screws = clamp($1, ControlPlate.lengths) })
                field("Pilot hole", get: { $0.screwHole }, set: { $0.screwHole = clamp($1, ControlPlate.screwHoles) })
                LatchButton(title: "STANDARD SIZES", on: false, height: 20) { change { $0.resetSizes() } }
                Text("A standard plate, 160 x 32 mm with 149.2 mm between its screws, over a cavity cut from the top. The switch and pots hang from the plate, so they need no holes in the body. Drag it on the outline, or the square at its neck end to turn it. Plates differ by a millimetre or so: check yours.")
                    .font(.system(size: 10.5)).foregroundStyle(Theme.dim).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func clamp(_ v: Double, _ r: ClosedRange<Double>) -> Double { min(r.upperBound, max(r.lowerBound, v)) }

    private func field(_ title: String, unit: String = "mm", get: @escaping (ControlPlate) -> Double, set: @escaping (inout ControlPlate, Double) -> Void) -> some View {
        NumberField(title: title, value: Binding(get: { plate.map { (get($0) * 100).rounded() / 100 + 0 } ?? 0 }, set: { v in   // + 0: never "-0"
            guard var p = plate else { return }
            set(&p, v)
            project.body.shape?.plate = p
        }), unit: unit)
    }

    private func change(_ edit: (inout ControlPlate) -> Void) {
        guard let s = project.body.shape, var p = s.plate else { return }
        editor.pushControls(s)
        edit(&p)
        project.body.shape?.plate = p
    }

    private func add() {
        guard let s = project.body.shape else { return }
        editor.pushControls(s)
        let pocket = NeckPocketToolpath.region(board: store.layout, neck: project.neck, project.pocket, body: s)
        let blocked = (s.pickups ?? []).map { $0.ring(board: store.layout, bassSide: bassSide) } + [pocket]
        project.body.shape?.plate = s.placeForPlate(board: store.layout, blocked: blocked, bassSide: bassSide)
    }

    private func remove() {
        guard let s = project.body.shape else { return }
        editor.pushControls(s)
        project.body.shape?.plate = nil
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
