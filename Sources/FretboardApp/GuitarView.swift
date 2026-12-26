import SwiftUI
import SceneKit
import FretboardKit

/// Step 4: the whole guitar put together (body with its neck pocket, neck, fretboard), which can be pulled apart
/// into its parts with the EXPLODE slider. Everything is in the body's frame: X0 the heel end of the board, Z0 the
/// body top, the neck and board sitting in the pocket.
struct GuitarView: View {
    @EnvironmentObject var store: ModelStore
    @EnvironmentObject var project: ProjectController
    @EnvironmentObject var neckStore: NeckStore
    @State private var preset: ViewPreset = .iso
    @State private var presetToken = 0
    @StateObject private var bodyCache = BodyMesh.Cache()
    @StateObject private var look = GuitarLook()
    @State private var snap = SnapshotBox()
        @AppStorage("guitarExplode") private var explode = 0.0
    @AppStorage("guitarShowBody") private var showBody = true
    @AppStorage("guitarShowNeck") private var showNeck = true
    @AppStorage("guitarShowBoard") private var showBoard = true

    private var layout: FretboardLayout { store.layout }
    private var neckOffset: Double { NeckPocketToolpath.neckZOffset(board: layout, neck: project.neck, project.pocket) }

    var body: some View {
        let _ = look.update(project.appearance, hardware: project.hardware, shape: project.body.shape, markers: store.markers, layout: layout,
                            neck: project.neck, nutSlot: project.toolpath.settings.nutSlot, neckZ: neckOffset)
        return VStack(spacing: 0) {
            HStack(spacing: 0) {
            FinishPanel(picture: { snap.picture() }).padding(.leading, 10).padding(.vertical, 10)
            GuitarViewer(body: showBody ? bodyCache.mesh : nil, saddle: showBody && project.hardware.bridge == nil ? saddle : nil, neck: showNeck ? neckStore.mesh : nil, board: showBoard ? store.mesh : nil,
                         neckOffset: neckOffset, explode: explode,
                         version: bodyCache.version &* 31 &+ neckStore.version &* 7 &+ store.meshVersion &* 3
                            &+ ((showBody ? 1 : 0) + (showNeck ? 2 : 0) + (showBoard ? 4 : 0) + (project.hardware.bridge == nil ? 0 : 8)) &* 1_000_003,
                         preset: preset, presetToken: presetToken, look: look, lookVersion: look.version, snap: snap)
                .clipShape(RoundedRectangle(cornerRadius: 8))
                .padding(1)
                .gmCard()
                .overlay(alignment: .topLeading) { notes.padding(14) }
                .overlay(alignment: .topTrailing) {
                    if neckStore.building {
                        Text("BUILDING NECK…").font(Theme.caption(10)).tracking(1).foregroundStyle(Theme.amber).padding(12)
                    }
                }
                .padding(10)
            }
            HStack(spacing: 14) {
                HStack(spacing: 4) {
                    ForEach(ViewPreset.allCases) { p in
                        LatchButton(title: p.title.uppercased(), on: p == preset) { preset = p; presetToken += 1 }.frame(width: 66)
                    }
                }
                LatchButton(title: "RE-CENTRE", on: false, tint: Theme.haze) { presetToken += 1 }.frame(width: 82)
                Rectangle().fill(Theme.gold.opacity(0.25)).frame(width: 1, height: 20)
                LatchButton(title: "BODY", on: showBody, tint: Theme.haze) { showBody.toggle() }.frame(width: 56)
                LatchButton(title: "NECK", on: showNeck, tint: Theme.haze) { showNeck.toggle() }.frame(width: 56)
                LatchButton(title: "BOARD", on: showBoard, tint: Theme.haze) { showBoard.toggle() }.frame(width: 60)
                Rectangle().fill(Theme.gold.opacity(0.25)).frame(width: 1, height: 20)
                FieldCaption("Explode")
                LevelSlider(value: $explode, range: 0...1).frame(width: 160, height: 20)
                LatchButton(title: explode > 0 ? "ASSEMBLE" : "EXPLODE", on: explode > 0, tint: Theme.gold) {
                    withAnimation { explode = explode > 0 ? 0 : 1 }
                }
                .frame(width: 84)
                Spacer()
            }
            .padding(.horizontal, 14)
            .frame(height: 48)
            .background(Theme.obsidian.opacity(0.88))
            .overlay(alignment: .top) { Rectangle().fill(Theme.gold.opacity(0.4)).frame(height: 1) }
        }
        .onAppear { rebuild() }
        .onChange(of: project.neck) { _ in rebuild() }
        .onChange(of: project.pocket) { _ in rebuild() }
        .onChange(of: project.body.shape) { _ in rebuild() }
        .onChange(of: project.body.showNeck) { _ in rebuild() }
        .onChange(of: store.meshVersion) { _ in rebuild() }
        .onChange(of: store.errors) { _ in rebuild() }
        .onChange(of: store.markers.strings) { _ in rebuild() }
    }

    @ViewBuilder private var notes: some View {
        let lines: [String] = [
            project.body.shape == nil ? "No body yet: make one in step 2 (Body)." : nil,
            !store.errors.isEmpty ? "Fix the fretboard in step 1 first." : nil,
            !neckStore.errors.isEmpty ? "The neck has problems: see step 3 (Neck)." : nil,
        ].compactMap { $0 } + bodyCache.warnings
        if !lines.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                ForEach(lines, id: \.self) { Text($0) }
            }
            .font(Theme.heading(11.5)).foregroundStyle(Theme.amber)
            .padding(.horizontal, 10).padding(.vertical, 6)
            .background(RoundedRectangle(cornerRadius: 6).fill(Theme.obsidian.opacity(0.85)))
            .allowsHitTesting(false)
        }
    }

    private func rebuild() {
        neckStore.update(board: store.params, boardErrors: store.errors, neck: project.neck, strings: store.markers.strings,
                         body: project.body.shape)
        // The assembled guitar always has its neck pocket, whatever the Body tab is showing.
        if let shape = project.body.shape, store.errors.isEmpty {
            bodyCache.update(.init(shape, store: store, project: project, pocketed: true))
        }
    }

    private var saddle: (SIMD3<Double>, SIMD3<Double>)? {
        guard let shape = project.body.shape, store.errors.isEmpty else { return nil }
        let b = shape.bridge ?? BridgeMarker(), x = b.x(layout)
        return (SIMD3(x, -b.span / 2, 0.4), SIMD3(x, b.span / 2, 0.4))
    }
}

/// The SceneKit view for the assembled guitar. `explode` (0…1) lifts the neck clear of the pocket and the board clear
/// of the neck, so each part can be seen on its own.
struct GuitarViewer: NSViewRepresentable {
    let body: IndexedMesh?
    let saddle: (SIMD3<Double>, SIMD3<Double>)?
    let neck: IndexedMesh?
    let board: IndexedMesh?
    let neckOffset: Double
    let explode: Double
    let version: Int
    let preset: ViewPreset
    let presetToken: Int
    let look: GuitarLook
    let lookVersion: Int
    let snap: SnapshotBox

    /// How far each part moves when fully exploded (mm): the neck up out of the pocket, the board up off the neck.
    static let neckLift = 90.0, boardLift = 60.0

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> SCNView {
        let view = ZoomSCNView()
        let scene = SCNScene()
        view.scene = scene
        view.backgroundColor = NSColor(srgbRed: 0x0A / 255, green: 0x0A / 255, blue: 0x0A / 255, alpha: 1)
        view.allowsCameraControl = true
        view.antialiasingMode = .multisampling4X
        let c = context.coordinator
        scene.rootNode.addChildNode(c.modelNode)
        c.modelNode.eulerAngles.x = -.pi / 2
        let cam = SCNCamera()
        cam.zNear = 1; cam.zFar = 20000; cam.fieldOfView = 38
        // The guitar is long and the view wide: fit the width, not the height.
        cam.projectionDirection = .horizontal
        c.cameraNode.camera = cam
        scene.rootNode.addChildNode(c.cameraNode)
        view.pointOfView = c.cameraNode
        for (angles, intensity) in [(SCNVector3(-0.9, 0.5, 0), 1000.0), (SCNVector3(-0.4, -2.4, 0), 450), (SCNVector3(0.9, 0.3, 0), 300)] {
            let n = SCNNode(); n.light = SCNLight(); n.light!.type = .directional; n.light!.intensity = intensity
            n.eulerAngles = angles; scene.rootNode.addChildNode(n)
        }
        let amb = SCNNode(); amb.light = SCNLight(); amb.light!.type = .ambient; amb.light!.intensity = 300
        scene.rootNode.addChildNode(amb)
        Finishing.light(scene)
        c.view = view
        snap.view = view
        view.onResize = { [weak c] in c?.frame(preset: c?.lastPreset ?? .iso) }
        return view
    }

    func updateNSView(_ view: SCNView, context: Context) {
        let c = context.coordinator
        c.lift = explode * (Self.neckLift + Self.boardLift)
        if c.builtVersion != version {
            c.builtVersion = version
            c.bodyNode.geometry = body.map { ModelViewer.Coordinator.geometry(from: $0, smoothTop: false, smoothBack: true, color: NSColor(calibratedRed: 0.62, green: 0.50, blue: 0.36, alpha: 1)) }
            c.bodyNode.childNodes.forEach { $0.removeFromParentNode() }
            if body != nil, let saddle { c.bodyNode.addChildNode(ModelViewer.Coordinator.stroke(saddle.0, saddle.1, color: ModelViewer.Coordinator.markColor)) }
            c.neckNode.geometry = neck.map { NeckViewer.Coordinator.geometry($0, color: NSColor(calibratedRed: 0.86, green: 0.71, blue: 0.48, alpha: 1)) }
            c.boardNode.geometry = board.map { NeckViewer.Coordinator.geometry($0, color: NSColor(calibratedRed: 0.30, green: 0.17, blue: 0.10, alpha: 1)) }
            let old = c.bounds
            c.bounds = Self.bounds([body.map { ($0, 0.0) }, neck.map { ($0, neckOffset) }, board.map { ($0, neckOffset) }])
            // Frame on first show, and again when the parts change size (the neck arriving after its build, a part
            // hidden), unless the camera has been moved by hand.
            if let b = c.bounds, old.map({ simd_distance($0.0, b.0) + simd_distance($0.1, b.1) > 1 }) ?? true,
               !(c.view?.userMoved ?? false) {
                c.frame(preset: c.lastPreset)
            }
        }
        if c.builtLook != lookVersion || c.dressed != version {
            c.builtLook = lookVersion
            c.dressed = version
            Finishing.dress(c.bodyNode, look.body)
            Finishing.dress(c.neckNode, look.neck)
            Finishing.dress(c.boardNode, look.board)
            c.boardNode.childNodes.forEach { $0.removeFromParentNode() }
            if board != nil {
                c.boardNode.addChildNode(look.frets)
                fit(look.nut, on: c.boardNode, as: "nut")
            }
            fit(body != nil ? look.bodyHardware : SCNNode(), on: c.bodyNode, as: "hardware")
            fit(neck != nil ? look.tuners : SCNNode(), on: c.neckNode, as: "tuners")
        }
        c.neckNode.position = SCNVector3(0, 0, neckOffset + explode * Self.neckLift)
        c.boardNode.position = SCNVector3(0, 0, neckOffset + explode * (Self.neckLift + Self.boardLift))
        if c.lastPresetToken != presetToken {
            c.lastPresetToken = presetToken
            c.lastPreset = preset
            c.view?.resetUserMoved()
            c.frame(preset: preset)
        }
    }

    private static func bounds(_ parts: [(IndexedMesh, Double)?]) -> (SIMD3<Double>, SIMD3<Double>)? {
        var lo: SIMD3<Double>?, hi: SIMD3<Double>?
        for case let (m, dz)? in parts where m.triangleCount > 0 {
            let a = m.boundsMin + SIMD3(0, 0, dz), b = m.boundsMax + SIMD3(0, 0, dz)
            lo = lo.map { simd_min($0, a) } ?? a
            hi = hi.map { simd_max($0, b) } ?? b
        }
        guard let lo, let hi else { return nil }
        return (lo, hi)
    }

    @MainActor
    final class Coordinator: NSObject {
        let modelNode = SCNNode(), bodyNode = SCNNode(), neckNode = SCNNode(), boardNode = SCNNode()
        let cameraNode = SCNNode()
        weak var view: ZoomSCNView?
        var builtVersion = -1, lastPresetToken = 0, builtLook = -1, dressed = -1
        var lastPreset: ViewPreset = .iso
        var bounds: (SIMD3<Double>, SIMD3<Double>)?
        /// How far the exploded parts are lifted now, so a view frames them where they are.
        var lift = 0.0

        override init() {
            super.init()
            for n in [bodyNode, neckNode, boardNode] { modelNode.addChildNode(n) }
        }

        func frame(preset: ViewPreset) {
            var (lo, hi) = bounds ?? (SIMD3(-300, -200, -50), SIMD3(700, 200, 50))
            hi.z += lift
            let centre = (lo + hi) / 2
            let size = max(hi.x - lo.x, hi.y - lo.y, 100)
            let dir: SIMD3<Double>, up: SIMD3<Double>
            var dist = size * (preset == .iso ? 1.8 : 1.6)
            switch preset {
            case .iso: dir = simd_normalize(SIMD3(0.45, -0.75, 0.65)); up = SIMD3(0, 0, 1)
            case .top: dir = SIMD3(0, 0, 1); up = SIMD3(0, 1, 0)
            case .side: dir = SIMD3(0, -1, 0); up = SIMD3(0, 0, 1)
            case .heelEnd: dir = SIMD3(-1, 0, 0); up = SIMD3(0, 0, 1); dist = max(hi.y - lo.y, 200) * 1.8
            case .nutEnd: dir = SIMD3(1, 0, 0); up = SIMD3(0, 0, 1); dist = max(hi.y - lo.y, 200) * 1.8
            }
            func world(_ p: SIMD3<Double>) -> SCNVector3 { SCNVector3(p.x, p.z, -p.y) }
            cameraNode.position = world(centre + dir * dist)
            cameraNode.look(at: world(centre), up: world(up), localFront: SCNVector3(0, 0, -1))
            view?.useCamera(cameraNode, target: world(centre))
        }
    }
}
