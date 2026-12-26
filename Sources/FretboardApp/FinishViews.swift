import SwiftUI
import SceneKit
import FretboardKit

/// The materials for the guitar as it stands, remade only when something they come from changes.
@MainActor
final class GuitarLook: ObservableObject {
    private struct Key: Equatable {
        var appearance: Appearance, points: [SIMD2<Double>], thickness: Double, markers: MarkerSettings, board: FretboardParameters
    }
    private var key: Key?
    private(set) var body = SCNMaterial(), neck = SCNMaterial(), board = SCNMaterial()
    private(set) var frets = SCNNode()
    private(set) var version = 0

    func update(_ appearance: Appearance, shape: BodyShape?, markers: MarkerSettings, layout: FretboardLayout) {
        let new = Key(appearance: appearance, points: shape?.points ?? [], thickness: shape?.thickness ?? 45,
                      markers: markers, board: layout.params)
        guard new != key else { return }
        key = new
        body = Finishing.material(.body, appearance, map: shape.map(Finishing.bodyMap), thickness: new.thickness)
        neck = Finishing.material(.neck, appearance, map: nil)
        board = Finishing.material(.board, appearance, map: Finishing.inlayMap(markers, layout))
        frets = Finishing.frets(layout, appearance)
        version &+= 1
    }
}

/// Woods and finishes, picked from the library.
struct FinishPanel: View {
    @EnvironmentObject var project: ProjectController

    var body: some View {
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

                SectionLabel("Body").padding(.top, 4)
                pick("Wood", \.bodyWood, Wood.bodies, \.title) { $0.grain.light }
                topRow
                pick("Finish", \.bodyPaint, Paint.allCases, \.title) { $0.coat.solid ?? $0.coat.tint * project.appearance.bodyWood.grain.light }
                sheen(\.bodySheen)

                SectionLabel("Neck").padding(.top, 4)
                pick("Wood", \.neckWood, Wood.necks, \.title) { $0.grain.light }
                pick("Finish", \.neckPaint, Paint.necks, \.title) { $0.coat.solid ?? $0.coat.tint * project.appearance.neckWood.grain.light }
                sheen(\.neckSheen)

                SectionLabel("Fretboard").padding(.top, 4)
                pick("Wood", \.boardWood, Wood.boards, \.title) { $0.grain.light }
                pick("Inlays", \.inlay, InlayStock.allCases, \.title) { $0.colour }
                pick("Frets", \.frets, FretStock.allCases, \.title) { $0.colour }

                Text("Saved with the project. The grain is drawn to look the part; real timber will differ.")
                    .font(.system(size: 10)).foregroundStyle(Theme.dim).fixedSize(horizontal: false, vertical: true)
            }
            .padding(12)
        }
        .gmCard()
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
