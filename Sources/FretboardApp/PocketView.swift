import SwiftUI
import SceneKit
import UniformTypeIdentifiers
import simd
import FretboardKit

/// The neck pocket job and the block it is shown in, rebuilt when the board, neck or pocket settings change.
@MainActor
final class PocketStore: ObservableObject {
    @Published private(set) var job: NeckPocketJob?
    @Published private(set) var block: IndexedMesh?
    @Published private(set) var errors: [String] = []
    @Published private(set) var warnings: [String] = []
    @Published private(set) var version = 0
    private var lastKey: (FretboardParameters, NeckParameters, NeckPocketSettings, CNCSettings, BodyShape?)?

    func update(board: FretboardParameters, boardErrors: [String], neck: NeckParameters, pocket: NeckPocketSettings, cnc: CNCSettings, body: BodyShape? = nil) {
        if let k = lastKey, k.0 == board, k.1 == neck, k.2 == pocket, k.3 == cnc, k.4 == body { return }
        lastKey = (board, neck, pocket, cnc, body)
        defer { version += 1 }
        guard boardErrors.isEmpty else {
            errors = ["Fix the fretboard in the Fretboard Designer tab first."]; job = nil; block = nil; warnings = []
            return
        }
        let L = FretboardLayout(board)
        errors = neck.problems(board: board) + NeckPocketToolpath.validate(board: L, neck: neck, pocket, body: body)
        warnings = errors.isEmpty ? NeckPocketToolpath.warnings(board: L, neck: neck, pocket, body: body) : []
        guard errors.isEmpty else { job = nil; block = nil; return }
        job = NeckPocketToolpath.generate(board: L, neck: neck, settings: pocket, cnc: cnc, body: body)
        block = NeckPocketToolpath.blockMesh(board: L, neck: neck, pocket, body: body)
    }

    func exportGCode() {
        guard let job else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [UTType(filenameExtension: "nc") ?? .plainText]
        panel.nameFieldStringValue = "neck_pocket.nc"
        panel.message = "The neck pocket, a separate job on the body. Z0 = body surface, X0 = heel end of the board, Y0 = centre line."
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do { try job.gcode.write(to: url, atomically: true, encoding: .utf8) } catch { NSAlert(error: error).runModal() }
    }
}

// MARK: - Tab

/// The Neck Pocket tab: settings, the pocket in a block of body wood with the neck in it, and its G-code.
struct PocketView: View {
    @EnvironmentObject var store: ModelStore
    @EnvironmentObject var project: ProjectController
    @EnvironmentObject var neckStore: NeckStore
    @EnvironmentObject var toolpathStore: ToolpathStore
    @EnvironmentObject var pocketStore: PocketStore
    @State private var preset: ViewPreset = .iso
    @State private var presetToken = 0
    @AppStorage("pocketShowNeck") private var showNeck = true
    @AppStorage("pocketXRay") private var xRay = false
    @AppStorage("pocketShowPath") private var showPath = false

    private var layout: FretboardLayout { store.layout }

    var body: some View {
        VStack(spacing: 0) {
            HStack(alignment: .top, spacing: 10) {
                PocketSetupPanel().frame(width: 340)
                PocketViewer(block: pocketStore.block, neck: showNeck ? neckStore.mesh : nil, board: showNeck ? store.mesh : nil,
                             neckOffset: NeckPocketToolpath.neckZOffset(board: layout, neck: project.neck, project.pocket),
                             path: showPath ? pocketStore.job?.toolpath : nil, xRay: xRay,
                             length: NeckPocketToolpath.length(board: layout, neck: project.neck, project.pocket, body: project.body.shape),
                             depth: NeckPocketToolpath.depth(board: layout, neck: project.neck, project.pocket),
                             version: pocketStore.version &* 31 &+ neckStore.version &* 7 &+ store.meshVersion &* 3
                                &+ ((showNeck ? 1 : 0) + (showPath ? 2 : 0) + (xRay ? 4 : 0)) &* 1_000_003,
                             preset: preset, presetToken: presetToken)
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                    .padding(1)
                    .gmCard()
                    .overlay(alignment: .topTrailing) {
                        if neckStore.building && showNeck {
                            Text("BUILDING NECK…").font(Theme.caption(10)).tracking(1).foregroundStyle(Theme.amber).padding(10)
                        }
                    }
            }
            .padding(10)
            HStack(spacing: 14) {
                HStack(spacing: 4) {
                    ForEach(ViewPreset.allCases) { p in
                        LatchButton(title: p.title.uppercased(), on: p == preset) { preset = p; presetToken += 1 }.frame(width: 66)
                    }
                }
                LatchButton(title: "RE-CENTRE", on: false, tint: Theme.haze) { presetToken += 1 }.frame(width: 82)
                Rectangle().fill(Theme.gold.opacity(0.25)).frame(width: 1, height: 20)
                LatchButton(title: "NECK", on: showNeck, tint: Theme.haze) { showNeck.toggle() }.frame(width: 56)
                    .help("Show the neck and board sitting in the pocket")
                LatchButton(title: "X-RAY", on: xRay, tint: Theme.haze) { xRay.toggle() }.frame(width: 60)
                    .help("See through the body to the heel in the pocket")
                LatchButton(title: "PATH", on: showPath, tint: Theme.haze) { showPath.toggle() }.frame(width: 56)
                    .help("Show the cutter path")
                Spacer()
                if let tp = pocketStore.job?.toolpath {
                    LedReadout(text: GCodeWriter.formatTime(tp.totalTime), color: Theme.haze)
                }
                BigLampButton(title: "SEND", systemImage: "paperplane", tint: Theme.haze, enabled: pocketStore.job != nil) {
                    if let j = pocketStore.job { sendToGCodeController(name: "neck_pocket.nc", content: j.gcode) }
                }
                BigLampButton(title: "EXPORT POCKET G-CODE", systemImage: "square.and.arrow.up", enabled: pocketStore.job != nil) {
                    pocketStore.exportGCode()
                }
            }
            .padding(.horizontal, 14)
            .frame(height: 48)
            .background(Theme.obsidian.opacity(0.88))
            .overlay(alignment: .top) { Rectangle().fill(Theme.gold.opacity(0.4)).frame(height: 1) }
        }
        .onAppear { rebuild() }
        .onChange(of: project.neck) { _ in rebuild() }
        .onChange(of: project.pocket) { _ in rebuild() }
        .onChange(of: toolpathStore.settings) { _ in rebuild() }
        .onChange(of: store.meshVersion) { _ in rebuild() }
        .onChange(of: store.errors) { _ in rebuild() }
        .onChange(of: store.markers.strings) { _ in rebuild() }
        .onChange(of: project.body.shape) { _ in rebuild() }
    }

    private func rebuild() {
        neckStore.update(board: store.params, boardErrors: store.errors, neck: project.neck, strings: store.markers.strings,
                         body: project.body.shape)
        pocketStore.update(board: store.params, boardErrors: store.errors, neck: project.neck, pocket: project.pocket, cnc: toolpathStore.settings, body: project.body.shape)
    }
}

struct PocketStatus: View {
    @EnvironmentObject var pocketStore: PocketStore
    @EnvironmentObject var store: ModelStore
    @EnvironmentObject var project: ProjectController

    var body: some View {
        let ok = pocketStore.job != nil
        HStack(spacing: 10) {
            LedDot(on: true, color: ok ? (pocketStore.warnings.isEmpty ? Theme.ok : Theme.warn) : Theme.danger)
            Text(ok ? (pocketStore.warnings.isEmpty ? "POCKET READY" : "POCKET · SEE NOTES") : "CHECK POCKET")
                .font(Theme.caption(10.5)).tracking(1)
                .foregroundStyle(ok ? Theme.text.opacity(0.85) : Theme.danger)
            if ok {
                LedReadout(text: String(format: "%.2f mm DEEP", NeckPocketToolpath.depth(board: store.layout, neck: project.neck, project.pocket)),
                           color: Theme.haze)
            }
        }
    }
}

// MARK: - Settings

struct PocketSetupPanel: View {
    @EnvironmentObject var store: ModelStore
    @EnvironmentObject var project: ProjectController
    @EnvironmentObject var toolpathStore: ToolpathStore
    @EnvironmentObject var pocketStore: PocketStore

    private var L: FretboardLayout { store.layout }
    private var s: NeckPocketSettings { project.pocket }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                Text("A separate job on the body. Zero on the body surface, on the centre line, at the heel end of the fretboard (ignoring the spoke-wheel cutout). +X runs toward the neck.")
                    .font(.system(size: 10)).foregroundStyle(Theme.dim).fixedSize(horizontal: false, vertical: true)

                SectionLabel("Pocket")
                NumberField(title: "Board top above body", value: $project.pocket.boardAbove)
                NumberField(title: "Pocket depth",
                            value: Binding(get: { NeckPocketToolpath.depth(board: L, neck: project.neck, s) },
                                           set: { project.pocket.depth = $0; project.pocket.manualDepth = true }))
                autoNote(manual: s.manualDepth,
                         auto: String(format: "Automatic: %.2f mm, so the board's top (at its thickest, the centre line at the heel) is %.1f mm above the body. Heel with board: %.1f mm.",
                                      NeckPocketToolpath.autoDepth(board: L, neck: project.neck, s), s.boardAbove,
                                      NeckPocketToolpath.heelHeight(board: L, neck: project.neck)),
                         manualText: String(format: "Set by hand: the board's top is %.2f mm above the body. Automatic would be %.2f mm.",
                                            NeckPocketToolpath.heelHeight(board: L, neck: project.neck) - s.depth,
                                            NeckPocketToolpath.autoDepth(board: L, neck: project.neck, s))) {
                    project.pocket.manualDepth = false
                }
                NumberField(title: "Length (X0 to body edge)",
                            value: Binding(get: { NeckPocketToolpath.length(board: L, neck: project.neck, s, body: project.body.shape) },
                                           set: { project.pocket.length = $0; project.pocket.manualLength = true }))
                autoNote(manual: s.manualLength,
                         auto: NeckPocketToolpath.bodyEdge(board: L, neck: project.neck, s, body: project.body.shape) != nil
                            ? String(format: "Automatic: %.1f mm, the body's edge across the pocket (the furthest point, from the Body Designer). The heel stays full depth %.1f mm past it.",
                                     NeckPocketToolpath.length(board: L, neck: project.neck, s, body: project.body.shape), project.neck.heelBodyClearance)
                            : String(format: "Automatic: %.1f mm, the flat of the heel (to halfway between the %@ and %@ frets), where it starts to curve up.",
                                      NeckModel.heelFlatEnd(board: L, neck: project.neck),
                                      ordinal(project.neck.bodyJoinFret - 1), ordinal(project.neck.bodyJoinFret)),
                         manualText: String(format: "Set by hand. The heel is flat for %.1f mm.", NeckModel.heelFlatEnd(board: L, neck: project.neck))) {
                    project.pocket.manualLength = false
                }
                NumberField(title: "Fit tolerance (± per side)", value: $project.pocket.fit)
                Text(fitNote).font(.system(size: 10)).foregroundStyle(Theme.dim).fixedSize(horizontal: false, vertical: true)
                NumberField(title: "Run past the body edge", value: $project.pocket.runout)
                NumberField(title: "Body thickness (block)", value: $project.pocket.blockThickness)

                SectionLabel("Cutter").padding(.top, 4)
                NumberField(title: "Bit diameter", value: $project.pocket.bitDiameter)
                NumberField(title: "Bit cutting length", value: $project.pocket.fluteLength)
                LampStepper(title: "Bit flutes", value: $project.pocket.flutes, range: 1...6)
                NumberField(title: "Depth per pass", value: $project.pocket.depthPerPass)
                NumberField(title: "Stepover", value: Binding(get: { s.stepover * 100 }, set: { project.pocket.stepover = $0 / 100 }), unit: "%")
                NumberField(title: "Ramp angle", value: $project.pocket.rampAngle, unit: "°")
                LampCheck(text: "Spring pass", on: $project.pocket.springPass,
                          detail: "A last wall pass at full depth with nothing left to cut. Takes out the bit's deflection: a slightly looser fit.")
                NumberField(title: "Rough feed", value: $project.pocket.feed, unit: "mm/min")
                NumberField(title: "Finish wall feed", value: $project.pocket.finishFeed, unit: "mm/min")
                NumberField(title: "Plunge", value: $project.pocket.plungeFeed, unit: "mm/min")
                NumberField(title: "Spindle (0 = as board)", value: Binding(get: { Double(s.spindleRPM) }, set: { project.pocket.spindleRPM = max(0, Int($0)) }),
                            unit: "rpm")
                LatchButton(title: "CALCULATE POCKET FEEDS", on: false, height: 24) { project.pocket.calculateFeeds(toolpathStore.settings) }
                FeedAdvice(check: s.check(toolpathStore.settings))
                Text("Roughing: zigzag along the pocket at each depth, ramped in from the open end, then round the walls. Finishing: the walls level by level, climb milling (clockwise), each pass starting past the body edge.")
                    .font(.system(size: 10)).foregroundStyle(Theme.dim).fixedSize(horizontal: false, vertical: true)

                notes(pocketStore.errors, color: Theme.danger)
                notes(pocketStore.warnings, color: Theme.warn)
            }
            .padding(14)
        }
        .gmCard()
    }

    private var fitNote: String {
        let f = s.fit
        let what = abs(f) < 0.0005 ? "0: the walls are cut exactly on the neck's outline, the calculated perfect fit."
            : String(format: "%@%.3f mm: the pocket is %.3f mm %@ than the neck each side (%.3f mm across).",
                     f > 0 ? "+" : "−", abs(f), abs(f), f > 0 ? "larger" : "smaller", 2 * abs(f))
        return what + String(format: " + makes it larger, − smaller: use it to calibrate for your machine and bit. Heel corners %.2f mm radius.",
                             L.cornerRadius + f)
    }

    @ViewBuilder private func autoNote(manual: Bool, auto: String, manualText: String, reset: @escaping () -> Void) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Text(manual ? manualText : auto)
                .font(.system(size: 10)).foregroundStyle(Theme.dim).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            if manual { LatchButton(title: "AUTO", on: false, height: 20, action: reset).frame(width: 54) }
        }
    }

    @ViewBuilder private func notes(_ items: [String], color: Color) -> some View {
        if !items.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                ForEach(items, id: \.self) { s in
                    HStack(alignment: .top, spacing: 6) {
                        LedDot(on: true, color: color, size: 6).padding(.top, 3)
                        Text(s).font(Theme.heading(10.5)).foregroundStyle(color)
                    }
                }
            }
            .padding(.top, 4)
        }
    }
}

// MARK: - Viewer

/// The block with its pocket, the neck and board sitting in it, and the cutter path, in the body's frame (Z0 = surface).
struct PocketViewer: NSViewRepresentable {
    let block: IndexedMesh?
    let neck: IndexedMesh?
    let board: IndexedMesh?
    let neckOffset: Double
    let path: Toolpath?
    let xRay: Bool
    let length: Double
    let depth: Double
    let version: Int
    let preset: ViewPreset
    let presetToken: Int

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
        cam.zNear = 1; cam.zFar = 10000; cam.fieldOfView = 35
        c.cameraNode.camera = cam
        scene.rootNode.addChildNode(c.cameraNode)
        view.pointOfView = c.cameraNode
        for (angles, intensity) in [(SCNVector3(-0.9, 0.5, 0), 1000.0), (SCNVector3(-0.4, -2.4, 0), 450), (SCNVector3(0.9, 0.3, 0), 300)] {
            let n = SCNNode(); n.light = SCNLight(); n.light!.type = .directional; n.light!.intensity = intensity
            n.eulerAngles = angles; scene.rootNode.addChildNode(n)
        }
        let amb = SCNNode(); amb.light = SCNLight(); amb.light!.type = .ambient; amb.light!.intensity = 300
        scene.rootNode.addChildNode(amb)
        c.view = view
        view.onResize = { [weak c] in c?.frame(preset: c?.lastPreset ?? .iso) }
        return view
    }

    func updateNSView(_ view: SCNView, context: Context) {
        let c = context.coordinator
        c.length = length; c.depth = depth
        if c.builtVersion != version {
            c.builtVersion = version
            c.blockNode.geometry = block.map { Self.flatGeometry($0, color: NSColor(calibratedRed: 0.62, green: 0.50, blue: 0.36, alpha: 1)) }
            c.blockNode.opacity = xRay ? 0.3 : 1
            c.blockNode.renderingOrder = xRay ? 10 : 0
            c.neckNode.geometry = neck.map { NeckViewer.Coordinator.geometry($0, color: NSColor(calibratedRed: 0.86, green: 0.71, blue: 0.48, alpha: 1)) }
            c.boardNode.geometry = board.map { NeckViewer.Coordinator.geometry($0, color: NSColor(calibratedRed: 0.30, green: 0.17, blue: 0.10, alpha: 1)) }
            c.neckNode.position = SCNVector3(0, 0, neckOffset)
            c.boardNode.position = SCNVector3(0, 0, neckOffset)
            c.pathNode.childNodes.forEach { $0.removeFromParentNode() }
            if let tp = path {
                var cuts: [(SIMD3<Double>, SIMD3<Double>)] = [], fins: [(SIMD3<Double>, SIMD3<Double>)] = [], rapids: [(SIMD3<Double>, SIMD3<Double>)] = []
                var p = tp.start
                for m in tp.moves {
                    if m.kind == .rapid { rapids.append((p, m.to)) } else if m.op == .pocketFinish { fins.append((p, m.to)) } else { cuts.append((p, m.to)) }
                    p = m.to
                }
                c.pathNode.addChildNode(ModelViewer.Coordinator.lines(cuts, color: opColor(.pocketClear)))
                c.pathNode.addChildNode(ModelViewer.Coordinator.lines(fins, color: opColor(.pocketFinish)))
                c.pathNode.addChildNode(ModelViewer.Coordinator.lines(rapids, color: NSColor(calibratedRed: 0.8, green: 0.3, blue: 0.3, alpha: 0.6)))
            }
            if !c.framed, block != nil { c.framed = true; c.frame(preset: preset) }
        }
        if c.lastPresetToken != presetToken {
            c.lastPresetToken = presetToken
            c.lastPreset = preset
            c.frame(preset: preset)
        }
    }

    /// Flat shading: the block is all flat faces.
    static func flatGeometry(_ mesh: IndexedMesh, color: NSColor) -> SCNGeometry {
        var pos: [SCNVector3] = [], nor: [SCNVector3] = []
        for i in 0..<mesh.triangleCount {
            let t = mesh.triangle(i), n = t.normal
            for v in [t.a, t.b, t.c] { pos.append(SCNVector3(v.x, v.y, v.z)); nor.append(SCNVector3(n.x, n.y, n.z)) }
        }
        let idx = (0..<Int32(pos.count)).map { $0 }
        let g = SCNGeometry(sources: [SCNGeometrySource(vertices: pos), SCNGeometrySource(normals: nor)],
                            elements: [SCNGeometryElement(indices: idx, primitiveType: .triangles)])
        let m = SCNMaterial()
        m.diffuse.contents = color
        m.specular.contents = NSColor(white: 0.15, alpha: 1)
        m.lightingModel = .blinn
        m.isDoubleSided = true
        g.materials = [m]
        return g
    }

    @MainActor
    final class Coordinator: NSObject {
        let modelNode = SCNNode(), blockNode = SCNNode(), neckNode = SCNNode(), boardNode = SCNNode(), pathNode = SCNNode()
        let cameraNode = SCNNode()
        weak var view: ZoomSCNView?
        var builtVersion = -1, lastPresetToken = 0, framed = false
        var lastPreset: ViewPreset = .iso
        var length = 90.0, depth = 23.0

        override init() {
            super.init()
            for n in [blockNode, neckNode, boardNode, pathNode] { modelNode.addChildNode(n) }
            modelNode.addChildNode(Self.originAxes(length: 18))
        }

        /// The toolpath's work zero (body surface, centre line, heel end of the board): X red, Y green, Z blue,
        /// drawn over the model so it shows through the block.
        static func originAxes(length L: CGFloat) -> SCNNode {
            let root = SCNNode()
            root.name = "origin"
            func material(_ c: NSColor) -> SCNMaterial {
                let m = SCNMaterial()
                m.diffuse.contents = c; m.emission.contents = c.withAlphaComponent(0.6)
                m.lightingModel = .constant
                m.readsFromDepthBuffer = false; m.writesToDepthBuffer = false
                return m
            }
            let axes: [(String, NSColor, SCNVector3, SCNVector3)] = [
                ("X", NSColor(srgbRed: 0.95, green: 0.30, blue: 0.28, alpha: 1), SCNVector3(1, 0, 0), SCNVector3(0, 0, -CGFloat.pi / 2)),
                ("Y", NSColor(srgbRed: 0.40, green: 0.85, blue: 0.40, alpha: 1), SCNVector3(0, 1, 0), SCNVector3(0, 0, 0)),
                ("Z", NSColor(srgbRed: 0.35, green: 0.60, blue: 1.00, alpha: 1), SCNVector3(0, 0, 1), SCNVector3(CGFloat.pi / 2, 0, 0)),
            ]
            let head: CGFloat = 4
            for (name, color, d, euler) in axes {
                let mat = material(color)
                let shaft = SCNCylinder(radius: 0.55, height: L - head); shaft.materials = [mat]
                let sn = SCNNode(geometry: shaft)
                sn.position = SCNVector3(d.x * (L - head) / 2, d.y * (L - head) / 2, d.z * (L - head) / 2)
                sn.eulerAngles = euler
                let cone = SCNCone(topRadius: 0, bottomRadius: 1.5, height: head); cone.materials = [mat]
                let cn = SCNNode(geometry: cone)
                cn.position = SCNVector3(d.x * (L - head / 2), d.y * (L - head / 2), d.z * (L - head / 2))
                cn.eulerAngles = euler
                let text = SCNText(string: name, extrusionDepth: 0); text.font = NSFont.systemFont(ofSize: 5, weight: .bold)
                text.flatness = 0.1; text.materials = [mat]
                let tn = SCNNode(geometry: text)
                let (lo, hi) = text.boundingBox
                tn.pivot = SCNMatrix4MakeTranslation((lo.x + hi.x) / 2, (lo.y + hi.y) / 2, 0)
                tn.position = SCNVector3(d.x * (L + 4), d.y * (L + 4), d.z * (L + 4))
                tn.constraints = [SCNBillboardConstraint()]
                for n in [sn, cn, tn] { n.renderingOrder = 100; root.addChildNode(n) }
            }
            let ball = SCNSphere(radius: 1.4); ball.materials = [material(NSColor(white: 0.95, alpha: 1))]
            let bn = SCNNode(geometry: ball); bn.renderingOrder = 100
            root.addChildNode(bn)
            return root
        }

        func frame(preset: ViewPreset) {
            let size = length + 120
            let center = SIMD3<Double>(length / 2 + 20, 0, -depth / 2)
            let dir: SIMD3<Double>, up: SIMD3<Double>
            var dist = size * 1.8
            switch preset {
            case .iso: dir = simd_normalize(SIMD3(0.55, -0.75, 0.6)); up = SIMD3(0, 0, 1)
            case .top: dir = SIMD3(0, 0, 1); up = SIMD3(0, 1, 0)
            case .side: dir = SIMD3(0, -1, 0); up = SIMD3(0, 0, 1)
            case .heelEnd: dir = SIMD3(-1, 0, 0); up = SIMD3(0, 0, 1); dist = 330
            case .nutEnd: dir = SIMD3(1, 0, 0); up = SIMD3(0, 0, 1); dist = 330
            }
            func world(_ p: SIMD3<Double>) -> SCNVector3 { SCNVector3(p.x, p.z, -p.y) }
            let target = preset == .heelEnd || preset == .nutEnd ? SIMD3(length / 2, 0, -depth / 2) : center
            cameraNode.position = world(target + dir * dist)
            cameraNode.look(at: world(target), up: world(up), localFront: SCNVector3(0, 0, -1))
            view?.useCamera(cameraNode, target: world(target))
        }
    }
}
