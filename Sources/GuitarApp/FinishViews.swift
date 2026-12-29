import SwiftUI
import SceneKit
import GuitarKit

/// The materials and hardware for the guitar as it stands, remade only when something they come from changes.
@MainActor
final class GuitarLook: ObservableObject {
    private struct Key: Equatable {
        var appearance: Appearance, hardware: Hardware, shape: BodyShape?, markers: MarkerSettings, board: FretboardParameters
        var neck: NeckParameters, nutSlot: NutSlotSettings, neckZ: Double
    }
    private var key: Key?
    private(set) var body = SCNMaterial(), neck = SCNMaterial(), board = SCNMaterial()
    private(set) var frets = SCNNode()
    /// Hardware carried by each part: on the body (pickups, bridge, strap pins), the board (nut) and the neck (tuners).
    private(set) var bodyHardware = SCNNode(), nut = SCNNode(), tuners = SCNNode()
    private(set) var version = 0

    func update(_ appearance: Appearance, hardware: Hardware, shape: BodyShape?, markers: MarkerSettings, layout: FretboardLayout,
                neck params: NeckParameters, nutSlot: NutSlotSettings, neckZ: Double = 0) {
        let new = Key(appearance: appearance, hardware: hardware, shape: shape, markers: markers, board: layout.params,
                      neck: params, nutSlot: nutSlot, neckZ: neckZ)
        guard new != key else { return }
        key = new
        body = Finishing.material(.body, appearance, map: shape.map(Finishing.bodyMap), thickness: shape?.thickness ?? 45)
        neck = Finishing.material(.neck, appearance, map: nil)
        board = Finishing.material(.board, appearance, map: Finishing.inlayMap(markers, layout))
        frets = Finishing.frets(layout, appearance)
        let model = HardwareModel(board: layout, strings: markers.strings, body: shape, neckZ: neckZ)
        var onBody = model.pickups(hardware)
        if shape != nil, let kind = hardware.bridge { onBody += model.bridgeParts(kind, hardware.bridgeFinish) }
        onBody += model.controls(hardware.knobStyle)
        if let pins = hardware.strapPins { onBody += model.strapPins(pins) }
        bodyHardware = Finishing.node(onBody)
        nut = Finishing.node(hardware.boneNut ? model.nut(slot: nutSlot, ledge: params.nutLedge(fenderNut: layout.params.fenderNut)) : [])
        tuners = Finishing.node(hardware.tuners.map {
            HardwareModel.tuners(NeckModel.tunerLayout(board: layout, neck: params, strings: markers.strings), $0)
        } ?? [])
        version &+= 1
    }
}

/// Puts `child` on `node` in place of whatever hardware it carried.
@MainActor
func fit(_ child: SCNNode, on node: SCNNode, as name: String) {
    node.childNode(withName: name, recursively: false)?.removeFromParentNode()
    child.name = name
    node.addChildNode(child)
}

/// Woods and finishes, picked from the library.
struct FinishPanel: View {
    @EnvironmentObject var project: ProjectController
    /// A picture of the guitar as it is on screen, for the paint order.
    var picture: () -> NSImage? = { nil }
    @State private var chart: FinishPart? = nil
    @State private var order: OrderPicture? = nil

    var body: some View {
        Group {
            if chart != nil {
                RALChart(part: Binding(get: { chart ?? .body }, set: { chart = $0 }), close: { chart = nil })
            } else {
                choices
            }
        }
        .frame(width: chart == nil ? 260 : 320)
        .gmCard()
        .sheet(item: $order) { PaintOrderSheet(picture: $0.image).environmentObject(project) }
    }

    private var choices: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                Menu {
                    ForEach(Appearance.presets, id: \.name) { p in Button(p.name) { project.appearance = p.value } }
                } label: {
                    Text("START FROM A LOOK").font(Theme.caption(10.5)).tracking(0.8)
                }
                .menuStyle(.borderlessButton)
                .padding(.horizontal, 8)
                .frame(maxWidth: .infinity, minHeight: 24)
                .background(LampFace(on: false, tint: Theme.gold))

                HStack(spacing: 4) {
                    LatchButton(title: "RAL CHART", on: false, tint: Theme.gold, height: 22) { chart = .body }
                    LatchButton(title: "PAINT ORDER…", on: false, tint: Theme.gold, height: 22) { order = OrderPicture(image: picture()) }
                }

                SectionLabel("Body").padding(.top, 4)
                pick("Wood", \.bodyWood, Wood.bodies, \.title) { $0.grain.light }
                topRow
                finish(.body, Paint.allCases)
                sheen(\.bodySheen)

                SectionLabel("Neck").padding(.top, 4)
                pick("Wood", \.neckWood, Wood.necks, \.title) { $0.grain.light }
                finish(.neck, Paint.necks)
                sheen(\.neckSheen)

                SectionLabel("Fretboard").padding(.top, 4)
                pick("Wood", \.boardWood, Wood.boards, \.title) { $0.grain.light }
                pick("Inlays", \.inlay, InlayStock.allCases, \.title) { $0.colour }
                pick("Frets", \.frets, FretStock.allCases, \.title) { $0.colour }

                HardwareControls()

                Text("Hardware is drawn in typical sizes, not to any maker's drawings.")
                    .font(.system(size: 10)).foregroundStyle(Theme.dim).fixedSize(horizontal: false, vertical: true)
                Text("Saved with the project. The grain is drawn to look the part; real timber will differ.")
                    .font(.system(size: 10)).foregroundStyle(Theme.dim).fixedSize(horizontal: false, vertical: true)
            }
            .padding(12)
        }
    }

    private func finishColour(_ p: Paint, _ part: FinishPart) -> RGB {
        p.coat.solid ?? p.coat.tint * (part == .body ? project.appearance.bodyWood : project.appearance.neckWood).grain.light
    }

    /// The finish, with its RAL number: off the chart, or one of the named finishes and the number the shop has
    /// given it.
    @ViewBuilder private func finish(_ part: FinishPart, _ paints: [Paint]) -> some View {
        let a = project.appearance, job = project.effectivePaint
        let chartColour = RALColour.find(a.ral(part)), p = a.paint(part)
        let title = a.finishTitle(part, job)
        row("Finish", colour: chartColour?.colour ?? finishColour(p, part), title: title) {
            Button("From the RAL chart…") { chart = part }
            ForEach(paints, id: \.self) { v in
                Button(RALColour.find(job.references[v.rawValue]).map { "\(v.title) (RAL \($0.number))" } ?? v.title) {
                    project.choosePaint(v, for: part)
                }
            }
        }
        if title.count > 20 {
            Text(title).font(.system(size: 10.5, weight: .semibold)).foregroundStyle(Theme.amber)
                .fixedSize(horizontal: false, vertical: true)
        }
        if chartColour == nil, !p.isClear {
            if p.isMetallic {
                coats(p)
            } else {
                HStack(spacing: 6) {
                    FieldCaption("RAL no.").frame(width: 54, alignment: .leading)
                    RALField(number: job.references[p.rawValue]) { project.setReference($0, for: p) }
                }
            }
        }
    }

    @ViewBuilder private func coats(_ p: Paint) -> some View {
        let system = project.effectivePaint.coats[p.rawValue] ?? CoatSystem()
        Text("Metallic: order each coat.").font(.system(size: 10)).foregroundStyle(Theme.dim)
        ForEach([("Base", \CoatSystem.base), ("Colour", \CoatSystem.colour), ("Clear", \CoatSystem.clear)], id: \.0) { name, key in
            HStack(spacing: 6) {
                FieldCaption(name).frame(width: 46, alignment: .leading)
                RALField(number: system[keyPath: key].ral) { n in
                    var s = system; s[keyPath: key].ral = n; project.setCoats(s, for: p)
                }
                .frame(width: 58)
                TextField("note", text: Binding(get: { system[keyPath: key].note },
                                                set: { var s = system; s[keyPath: key].note = $0; project.setCoats(s, for: p) }))
                    .textFieldStyle(.plain).font(.system(size: 11)).foregroundStyle(Theme.amber)
                    .padding(.horizontal, 6).padding(.vertical, 3).gmWell()
            }
        }
    }

    private func swatch(_ c: RGB) -> some View {
        RoundedRectangle(cornerRadius: 3).fill(Color(.sRGB, red: c.x, green: c.y, blue: c.z))
            .frame(width: 14, height: 14)
            .overlay(RoundedRectangle(cornerRadius: 3).stroke(Theme.offwhite.opacity(0.35), lineWidth: 0.5))
    }

    private func row<Content: View>(_ name: String, colour: RGB?, title: String, @ViewBuilder items: () -> Content) -> some View {
        HStack(spacing: 6) {
            FieldCaption(name).frame(width: 46, alignment: .leading)
            if let colour { swatch(colour) } else { Color.clear.frame(width: 14, height: 14) }
            Menu(content: items) {
                Text(title).font(.system(size: 11.5, weight: .semibold)).foregroundStyle(Theme.amber).lineLimit(1)
            }
            .menuStyle(.borderlessButton)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .gmWell()
        }
    }

    private func pick<T: Hashable>(_ name: String, _ key: WritableKeyPath<Appearance, T>, _ all: [T], _ title: KeyPath<T, String>,
                                   colour: (T) -> RGB) -> some View {
        let now = project.appearance[keyPath: key]
        return row(name, colour: colour(now), title: now[keyPath: title]) {
            ForEach(all, id: \.self) { v in Button(v[keyPath: title]) { project.appearance[keyPath: key] = v } }
        }
    }

    private var topRow: some View {
        let top = project.appearance.topWood
        return row("Top", colour: top?.grain.light, title: top?.title ?? "No cap") {
            Button("No cap") { project.appearance.topWood = nil }
            ForEach(Wood.tops, id: \.self) { w in Button(w.title) { project.appearance.topWood = w } }
        }
    }

    private func sheen(_ key: WritableKeyPath<Appearance, Sheen>) -> some View {
        HStack(spacing: 4) {
            FieldCaption("Sheen").frame(width: 46, alignment: .leading)
            ForEach(Sheen.allCases, id: \.self) { s in
                LatchButton(title: s.title.uppercased(), on: project.appearance[keyPath: key] == s, tint: Theme.gold, height: 20) {
                    project.appearance[keyPath: key] = s
                }
            }
        }
    }
}

/// Which hardware is shown, and in what.
struct HardwareControls: View {
    @EnvironmentObject var project: ProjectController

    var body: some View {
        SectionLabel("Pickups").padding(.top, 4)
        let fitted = Pickup.Slot.allCases.filter { project.body.shape?[$0] != nil }
        if fitted.isEmpty {
            Text("No pickup routs yet: add them in step 2 (Body).")
                .font(.system(size: 10)).foregroundStyle(Theme.dim).fixedSize(horizontal: false, vertical: true)
        }
        ForEach(fitted, id: \.self) { slot in
            if let kind = project.body.shape?[slot]?.kind { pickup(slot, kind) }
        }

        SectionLabel("Hardware").padding(.top, 4)
        optional("Bridge", \.bridge, BridgeHardware.allCases, \.title)
        if project.hardware.bridge != nil {
            choice("Metal", project.hardware.bridgeFinish.title) {
                ForEach(MetalFinish.allCases, id: \.self) { m in Button(m.title) { project.hardware.bridgeFinish = m } }
            }
        }
        if !(project.body.shape?.controls ?? []).isEmpty || project.body.shape?.plate != nil {
            choice("Knobs", project.hardware.knobStyle.title) {
                ForEach(KnobStyle.allCases, id: \.self) { k in Button(k.title) { project.hardware.knobs = k } }
            }
        }
        optional("Tuners", \.tuners, MetalFinish.allCases, \.title)
        optional("Pins", \.strapPins, MetalFinish.allCases, \.title)
        choice("Nut", project.hardware.boneNut ? "Bone" : "Off") {
            Button("Bone") { project.hardware.boneNut = true }
            Button("Off") { project.hardware.boneNut = false }
        }
    }

    @ViewBuilder private func pickup(_ slot: Pickup.Slot, _ kind: Pickup.Kind) -> some View {
        let style = project.hardware[slot]
        LatchButton(title: "\(slot.rawValue) \(kind.title)".uppercased(), on: style.on, tint: Theme.gold, height: 20) {
            project.hardware[slot].on.toggle()
        }
        if style.on {
            switch kind {
            case .humbucker:
                choice("Cover", style.cover?.title ?? "None") {
                    Button("None") { project.hardware[slot].cover = nil }
                    ForEach(MetalFinish.allCases, id: \.self) { m in Button(m.title) { project.hardware[slot].cover = m } }
                }
                if style.cover == nil {
                    choice("Bobbins", style.bobbins.title) {
                        ForEach(Bobbins.allCases, id: \.self) { v in Button(v.title) { project.hardware[slot].bobbins = v } }
                    }
                }
            case .p90:
                choice("Cover", style.p90.title) {
                    ForEach(P90Cover.allCases, id: \.self) { v in Button(v.title) { project.hardware[slot].p90 = v } }
                }
            case .single:
                EmptyView()
            }
            choice("Ring", style.ring?.title ?? "Off") {
                Button("Off") { project.hardware[slot].ring = nil }
                ForEach(PickupRing.allCases, id: \.self) { v in Button(v.title) { project.hardware[slot].ring = v } }
            }
        }
    }

    /// A menu with "Off" first.
    private func optional<T: Hashable>(_ name: String, _ key: WritableKeyPath<Hardware, T?>, _ all: [T], _ title: KeyPath<T, String>) -> some View {
        choice(name, project.hardware[keyPath: key]?[keyPath: title] ?? "Off") {
            Button("Off") { project.hardware[keyPath: key] = nil }
            ForEach(all, id: \.self) { v in Button(v[keyPath: title]) { project.hardware[keyPath: key] = v } }
        }
    }

    private func choice<Content: View>(_ name: String, _ title: String, @ViewBuilder items: () -> Content) -> some View {
        HStack(spacing: 6) {
            FieldCaption(name).frame(width: 54, alignment: .leading)
            Menu(content: items) {
                Text(title).font(.system(size: 11.5, weight: .semibold)).foregroundStyle(Theme.amber).lineLimit(1)
            }
            .menuStyle(.borderlessButton)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .gmWell()
        }
    }
}
