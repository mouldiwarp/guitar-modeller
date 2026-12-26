import SwiftUI
import SceneKit
import PDFKit
import UniformTypeIdentifiers
import FretboardKit

private func color(_ c: RGB) -> Color { Color(.sRGB, red: c.x, green: c.y, blue: c.z) }

/// Holds on to the Guitar view so its picture can be taken.
final class SnapshotBox {
    weak var view: SCNView?

    /// The guitar as it is on screen, on white for printing.
    @MainActor
    func picture() -> NSImage? {
        guard let view, let scene = view.scene else { return nil }
        let was = scene.background.contents
        scene.background.contents = NSColor.white
        defer { scene.background.contents = was }
        return Self.trimmed(view.snapshot())
    }

    /// The image cut down to what isn't white, with a little margin, so the guitar fills the space on the page.
    private static func trimmed(_ image: NSImage) -> NSImage {
        guard let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil),
              let ctx = CGContext(data: nil, width: cg.width, height: cg.height, bitsPerComponent: 8, bytesPerRow: cg.width,
                                  space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)
        else { return image }
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: cg.width, height: cg.height))
        guard let data = ctx.data?.assumingMemoryBound(to: UInt8.self) else { return image }
        var (x0, y0, x1, y1) = (cg.width, cg.height, 0, 0)
        for y in 0..<cg.height {
            for x in 0..<cg.width where data[y * cg.width + x] < 244 {
                x0 = min(x0, x); x1 = max(x1, x); y0 = min(y0, y); y1 = max(y1, y)
            }
        }
        guard x1 > x0, y1 > y0 else { return image }
        let margin = cg.width / 60
        let box = CGRect(x: x0 - margin, y: y0 - margin, width: x1 - x0 + 2 * margin, height: y1 - y0 + 2 * margin)
            .intersection(CGRect(x: 0, y: 0, width: cg.width, height: cg.height))
        guard let cut = cg.cropping(to: box) else { return image }
        return NSImage(cgImage: cut, size: NSSize(width: cut.width, height: cut.height))
    }
}

/// A RAL number typed by hand. Only numbers on the chart are taken; an empty field clears it.
struct RALField: View {
    let number: Int?
    let set: (Int?) -> Void
    @State private var text = ""
    @FocusState private var focused: Bool

    private var wrong: Bool { !text.isEmpty && RALColour.find(Int(text)) == nil }

    var body: some View {
        TextField("blank", text: $text)
            .textFieldStyle(.plain)
            .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
            .foregroundStyle(wrong && !focused ? Color.red : Theme.amber)
            .padding(.horizontal, 6).padding(.vertical, 3)
            .gmWell()
            .focused($focused)
            .help(RALColour.find(Int(text))?.title ?? (wrong ? "Not a RAL Classic number" : "RAL Classic number"))
            .onAppear { text = number.map(String.init) ?? "" }
            .onChange(of: number) { text = $0.map(String.init) ?? "" }
            .onChange(of: text) { t in
                // Taken as soon as it is a whole number on the chart, so nothing is lost by leaving the field.
                if t.isEmpty { if number != nil { set(nil) } }
                else if let n = Int(t), RALColour.find(n) != nil, n != number { set(n) }
            }
    }
}

/// The whole RAL Classic chart, by family, in place of the finish panel so the guitar stays in view.
struct RALChart: View {
    @EnvironmentObject var project: ProjectController
    @Binding var part: FinishPart
    let close: () -> Void
    @State private var search = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 4) {
                LatchButton(title: "‹ BACK", on: false, tint: Theme.haze, height: 22, action: close).frame(width: 66)
                ForEach(FinishPart.allCases, id: \.self) { p in
                    LatchButton(title: p.title.uppercased(), on: p == part, tint: Theme.gold, height: 22) { part = p }
                }
            }
            TextField("Search by number or name", text: $search)
                .textFieldStyle(.plain).font(.system(size: 12)).foregroundStyle(Theme.amber)
                .padding(.horizontal, 8).padding(.vertical, 5).gmWell()
            Text(RALColour.find(project.appearance.ral(part))?.title ?? "No RAL colour on the \(part.rawValue) yet")
                .font(.system(size: 11.5, weight: .semibold)).foregroundStyle(Theme.amber)
            ScrollView {
                let found = RALColour.search(search)
                LazyVStack(alignment: .leading, spacing: 6) {
                    ForEach(1...9, id: \.self) { family in
                        let list = found.filter { $0.family == family }
                        if !list.isEmpty {
                            SectionLabel(RALColour.familyNames[family] ?? "").padding(.top, 4)
                            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: 3), spacing: 6) {
                                ForEach(list) { swatch($0) }
                            }
                        }
                    }
                    if found.isEmpty { Text("Nothing matches.").font(.system(size: 11)).foregroundStyle(Theme.dim) }
                }
                .padding(.trailing, 4)
            }
            Text("Screen colours are approximate. \(PaintOrderText.matchByNumber). Data: Wikipedia, CC BY-SA 4.0.")
                .font(.system(size: 9.5)).foregroundStyle(Theme.dim).fixedSize(horizontal: false, vertical: true)
        }
        .padding(10)
    }

    private func swatch(_ c: RALColour) -> some View {
        let on = project.appearance.ral(part) == c.number
        return Button {
            if part == .body { project.appearance.bodyRAL = c.number } else { project.appearance.neckRAL = c.number }
        } label: {
            VStack(spacing: 2) {
                RoundedRectangle(cornerRadius: 4).fill(color(c.colour)).frame(height: 30)
                    .overlay(RoundedRectangle(cornerRadius: 4).stroke(on ? Theme.amber : Theme.offwhite.opacity(0.25), lineWidth: on ? 2.5 : 0.5))
                Text(String(c.number)).font(.system(size: 10.5, weight: .bold, design: .monospaced)).foregroundStyle(Theme.offwhite)
                Text(c.name).font(.system(size: 9)).foregroundStyle(Theme.dim).lineLimit(2, reservesSpace: true)
                    .multilineTextAlignment(.center)
            }
        }
        .buttonStyle(.plain)
        .help(c.title)
    }
}

struct OrderPicture: Identifiable {
    let id = UUID()
    let image: NSImage?
}

/// The order's details, a preview of the page, and saving or printing it.
struct PaintOrderSheet: View {
    @EnvironmentObject var project: ProjectController
    @Environment(\.dismiss) private var dismiss
    let picture: NSImage?

    private var page: PaintOrderPage {
        let job = project.effectivePaint
        return PaintOrderPage(lines: FinishPart.allCases.map { project.appearance.finishLine($0, job) }, order: job.order,
                              matte: project.appearance.hasMatte, picture: picture, date: Date())
    }

    var body: some View {
        HStack(alignment: .top, spacing: 16) {
            VStack(alignment: .leading, spacing: 10) {
                Text("Paint order").font(.title2.bold())
                field("Customer", \.customer)
                field("Supplier", \.supplier)
                field("Body gloss level", \.bodyGloss, prompt: "optional, e.g. 10% gloss")
                field("Neck gloss level", \.neckGloss, prompt: "optional")
                Text("Notes").font(.caption).foregroundStyle(.secondary)
                TextEditor(text: $project.paint.order.notes).font(.system(size: 12)).frame(height: 110)
                    .border(Color.secondary.opacity(0.4))
                Text("Saved with the project.").font(.caption).foregroundStyle(.secondary)
                Spacer()
                HStack {
                    Button("Save PDF…") { save() }
                    Button("Print…") { printPage() }
                    Spacer()
                    Button("Close") { dismiss() }.keyboardShortcut(.cancelAction)
                }
            }
            .frame(width: 270)
            VStack(spacing: 4) {
                page.scaleEffect(0.72, anchor: .topLeading)
                    .frame(width: PaintOrderPage.size.width * 0.72, height: PaintOrderPage.size.height * 0.72, alignment: .topLeading)
                    .border(Color.secondary.opacity(0.4))
                if !page.morePages.isEmpty {
                    Text("Long notes continue on \(page.morePages.count) more page\(page.morePages.count == 1 ? "" : "s").")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
        }
        .padding(16)
    }

    private func field(_ name: String, _ key: WritableKeyPath<PaintOrder, String>, prompt: String = "") -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(name).font(.caption).foregroundStyle(.secondary)
            TextField(prompt, text: Binding(get: { project.paint.order[keyPath: key] }, set: { project.paint.order[keyPath: key] = $0 }))
                .textFieldStyle(.roundedBorder)
        }
    }

    private func save() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.pdf]
        let customer = project.paint.order.customer.replacingOccurrences(of: "/", with: "-")
        panel.nameFieldStringValue = customer.isEmpty ? "Paint order.pdf" : "Paint order - \(customer).pdf"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do { try page.pdf().write(to: url) } catch { NSAlert(error: error).runModal() }
    }

    private func printPage() {
        let info = NSPrintInfo.shared.copy() as! NSPrintInfo
        info.paperSize = PaintOrderPage.size
        (info.topMargin, info.bottomMargin, info.leftMargin, info.rightMargin) = (0, 0, 0, 0)
        PDFDocument(data: page.pdf())?.printOperation(for: info, scalingMode: .pageScaleDownToFit, autoRotate: true)?.run()
    }
}

/// The printed page (A4, in points).
struct PaintOrderPage: View {
    static let size = CGSize(width: 595, height: 842)
    let lines: [FinishLine]
    let order: PaintOrder
    let matte: Bool
    let picture: NSImage?
    let date: Date

    /// Notes too long for the first page, a page's worth at a time; empty when they fit.
    var morePages: [String] {
        let lines = PaintOrderText.lines(order.notes, width: 88)
        guard lines.count > 6 else { return [] }
        return stride(from: 0, to: lines.count, by: 50).map { lines[$0..<min($0 + 50, lines.count)].joined(separator: "\n") }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(alignment: .firstTextBaseline) {
                Text("PAINT ORDER").font(.system(size: 22, weight: .heavy))
                Spacer()
                Text(date.formatted(date: .long, time: .omitted)).font(.system(size: 11))
            }
            Rectangle().frame(height: 1.5)
            HStack(alignment: .top, spacing: 12) {
                detail("Customer", order.customer)
                detail("Supplier", order.supplier)
            }
            if let picture {
                // The picture gives up room first when coat notes run long.
                Image(nsImage: picture).resizable().scaledToFit().frame(maxWidth: .infinity, minHeight: 60, maxHeight: 230)
                    .layoutPriority(-1)
            }
            HStack(alignment: .top, spacing: 10) {
                ForEach(lines, id: \.part.rawValue) { block($0) }
            }
            detail("Notes", morePages.isEmpty ? order.notes : "See the next page.")
            Spacer(minLength: 0)
            Text(PaintOrderText.matchByNumber)
                .font(.system(size: 14, weight: .heavy)).frame(maxWidth: .infinity).padding(8)
                .overlay(Rectangle().stroke(.black, lineWidth: 2))
            if matte {
                Text(PaintOrderText.matte).font(.system(size: 11.5, weight: .semibold))
                HStack(spacing: 20) {
                    Text("Customer signature: ______________________________")
                    Text("Date: ______________")
                }
                .font(.system(size: 11.5)).padding(.top, 14)
            }
        }
        .foregroundStyle(.black)
        .padding(36)
        .frame(width: Self.size.width, height: Self.size.height, alignment: .topLeading)
        .background(Color.white)
        .environment(\.colorScheme, .light)
    }

    private func detail(_ name: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(name.uppercased()).font(.system(size: 8.5, weight: .bold))
            Text(value.isEmpty ? " " : value).font(.system(size: 11.5))
            Rectangle().frame(height: 0.5).opacity(0.4)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func block(_ line: FinishLine) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(line.part.title.uppercased()).font(.system(size: 9, weight: .bold))
            if let ral = line.ral {
                HStack(spacing: 8) {
                    Rectangle().fill(color(ral.colour)).frame(width: 30, height: 30).overlay(Rectangle().stroke(.black, lineWidth: 0.5))
                    VStack(alignment: .leading) {
                        Text("RAL \(ral.number)").font(.system(size: 18, weight: .heavy))
                        Text(ral.name).font(.system(size: 11))
                    }
                }
            } else if line.needsNumber {
                Text("RAL number not set: confirm before mixing").font(.system(size: 11.5, weight: .bold))
            }
            Text(line.finish == "Natural" ? "Clear over the wood, no colour" : line.finish).font(.system(size: 11.5))
            ForEach(line.coats, id: \.name) { coat in
                HStack(alignment: .top, spacing: 4) {
                    Text(coat.name + ":").font(.system(size: 10.5, weight: .bold)).frame(width: 66, alignment: .leading)
                    Text(coat.entry).font(.system(size: 10.5))
                }
            }
            Text("Sheen: \(line.sheen.title)" + (line.glossLevel.isEmpty ? "" : ", \(line.glossLevel)"))
                .font(.system(size: 11.5, weight: .bold))
            Text("Wood: \(line.wood)").font(.system(size: 10))
        }
        .padding(8)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .overlay(Rectangle().stroke(.black.opacity(0.5), lineWidth: 0.75))
    }

    private func continuation(_ text: String) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("PAINT ORDER, NOTES" + (order.customer.isEmpty ? "" : ": \(order.customer)")).font(.system(size: 14, weight: .heavy))
            Rectangle().frame(height: 1)
            Text(text).font(.system(size: 11.5))
        }
        .foregroundStyle(.black)
        .padding(36)
        .frame(width: Self.size.width, height: Self.size.height, alignment: .topLeading)
        .background(Color.white)
        .environment(\.colorScheme, .light)
    }

    @MainActor
    func pdf() -> Data {
        let data = NSMutableData()
        var box = CGRect(origin: .zero, size: Self.size)
        guard let consumer = CGDataConsumer(data: data), let ctx = CGContext(consumer: consumer, mediaBox: &box, nil) else { return Data() }
        func add<V: View>(_ view: V) {
            ImageRenderer(content: view).render { _, draw in
                ctx.beginPDFPage(nil)
                draw(ctx)
                ctx.endPDFPage()
            }
        }
        add(self)
        for text in morePages { add(continuation(text)) }
        ctx.closePDF()
        return data as Data
    }
}
