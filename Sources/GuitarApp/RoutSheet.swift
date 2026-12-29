import SwiftUI
import UniformTypeIdentifiers
import simd
import GuitarKit

/// One pickup rout on its own, drawn large with its dimensions, to check and edit against the pickup to be fitted.
struct RoutSheet: View {
    @EnvironmentObject var project: ProjectController
    @Environment(\.dismiss) private var dismiss
    @State var slot: Pickup.Slot

    private var pickup: Pickup? { project.body.shape?[slot] }
    private func name(_ p: Pickup) -> String { p.kind == .p90 ? "P90" : p.kind.title.lowercased() }
    private var fitted: [Pickup] { project.body.shape?.pickups ?? [] }

    var body: some View {
        HStack(alignment: .top, spacing: 16) {
            VStack(alignment: .leading, spacing: 9) {
                Text("PICKUP ROUT").font(Theme.caption(13)).tracking(1.4).foregroundStyle(Theme.gold)
                if fitted.count > 1 {
                    HStack(spacing: 4) {
                        ForEach(fitted) { p in
                            LatchButton(title: p.slot.rawValue.uppercased(), on: slot == p.slot, tint: Theme.gold, height: 22) { slot = p.slot }
                        }
                    }
                }
                if let p = pickup {
                    fields(p).id(slot)   // fresh text boxes for each rout
                    clearance(p)
                    Text("The dashed line is a typical \(name(p)), centred in the rout. Pickups vary, so measure yours. Cut the inside corners with a bit no wider than twice the corner radius.")
                        .font(.system(size: 10.5)).foregroundStyle(Theme.dim).fixedSize(horizontal: false, vertical: true)
                    let alike = fitted.filter { $0.kind == p.kind && $0.slot != slot }
                    if !alike.isEmpty {
                        LatchButton(title: "USE FOR EVERY \(p.kind.title.uppercased())", on: false, height: 22) {
                            for other in alike { project.body.shape?[other.slot]?.copyShape(of: p) }
                        }
                        .help("Gives the other \(name(p)) routs on this body the same size and shape.")
                    }
                    LatchButton(title: "TYPICAL SIZE", on: false, height: 22) { project.body.shape?[slot]?.resetShape() }
                        .help("Back to the typical size and shape for a \(name(p)).")
                    LatchButton(title: "EXPORT THIS ROUT AS DXF…", on: false, height: 22) { export(p) }
                        .help("The rout's outline on its own, 1:1 in mm about its middle: to print or cut a test template.")
                }
                Spacer(minLength: 0)
                HStack {
                    Spacer()
                    Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
                }
            }
            .frame(width: 270)
            RoutDrawing(pickup: pickup).frame(width: 620, height: 560).gmWell()
        }
        .padding(16)
        .background(Theme.obsidian)
    }

    @ViewBuilder private func fields(_ p: Pickup) -> some View {
        NumberField(title: "Width (along strings)", value: value(\.width, 5...80))
        NumberField(title: p.kind == .humbucker ? "Length (without tabs)" : "Length (across)", value: value(\.length, 10...140))
        NumberField(title: "Depth", value: value(\.depth, 1...(max(2, (project.body.shape?.thickness ?? 45) - 2))))
        NumberField(title: "Corner radius", value: value(\.cornerRadius, 0...40))
        if p.kind == .humbucker {
            NumberField(title: "Tab width", value: tab(\.tabWidth, p.tabs.width, 2...60))
            NumberField(title: "Tab length (each end)", value: tab(\.tabLength, p.tabs.length, 0...25))
                .help("How far each tab sticks out past the rout, for the pickup's legs and height screws. 0 leaves the tabs off.")
        }
    }

    private func clearance(_ p: Pickup) -> some View {
        let body = RoutDrawing.typical(p.kind)
        let gap = (w: (p.width - body.w) / 2, l: (p.length - body.l) / 2)
        return HStack {
            FieldCaption("Gap round a typical one")
            Spacer()
            LedReadout(text: String(format: "%.1f / %.1f mm", gap.w, gap.l), color: min(gap.w, gap.l) < 0 ? Theme.danger : Theme.haze, size: 10.5)
        }
        .help("The gap on each side: along the strings / across them. Below zero, it doesn't fit.")
    }

    private func value(_ key: WritableKeyPath<Pickup, Double>, _ range: ClosedRange<Double>) -> Binding<Double> {
        Binding(get: { pickup.map { ($0[keyPath: key] * 100).rounded() / 100 } ?? 0 },
                set: { project.body.shape?[slot]?[keyPath: key] = min(range.upperBound, max(range.lowerBound, $0)) })
    }
    private func tab(_ key: WritableKeyPath<Pickup, Double?>, _ now: Double, _ range: ClosedRange<Double>) -> Binding<Double> {
        Binding(get: { now }, set: { project.body.shape?[slot]?[keyPath: key] = min(range.upperBound, max(range.lowerBound, $0)) })
    }

    private func export(_ p: Pickup) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [UTType(filenameExtension: "dxf") ?? .data]
        panel.nameFieldStringValue = "\(p.kind.title) rout.dxf"
        panel.message = "The rout's outline, 1:1 in mm, about its middle. X runs along the strings."
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do { try BodyGeometry.dxf(p.shapeRing, layer: "PICKUP_ROUT").write(to: url, atomically: true, encoding: .utf8) }
        catch { NSAlert(error: error).runModal() }
    }
}

/// The rout in plan with its dimensions, and its depth in section underneath.
struct RoutDrawing: View {
    @EnvironmentObject var project: ProjectController
    let pickup: Pickup?

    /// A typical pickup's own size: along the strings, across them, and its corner radius.
    static func typical(_ kind: Pickup.Kind) -> (w: Double, l: Double, r: Double) {
        switch kind {
        case .humbucker: (38, 69, 4)
        case .p90: (33.5, 85, 8)
        case .single: (17.5, 74, 8.7)
        }
    }

    var body: some View {
        let thickness = project.body.shape?.thickness ?? 45
        Canvas { ctx, sz in
            guard let p = pickup else { return }
            // Drawn with the strings running up the page, so the long way is across it.
            let section = 0.62, gap = 70.0
            let k = min((sz.width - 150) / p.overall, (sz.height - gap - 120) / (p.width + thickness * section))
            let mid = CGPoint(x: sz.width / 2 - 20, y: 58 + p.width / 2 * k)
            func v(_ q: SIMD2<Double>) -> CGPoint { CGPoint(x: mid.x + q.y * k, y: mid.y - q.x * k) }
            func path(_ r: [SIMD2<Double>]) -> Path { var t = Path(); t.addLines(r.map(v)); t.closeSubpath(); return t }

            let rout = path(p.shapeRing)
            ctx.fill(rout, with: .color(Theme.offwhite.opacity(0.10)))
            ctx.stroke(rout, with: .color(Theme.offwhite), lineWidth: 1.8)
            let t = Self.typical(p.kind)
            let body = Path(roundedRect: CGRect(x: mid.x - t.l / 2 * k, y: mid.y - t.w / 2 * k, width: t.l * k, height: t.w * k), cornerRadius: t.r * k)
            let fits = p.width >= t.w && p.length >= t.l
            ctx.stroke(body, with: .color(fits ? Theme.haze : Theme.danger), style: StrokeStyle(lineWidth: 1.2, dash: [5, 4]))
            var cross = Path()
            cross.move(to: CGPoint(x: mid.x - 7, y: mid.y)); cross.addLine(to: CGPoint(x: mid.x + 7, y: mid.y))
            cross.move(to: CGPoint(x: mid.x, y: mid.y - 7)); cross.addLine(to: CGPoint(x: mid.x, y: mid.y + 7))
            ctx.stroke(cross, with: .color(Theme.dim), lineWidth: 1)

            let u = p.width / 2, l = p.length / 2, o = p.overall / 2
            let top = mid.y - u * k, low = mid.y + u * k
            across(ctx, mid.x - l * k, mid.x + l * k, y: top - 18, from: top, p.length)
            upright(ctx, mid.y - u * k, mid.y + u * k, x: mid.x + o * k + 30, from: mid.x + l * k, p.width)
            if p.kind == .humbucker, p.tabs.length > 0.1 {
                across(ctx, mid.x - o * k, mid.x + o * k, y: low + 22, from: mid.y, p.overall)
                let e = min(p.tabs.width / 2, u - 2)
                upright(ctx, mid.y - e * k, mid.y + e * k, x: mid.x - o * k - 18, from: mid.x - o * k, 2 * e, left: true)
                across(ctx, mid.x - o * k, mid.x - l * k, y: top - 18, from: mid.y - e * k, p.tabs.length)
            }
            label(ctx, String(format: "R %.1f", min(p.cornerRadius, min(u, l))), CGPoint(x: mid.x + (l - 1) * k - 12, y: top + 14), .trailing)
            label(ctx, "ALONG THE STRINGS ↕", CGPoint(x: mid.x, y: mid.y + 20), .center, Theme.dim)

            // The section across the strings, through the middle.
            let y0 = low + gap, deep = min(p.depth, thickness) * k * section, full = thickness * k * section
            let x0 = max(12, mid.x - o * k - 40), x1 = min(sz.width - 70, mid.x + o * k + 40)
            var wood = Path()
            wood.addLines([CGPoint(x: x0, y: y0), CGPoint(x: mid.x - o * k, y: y0), CGPoint(x: mid.x - o * k, y: y0 + deep),
                           CGPoint(x: mid.x + o * k, y: y0 + deep), CGPoint(x: mid.x + o * k, y: y0), CGPoint(x: x1, y: y0),
                           CGPoint(x: x1, y: y0 + full), CGPoint(x: x0, y: y0 + full)])
            wood.closeSubpath()
            ctx.fill(wood, with: .color(Theme.gold.opacity(0.18)))
            ctx.stroke(wood, with: .color(Theme.gold), lineWidth: 1.4)
            upright(ctx, y0, y0 + deep, x: mid.x, from: mid.x, p.depth)
            upright(ctx, y0 + deep, y0 + full, x: mid.x, from: mid.x, max(0, thickness - p.depth), suffix: " left")
            label(ctx, "SECTION (depth not to the same scale)", CGPoint(x: x0, y: y0 + full + 12), .leading, Theme.dim)
        }
    }

    private func label(_ ctx: GraphicsContext, _ s: String, _ at: CGPoint, _ anchor: UnitPoint, _ color: Color = Theme.amber) {
        ctx.draw(Text(s).font(.system(size: 11, weight: .semibold, design: .monospaced)).foregroundColor(color), at: at, anchor: anchor)
    }

    private func arrows(_ ctx: GraphicsContext, _ a: CGPoint, _ b: CGPoint) {
        var p = Path()
        p.move(to: a); p.addLine(to: b)
        let len = hypot(b.x - a.x, b.y - a.y)
        guard len > 1 else { return }
        let d = CGPoint(x: (b.x - a.x) / len, y: (b.y - a.y) / len), s = min(5, len / 3)
        for (q, w) in [(a, s), (b, -s)] {
            for side in [0.5, -0.5] {
                p.move(to: q); p.addLine(to: CGPoint(x: q.x + d.x * w - d.y * w * side, y: q.y + d.y * w + d.x * w * side))
            }
        }
        ctx.stroke(p, with: .color(Theme.amber), lineWidth: 1)
    }

    /// A dimension across the page at `y`, with lines out to it from `from`.
    private func across(_ ctx: GraphicsContext, _ a: CGFloat, _ b: CGFloat, y: CGFloat, from: CGFloat, _ mm: Double) {
        var ext = Path()
        for x in [a, b] { ext.move(to: CGPoint(x: x, y: from)); ext.addLine(to: CGPoint(x: x, y: y + (y < from ? -4 : 4))) }
        ctx.stroke(ext, with: .color(Theme.amber.opacity(0.35)), lineWidth: 0.8)
        arrows(ctx, CGPoint(x: a, y: y), CGPoint(x: b, y: y))
        label(ctx, String(format: "%.1f", mm), CGPoint(x: (a + b) / 2, y: y + (y < from ? -5 : 5)), y < from ? .bottom : .top)
    }

    private func upright(_ ctx: GraphicsContext, _ a: CGFloat, _ b: CGFloat, x: CGFloat, from: CGFloat, _ mm: Double, left: Bool = false, suffix: String = "") {
        if x != from {
            var ext = Path()
            for y in [a, b] { ext.move(to: CGPoint(x: from, y: y)); ext.addLine(to: CGPoint(x: x + (left ? -4 : 4), y: y)) }
            ctx.stroke(ext, with: .color(Theme.amber.opacity(0.35)), lineWidth: 0.8)
        }
        arrows(ctx, CGPoint(x: x, y: a), CGPoint(x: x, y: b))
        label(ctx, String(format: "%.1f", mm) + suffix, CGPoint(x: x + (left ? -6 : 6), y: (a + b) / 2), left ? .trailing : .leading)
    }
}
