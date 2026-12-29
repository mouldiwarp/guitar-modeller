import SwiftUI
import AppKit
import ImageIO
import UniformTypeIdentifiers
import simd
import GuitarKit

// The Body Designer tab: trace a body outline from a photo (scaled from the fretboard's width at the last fret and
// placed on the neck's centre line), edit it, keep it in a library, and export it.
//
// Photos stay in memory for this session only: neither the project nor the library ever stores them.

typealias BP = SIMD2<Double>

/// A photo or scan, downscaled for tracing, with its pixels.
struct BodyPhoto {
    let cg: CGImage
    let rgba: [UInt8]
    let width: Int
    let height: Int
    let name: String
    /// Degrees clockwise this picture is turned from the one imported.
    var degrees = 0.0
    /// With the background removed: how much of each pixel is the guitar, and the picture see-through elsewhere.
    var subject: [UInt8]? = nil
    var clear: CGImage? = nil

    /// Longest side kept, in pixels: plenty for a body outline and keeps the flood fill quick.
    static let maxSide = 2400

    static func load(_ url: URL) -> BodyPhoto? {
        let image: CGImage?
        if url.pathExtension.lowercased() == "pdf" {
            image = renderPDF(url)
        } else if let src = CGImageSourceCreateWithURL(url as CFURL, nil) {
            let opts: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                         kCGImageSourceCreateThumbnailWithTransform: true,   // phone photos' rotation
                                         kCGImageSourceThumbnailMaxPixelSize: maxSide]
            image = CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary)
        } else {
            image = nil
        }
        guard let img = image, img.width > 2, img.height > 2 else { return nil }
        return raster(img, name: url.lastPathComponent)
    }

    /// Size of the picture turned by `degrees`, so nothing is cut off.
    static func rotatedSize(_ w: Int, _ h: Int, degrees: Double) -> (Int, Int) {
        let a = degrees * .pi / 180, c = abs(cos(a)), s = abs(sin(a))
        return (max(1, Int((Double(w) * c + Double(h) * s).rounded())), max(1, Int((Double(w) * s + Double(h) * c).rounded())))
    }

    /// Where a pixel of the unturned picture (w × h) lands once it is turned clockwise by `degrees` (y down).
    static func rotatePoint(_ p: BP, w: Int, h: Int, degrees: Double) -> BP {
        let (W, H) = rotatedSize(w, h, degrees: degrees)
        let a = degrees * .pi / 180, c = cos(a), s = sin(a)
        let d = p - BP(Double(w) / 2, Double(h) / 2)
        return BP(c * d.x - s * d.y, s * d.x + c * d.y) + BP(Double(W) / 2, Double(H) / 2)
    }

    /// The source picture turned clockwise by `degrees`, the new corners filled with the picture's own border
    /// colour, so they read as background whichever way the body is found.
    static func rotated(_ src: CGImage, degrees: Double, name: String) -> BodyPhoto? {
        if abs(degrees) < 1e-9 { return raster(src, name: name) }
        let fill: SIMD3<UInt8> = raster(src, name: name).map { BodyTrace.borderColour(rgba: $0.rgba, width: $0.width, height: $0.height) }
            ?? SIMD3(255, 255, 255)
        let (W, H) = rotatedSize(src.width, src.height, degrees: degrees)
        guard let ctx = CGContext(data: nil, width: W, height: H, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.setFillColor(CGColor(srgbRed: Double(fill.x) / 255, green: Double(fill.y) / 255, blue: Double(fill.z) / 255, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: W, height: H))
        ctx.interpolationQuality = .high
        ctx.translateBy(x: Double(W) / 2, y: Double(H) / 2)
        ctx.rotate(by: -degrees * .pi / 180)   // CG is y-up: negative turns clockwise on screen
        ctx.draw(src, in: CGRect(x: -Double(src.width) / 2, y: -Double(src.height) / 2, width: Double(src.width), height: Double(src.height)))
        guard let img = ctx.makeImage() else { return nil }
        return raster(img, name: name)
    }

    /// The picture's RGBA pixels (row 0 at the top), transparent areas white.
    static func raster(_ img: CGImage, name: String) -> BodyPhoto? {
        let w = img.width, h = img.height
        var px = [UInt8](repeating: 0, count: w * h * 4)
        let cg: CGImage? = px.withUnsafeMutableBytes { buf in
            guard let ctx = CGContext(data: buf.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
            ctx.setFillColor(CGColor(gray: 1, alpha: 1))   // transparent areas read as white paper
            ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
            ctx.draw(img, in: CGRect(x: 0, y: 0, width: w, height: h))
            return ctx.makeImage()
        }
        guard let cg else { return nil }
        return BodyPhoto(cg: cg, rgba: px, width: w, height: h, name: name)
    }

    /// Page 1 of a PDF, rendered so its longest side is `maxSide` pixels.
    private static func renderPDF(_ url: URL) -> CGImage? {
        guard let doc = CGPDFDocument(url as CFURL), let page = doc.page(at: 1) else { return nil }
        let box = page.getBoxRect(.mediaBox)
        let turned = page.rotationAngle % 180 != 0
        let bw = turned ? box.height : box.width, bh = turned ? box.width : box.height
        guard bw > 0, bh > 0 else { return nil }
        let s = Double(maxSide) / max(bw, bh)
        let w = Int((bw * s).rounded()), h = Int((bh * s).rounded())
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.setFillColor(CGColor(gray: 1, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        ctx.scaleBy(x: s, y: s)
        ctx.concatenate(page.getDrawingTransform(.mediaBox, rect: CGRect(x: 0, y: 0, width: bw, height: bh),
                                                 rotate: 0, preserveAspectRatio: true))
        ctx.drawPDFPage(page)
        return ctx.makeImage()
    }

    /// The picture to work on: `source` turned by `degrees`, with `matte` (the guitar in white, unturned) if the
    /// background has been removed.
    static func make(_ source: CGImage, matte: CGImage?, degrees: Double, name: String) -> BodyPhoto? {
        guard var ph = rotated(source, degrees: degrees, name: name) else { return nil }
        ph.degrees = degrees
        guard let matte, let m = rotated(matte, degrees: degrees, name: name), m.width == ph.width, m.height == ph.height else { return ph }
        let alpha = (0..<(ph.width * ph.height)).map { m.rgba[$0 * 4] }
        var px = ph.rgba
        for i in alpha.indices {
            let a = Int(alpha[i])
            for c in 0..<3 { px[i * 4 + c] = UInt8(Int(px[i * 4 + c]) * a / 255) }   // premultiplied
            px[i * 4 + 3] = alpha[i]
        }
        ph.subject = alpha
        ph.clear = image(px, ph.width, ph.height)
        return ph
    }

    /// The background taken out of `img`: the picture over flat green, and the guitar's matte. nil when no subject
    /// is found. Both stay in memory only.
    @available(macOS 14.0, *)
    static func removeBackground(_ img: CGImage) throws -> (keyed: CGImage, matte: CGImage)? {
        guard let ph = raster(img, name: ""),
              let alpha = try SubjectCutout.alpha(of: ph.cg, rgba: ph.rgba) else { return nil }
        var grey = [UInt8](repeating: 255, count: alpha.count * 4)
        for i in alpha.indices { grey[i * 4] = alpha[i]; grey[i * 4 + 1] = alpha[i]; grey[i * 4 + 2] = alpha[i] }
        guard let keyed = image(SubjectCutout.composite(rgba: ph.rgba, alpha: alpha), ph.width, ph.height),
              let matte = image(grey, ph.width, ph.height) else { return nil }
        return (keyed, matte)
    }

    private static func image(_ px: [UInt8], _ w: Int, _ h: Int) -> CGImage? {
        guard let provider = CGDataProvider(data: Data(px) as CFData) else { return nil }
        return CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: w * 4,
                       space: CGColorSpace(name: CGColorSpace.sRGB)!,
                       bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                       provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }

    /// The mask drawn as a translucent gold layer.
    static func tint(_ m: [Bool], _ w: Int, _ h: Int) -> CGImage? {
        guard m.count == w * h else { return nil }
        var px = [UInt8](repeating: 0, count: w * h * 4)
        let a = 0.42
        let r = UInt8(197 * a), g = UInt8(160 * a), b = UInt8(89 * a), al = UInt8(255 * a)
        for i in 0..<(w * h) where m[i] {
            px[i * 4] = r; px[i * 4 + 1] = g; px[i * 4 + 2] = b; px[i * 4 + 3] = al
        }
        guard let provider = CGDataProvider(data: Data(px) as CFData) else { return nil }
        return CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: w * 4,
                       space: CGColorSpace(name: CGColorSpace.sRGB)!,
                       bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                       provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
    }
}

/// Screen <-> content mapping for a canvas: content units (pixels or mm) to view points.
struct CanvasXf {
    var scale: Double
    var centre: BP
    var size: CGSize
    /// +Y up (body mm) rather than down (photo pixels).
    var flip: Bool
    var sgn: Double { flip ? -1 : 1 }
    func v(_ p: BP) -> CGPoint {
        CGPoint(x: size.width / 2 + (p.x - centre.x) * scale, y: size.height / 2 + sgn * (p.y - centre.y) * scale)
    }
    func b(_ q: CGPoint) -> BP {
        BP((q.x - size.width / 2) / scale + centre.x, sgn * (q.y - size.height / 2) / scale + centre.y)
    }
}

/// Everything the Body tab keeps for this session only: the photo, the reference clicks, the mask, the view.
@MainActor
final class BodyEditor: ObservableObject {
    /// The photo, the outline to edit, or the body in 3D (`model`).
    enum Mode: String { case photo, outline, model }
    enum Step: Int, CaseIterable { case level, bass, treble, centre, seed }

    @Published var mode: Mode = .outline
    @Published var photo: BodyPhoto?
    @Published var step: Step = .level
    @Published var bass: BP?
    @Published var treble: BP?
    @Published var centre: BP?
    @Published var seed: SIMD2<Int>?
    @Published var tolerance = 0.14 { didSet { if tolerance != oldValue { recomputeMask() } } }
    @Published var controlPoints = 48
    /// What the trace looks at: the body's colour around the body click, or the plain background round the picture.
    enum EdgeSource: String { case body, background }
    @Published var edgeSource = EdgeSource(rawValue: UserDefaults.standard.string(forKey: "BodyEdgeSource") ?? "") ?? .body {
        didSet {
            guard edgeSource != oldValue else { return }
            UserDefaults.standard.set(edgeSource.rawValue, forKey: "BodyEdgeSource")
            recomputeMask()
        }
    }
    @Published private(set) var mask: [Bool]?
    /// Centre of the traced region, in pixels: which way the body lies from the board, whatever the body click was on.
    private var bodyCentre: BP?
    @Published private(set) var maskImage: CGImage?
    @Published var busy = false
    @Published var message: String?
    /// The outline points picked for moving or deleting together.
    @Published var selection: Set<Int> = []
    /// The single picked point, if exactly one is picked; setting it picks just that point.
    var selected: Int? {
        get { selection.count == 1 ? selection.first : nil }
        set { selection = newValue.map { [$0] } ?? [] }
    }
    /// The rubber-band box being dragged out, in view points.
    @Published var box: CGRect?
    /// While on, dragging on empty canvas draws a selection box instead of panning (as Shift-drag does).
    @Published var boxMode = false
    /// The photo as imported, before turning, and the same with its background removed (with the guitar's matte).
    private var original: CGImage?
    private var cut: (keyed: CGImage, matte: CGImage)?
    private var isPlan = false
    private var loadTask: Task<Void, Never>?
    /// Take the background out of imported photos (on unless turned off; needs macOS 14).
    @Published var removeBackground = UserDefaults.standard.object(forKey: "BodyRemoveBackground") as? Bool ?? true {
        didSet {
            guard removeBackground != oldValue else { return }
            UserDefaults.standard.set(removeBackground, forKey: "BodyRemoveBackground")
            applyBackground()
        }
    }
    static var canRemoveBackground: Bool { if #available(macOS 14.0, *) { true } else { false } }
    /// With the background removed, trace the cut-out itself rather than a colour selection.
    @Published var traceCutout = true { didSet { if traceCutout != oldValue { recomputeMask() } } }
    var hasCutout: Bool { photo?.subject != nil }
    var usingCutout: Bool { hasCutout && traceCutout }
    /// Degrees clockwise the photo is turned.
    @Published private(set) var rotation = 0.0
    /// Picking two points along a string (bridge end, then toward the head) to level the photo.
    @Published var levelling = false
    @Published var levelPoints: [BP] = []
    @Published var showGrid = false
    /// Set once the photo has been levelled from a string: the centre line then runs straight across, so the
    /// centre-line click is optional.
    @Published private(set) var levelled = false
    private var rotateTask: Task<Void, Never>?
    /// The shape the last trace made: tracing again updates it rather than making another.
    var tracedID: UUID?

    // View state per canvas
    struct ViewState { var zoom = 1.0; var pan = BP.zero }
    @Published var views: [Mode: ViewState] = [.photo: .init(), .outline: .init()]
    /// The outline canvas's content box (mm), fixed when fitted so the view doesn't move while points are dragged.
    @Published var fitBounds: (min: BP, max: BP)?
    // Measuring between two points on the photo (pixels) or the outline (mm).
    @Published var measuring = false
    @Published var measure: [Mode: [BP]] = [:]
    /// The measuring point the pointer is over or dragging, drawn brighter.
    @Published var measureHot: Int?
    /// The real distance between the two points, typed in to set the scale (0 = none yet).
    @Published var knownLength = 0.0
    /// The photo's scale once set from a known distance; nil scales it from the board's width at the last fret.
    @Published private(set) var knownScale: Double?
    /// The outline that was last scaled together with the photo.
    private var scaledID: UUID?
    /// Bumped to frame the 3D view again (FIT).
    @Published var modelFitToken = 0
    /// Points clicked on the 3D body to measure between.
    @Published var modelPicks: [SIMD3<Double>] = []
    struct Frame { var xf: CanvasXf; var fitScale: Double; var mid: BP }
    var frames: [Mode: Frame] = [:]
    /// Pointer position over the canvas (nil when not over it), for wheel zoom and keys.
    var hover: CGPoint?

    enum Drag { case point(Int), group(CGPoint, [Int: BP]), box(CGPoint, Set<Int>), pan(CGPoint), pickup(Pickup.Slot, CGPoint, Double), control(UUID, CGPoint, BP), cavity(CavityGrab), lug(UUID, CGPoint, BP, moved: Bool), plate(CGPoint, BP, moved: Bool), plateTurn(moved: Bool), bevelMove(CGPoint, BP), bevelTurn(BP, Double), belly(Carve.Grip, CGPoint, Carve), access(Carve.Grip, CGPoint, AccessField), measure(Int, CGSize), ignore }
    var drag: Drag?

    /// A handle of a control cavity. An automatic cavity (`shape` nil) becomes one shaped by hand once the handle moves.
    struct CavityGrab {
        var shape: Int?
        var handles: [BP]
        var index: Int
        var start: CGPoint
        var moved = false
    }

    private var cavityHandles: [(wall: [BP], handles: [BP])] = []
    /// Each cavity's handles: its own, or for an automatic one some that fit it.
    func handles(_ c: ControlPlan.Cavity, _ shape: BodyShape) -> [BP] {
        if let n = c.shape { return shape.cavityShapes?[n] ?? [] }
        if let known = cavityHandles.first(where: { $0.wall == c.wall }) { return known.handles }
        let h = ControlCavity.handles(for: c.wall)
        cavityHandles = [(c.wall, h)] + cavityHandles.prefix(5)
        return h
    }

    /// The outline before a change; `scale` is set when the photo's scale changed with it.
    private struct UndoStep { var id: UUID, points: [BP], scale: Double??, measure: [BP]? = nil, controls: [BodyControl]?? = nil, cavities: [[BP]]?? = nil, lugs: [CoverLug]?? = nil, plate: ControlPlate?? = nil, slide = 0.0 }
    private var undoStack: [UndoStep] = []
    var canUndo: Bool { !undoStack.isEmpty }
    weak var project: ProjectController?

    private var maskTask: Task<Void, Never>?
    private var monitor: Any?

    // Smooth outline cache
    private var cachePts: [BP] = []
    private var cacheOutline: [BP] = []
    func outline(_ pts: [BP]) -> [BP] {
        if pts != cachePts { cachePts = pts; cacheOutline = BodyGeometry.smoothClosed(pts, perSpan: 16) }
        return cacheOutline
    }

    // MARK: Photo

    func importPhoto() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image, .pdf]
        panel.message = "A photo of the body from straight above, with the neck or fretboard on it (or a PDF plan)."
        guard panel.runModal() == .OK, let url = panel.url else { return }
        loadPhoto(url)
    }

    /// Loads a photo without the Open panel (also used by the `--body-photo <path>` launch option).
    func loadPhoto(_ url: URL) {
        loadTask?.cancel()
        busy = true
        loadTask = Task {
            let ph = await Task.detached(priority: .userInitiated) { BodyPhoto.load(url) }.value
            guard !Task.isCancelled else { return }
            busy = false
            guard let ph else { message = "Couldn't read \(url.lastPathComponent) as a picture."; return }
            maskTask?.cancel()
            rotateTask?.cancel()
            photo = ph
            original = ph.cg; cut = nil; isPlan = url.pathExtension.lowercased() == "pdf"   // plans are left as drawn
            rotation = 0; levelling = true; levelPoints = []; levelled = false
            forgetScale()
            bass = nil; treble = nil; centre = nil; seed = nil; mask = nil; maskImage = nil; bodyCentre = nil
            step = .level; message = nil; tracedID = nil; traceCutout = true
            views[.photo] = .init()
            mode = .photo
            applyBackground()
        }
    }

    /// Removes or restores the photo's background to match the option. Reference clicks stay where they are.
    func applyBackground() {
        loadTask?.cancel()
        guard let original, photo != nil else { return }
        guard removeBackground, !isPlan, cut == nil, #available(macOS 14.0, *) else { render(); return }
        busy = true
        loadTask = Task {
            let result = await Task.detached(priority: .userInitiated) { try? BodyPhoto.removeBackground(original) }.value
            guard !Task.isCancelled else { return }
            busy = false
            guard let result else { message = "No guitar could be picked out from the background: the photo is as imported."; return }
            cut = result
            render()
        }
    }

    /// The picture that `photo` is turned from.
    private var source: (image: CGImage, matte: CGImage?)? {
        if removeBackground, let cut { return (cut.keyed, cut.matte) }
        return original.map { ($0, nil) }
    }

    /// Start the photo work again: back to the photo as imported, no level, reference clicks or trace. The shape stays.
    func restartTrace() {
        maskTask?.cancel()
        rotateTask?.cancel()
        busy = false
        bass = nil; treble = nil; centre = nil; seed = nil; mask = nil; maskImage = nil; bodyCentre = nil
        rotation = 0; levelling = photo != nil; levelPoints = []; levelled = false
        forgetScale()
        step = .level; message = nil; tracedID = nil; traceCutout = true
        views[.photo] = .init()
        if photo != nil { mode = .photo; render() }
    }

    /// The shape a full reset took away, until it's brought back or another shape is made.
    @Published var resetShape: BodyShape?

    /// Start the body from nothing: no photo, no shape. UNDO RESET brings the shape back.
    func resetAll() {
        if let cur = project?.body.shape { resetShape = cur }
        clearPhoto()
        project?.body.shape = nil
        selection = []; boxMode = false; undoStack = []; fitBounds = nil
        views = [.photo: .init(), .outline: .init()]
        mode = .outline
    }

    func undoReset() {
        guard let s = resetShape else { return }
        project?.body.shape = s
        resetShape = nil
    }

    func clearPhoto() {
        loadTask?.cancel()
        busy = false
        maskTask?.cancel()
        rotateTask?.cancel()
        photo = nil; bass = nil; treble = nil; centre = nil; seed = nil; mask = nil; maskImage = nil; bodyCentre = nil
        original = nil; cut = nil; rotation = 0; levelling = false; levelPoints = []; levelled = false
        forgetScale()
        step = .level; tracedID = nil
        if mode == .photo { mode = .outline }
    }

    /// The first step still to do. Levelling can be passed over (a photo may already be square).
    private var nextStep: Step { Step.allCases.first { $0 != .level && !value(of: $0) } ?? .seed }

    /// Goes to a step; the first one is levelling from a string.
    func choose(_ s: Step) {
        if s == .level { startLevelling(); return }
        cancelLevelling()
        step = s
        mode = .photo
    }

    /// The prompt for the current step, or what to do once every point is in.
    var promptText: String {
        Step.allCases.allSatisfy { $0 == .level || value(of: $0) }
            ? "Reference set: press TRACE, or pick a step to place it again."
            : BodyPanel.prompt(step)
    }

    func value(of s: Step) -> Bool {
        switch s {
        case .level: levelled
        case .bass: bass != nil
        case .treble: treble != nil
        case .centre: centre != nil
        case .seed: seed != nil
        }
    }

    /// A click on the photo, in pixels.
    func click(_ p: BP) {
        guard let ph = photo, p.x >= 0, p.y >= 0, p.x < Double(ph.width), p.y < Double(ph.height) else { return }
        if levelling {
            levelPoints.append(p)
            if levelPoints.count == 2 { level(from: levelPoints[0], to: levelPoints[1]) }
            return
        }
        switch step {
        case .level: return
        case .bass: bass = p
        case .treble: treble = p
        case .centre: centre = p
        case .seed:
            seed = SIMD2(Int(p.x), Int(p.y))
            recomputeMask()
            return
        }
        // On to the next point still missing.
        step = nextStep
    }

    func recomputeMask() {
        maskTask?.cancel()
        let subject = usingCutout ? photo?.subject : nil
        guard let ph = photo, seed != nil else { mask = nil; maskImage = nil; bodyCentre = nil; busy = false; return }
        let s = seed!
        let tol = tolerance, fromBackground = edgeSource == .background
        busy = true
        maskTask = Task {
            try? await Task.sleep(nanoseconds: 120_000_000)   // let the tolerance slider settle
            guard !Task.isCancelled else { return }
            let rgba = ph.rgba, w = ph.width, h = ph.height
            let (m, img, c) = await Task.detached(priority: .userInitiated) { () -> ([Bool], CGImage?, BP?) in
                let m: [Bool] = subject.map { a in a.map { $0 > 127 } } ?? (fromBackground
                    ? BodyTrace.backgroundMask(rgba: rgba, width: w, height: h, seed: s, tolerance: tol)
                    : BodyTrace.floodMask(rgba: rgba, width: w, height: h, seed: s, tolerance: tol))
                return (m, BodyPhoto.tint(m, w, h), BodyTrace.bodyCentre(mask: m, width: w, height: h))
            }.value
            guard !Task.isCancelled else { return }
            bodyCentre = c
            mask = m; maskImage = img; busy = false
            let n = m.reduce(0) { $0 + ($1 ? 1 : 0) }
            message = n == 0 ? BodyTrace.TraceError.emptyMask.description : nil
        }
    }

    func reference() -> BodyTrace.Reference? {
        guard let bass, let treble else { return nil }
        var centre: BP
        if let c = self.centre {
            centre = c
        } else if levelled {
            // Straight across, toward the tail (the left, where a levelled photo puts the body).
            let mid = (bass + treble) / 2
            centre = mid - BP(max(60, 2 * simd_length(treble - bass)), 0)
        } else {
            return nil
        }
        // The centre point should lie toward the tail. If it was clicked out
        // along the neck instead, mirror it through the board's middle, so
        // either side works. The traced region shows which way the tail is (the
        // body click may be on the background); before a trace, the body click.
        if let toward = bodyCentre ?? seed.map({ BP(Double($0.x), Double($0.y)) }) {
            let mid = (bass + treble) / 2
            let toSeed = toward - mid
            let d = centre - mid
            if d.x * toSeed.x + d.y * toSeed.y < 0 { centre = mid - d }
        }
        return BodyTrace.Reference(bassEdge: bass, trebleEdge: treble, centreLinePoint: centre)
    }

    // MARK: Rotation

    func startLevelling() {
        levelling = true; levelPoints = []; step = .level; mode = .photo
    }

    func cancelLevelling() {
        levelling = false; levelPoints = []
        if step == .level { step = nextStep }
    }

    /// Turn the photo so the line from `a` (bridge end of a string) to `b` (toward the head) runs left to right.
    func level(from a: BP, to b: BP) {
        levelling = false; levelPoints = []
        let d = b - a
        guard hypot(d.x, d.y) > 4 else { message = "Those two points are too close together: pick them further apart along the string."; return }
        setRotation(rotation - atan2(d.y, d.x) * 180 / .pi)
        levelled = true
        centre = nil   // the levelled string gives the centre line
        step = nextStep
    }

    func rotate(by deg: Double) { setRotation(rotation + deg) }

    /// Turn the photo to `deg` clockwise. Reference clicks turn with it, so nothing needs placing again.
    func setRotation(_ deg: Double) {
        var r = deg.truncatingRemainder(dividingBy: 360)
        if r > 180 { r -= 360 } else if r <= -180 { r += 360 }
        r = (r * 100).rounded() / 100
        guard photo != nil, r != rotation else { return }
        rotation = r
        render()
    }

    /// Makes `photo` again from the source at `rotation`. Reference clicks turn with it.
    private func render() {
        guard let src = source, let ph = photo else { return }
        rotateTask?.cancel()
        maskTask?.cancel()
        busy = true
        let name = ph.name, r = rotation
        rotateTask = Task {
            try? await Task.sleep(nanoseconds: 60_000_000)   // let a slider or repeated clicks settle
            guard !Task.isCancelled else { return }
            let turned = await Task.detached(priority: .userInitiated) { BodyPhoto.make(src.image, matte: src.matte, degrees: r, name: name) }.value
            guard !Task.isCancelled, let turned, let cur = photo else { busy = false; return }
            // Map clicks from the picture on screen back to the source, then into the newly turned one.
            let sw = src.image.width, sh = src.image.height, old = cur.degrees
            func move(_ p: BP) -> BP {
                let a = -old * .pi / 180, c = cos(a), s = sin(a)
                let d = p - BP(Double(cur.width) / 2, Double(cur.height) / 2)
                let srcP = BP(c * d.x - s * d.y, s * d.x + c * d.y) + BP(Double(sw) / 2, Double(sh) / 2)
                return BodyPhoto.rotatePoint(srcP, w: sw, h: sh, degrees: r)
            }
            if old != r {
                bass = bass.map(move); treble = treble.map(move); centre = centre.map(move)
                levelPoints = levelPoints.map(move)
                measure[.photo] = measure[.photo]?.map(move)
                if let s = seed {
                    let q = move(BP(Double(s.x), Double(s.y)))
                    seed = SIMD2(min(turned.width - 1, max(0, Int(q.x))), min(turned.height - 1, max(0, Int(q.y))))
                }
            }
            photo = turned
            mask = nil; maskImage = nil; bodyCentre = nil; busy = false
            recomputeMask()
        }
    }

    // MARK: Undo

    func pushUndo(_ shape: BodyShape) {
        push(UndoStep(id: shape.id, points: shape.points, scale: nil))
    }

    /// Before a knob or switch is dragged, or a cavity's shape is changed.
    func pushControls(_ shape: BodyShape) {
        push(UndoStep(id: shape.id, points: shape.points, scale: nil, controls: .some(shape.controls), cavities: .some(shape.cavityShapes),
                      lugs: .some(shape.coverLugs), plate: .some(shape.plate)))
    }

    private func push(_ step: UndoStep) {
        var step = step
        step.slide = project?.bodySlide ?? 0
        undoStack.append(step)
        if undoStack.count > 200 { undoStack.removeFirst() }
    }

    func undo() {
        guard let project, let shape = project.body.shape else { return }
        while let step = undoStack.popLast() {
            guard step.id == shape.id else { continue }
            // The body may have been slid to another join fret since: that isn't undone here.
            let slid = BP(project.bodySlide - step.slide, 0)
            project.body.shape?.points = step.points.map { $0 + slid }
            if let c = step.controls { project.body.shape?.controls = c?.map { var k = $0; k.at += slid; return k } }
            if let p = step.plate { project.body.shape?.plate = p.map { var k = $0; k.at += slid; return k } }
            if let c = step.lugs { project.body.shape?.coverLugs = c?.map { var l = $0; if l.control == nil { l.at += slid }; return l } }
            if let c = step.cavities { project.body.shape?.cavityShapes = c?.map { $0.map { $0 + slid } } }
            if let scale = step.scale { knownScale = scale; measure[.outline] = step.measure?.map { $0 + slid } }
            selected = nil
            return
        }
    }

    // MARK: Measure and scale

    /// `ProjectController.bodySlide` when the photo came in: it has been slid by the difference since.
    private var slideAtPhoto = 0.0
    var photoSlide: Double { (project?.bodySlide ?? 0) - slideAtPhoto }

    private var measureSlide = 0.0
    /// Keeps the points measured on the outline with the body as it slides.
    func slideMeasure(to new: Double) {
        measure[.outline] = measure[.outline]?.map { $0 + BP(new - measureSlide, 0) }
        measureSlide = new
    }

    private func forgetScale() { slideAtPhoto = project?.bodySlide ?? 0; knownScale = nil; scaledID = nil; measure[.photo] = nil; knownLength = 0 }

    func toggleMeasuring() {
        measuring.toggle()
        if measuring { cancelLevelling(); boxMode = false; selection = [] }
        measure = [:]; knownLength = 0; measureHot = nil
    }

    /// The measuring point near enough to `q` to take hold of.
    func measurePoint(near q: CGPoint, xf: CanvasXf) -> Int? {
        let d = (measure[mode] ?? []).map { hypot(xf.v($0).x - q.x, xf.v($0).y - q.y) }
        guard let i = d.indices.min(by: { d[$0] < d[$1] }), d[i] < 22 else { return nil }
        return i
    }

    /// A click while measuring places the first point, then the second. After that the points are only dragged, so a
    /// stray click can't lose them; NEW MEASUREMENT starts again.
    func addMeasurePoint(_ p: BP) {
        let now = measure[mode] ?? []
        if now.count < 2 { measure[mode] = now + [p] }
    }

    /// Sets the photo's scale (nil: from the board's width again), `old` being its scale now and `new` the one it will
    /// have. An outline traced from the photo is scaled with it, about the last fret on the centre line, which is where
    /// the photo is held, so the two stay together.
    func setPhotoScale(_ known: Double?, old: Double, new: Double, xLastFret: Double, outlineToo: Bool = false) {
        guard old > 0, new > 0, new.isFinite else { return }
        if let shape = project?.body.shape, outlineToo || shape.id == tracedID || shape.id == scaledID {
            scaledID = shape.id
            scaleOutline(shape, by: new / old, xLastFret: xLastFret, undoScale: .some(knownScale))
        }
        knownScale = known
    }

    func scaleOutline(_ shape: BodyShape, by k: Double, xLastFret: Double, undoScale: Double?? = nil) {
        push(UndoStep(id: shape.id, points: shape.points, scale: undoScale, measure: measure[.outline], controls: .some(shape.controls),
                      cavities: .some(shape.cavityShapes), lugs: .some(shape.coverLugs), plate: .some(shape.plate)))
        project?.body.shape?.points = BodyGeometry.scaled(shape.points, by: k, about: BP(xLastFret, 0))
        project?.body.shape?.controls = shape.controls?.map { var c = $0; c.at = BP(xLastFret, 0) + (c.at - BP(xLastFret, 0)) * k; return c }
        if let p = shape.plate { project?.body.shape?.plate?.at = BP(xLastFret, 0) + (p.at - BP(xLastFret, 0)) * k }
        project?.body.shape?.coverLugs = shape.coverLugs?.map { l in
            var k2 = l
            k2.at = l.control == nil ? BP(xLastFret, 0) + (l.at - BP(xLastFret, 0)) * k : l.at * k
            return k2
        }
        project?.body.shape?.cavityShapes = shape.cavityShapes?.map { BodyGeometry.scaled($0, by: k, about: BP(xLastFret, 0)) }
        measure[.outline] = measure[.outline].map { BodyGeometry.scaled($0, by: k, about: BP(xLastFret, 0)) }
        fitBounds = nil
    }

    func deletePoint(_ i: Int) { deletePoints([i]) }

    /// Removes the given points in one undoable step, always keeping at least four.
    func deletePoints(_ ids: Set<Int>) {
        guard let project, let shape = project.body.shape else { return }
        let gone = ids.filter { shape.points.indices.contains($0) }
        guard !gone.isEmpty else { return }
        guard shape.points.count - gone.count >= 4 else {
            message = "An outline needs at least four points: pick fewer to delete."
            return
        }
        pushUndo(shape)
        project.body.shape?.points = shape.points.enumerated().filter { !gone.contains($0.offset) }.map(\.element)
        selection = []
        message = nil
    }

    func selectAll() {
        guard let n = project?.body.shape?.points.count else { return }
        selection = Set(0..<n)
    }

    // MARK: View

    func frame(_ mode: Mode, size: CGSize, content: (min: BP, max: BP)) -> CanvasXf {
        let span = content.max - content.min
        let fit = min(size.width / max(1e-6, span.x * 1.12), size.height / max(1e-6, span.y * 1.12))
        let mid = (content.min + content.max) / 2
        let vs = views[mode] ?? .init()
        let xf = CanvasXf(scale: max(1e-6, fit * vs.zoom), centre: mid + vs.pan, size: size, flip: mode == .outline)
        frames[mode] = Frame(xf: xf, fitScale: fit, mid: mid)
        return xf
    }

    func pan(by d: CGSize) {
        guard let f = frames[mode] else { return }
        var vs = views[mode] ?? .init()
        vs.pan.x -= d.width / f.xf.scale
        vs.pan.y -= f.xf.sgn * d.height / f.xf.scale
        views[mode] = vs
    }

    func zoom(by k: Double, at q: CGPoint) {
        guard let f = frames[mode], f.fitScale > 0 else { return }
        var vs = views[mode] ?? .init()
        let z = min(80, max(0.2, vs.zoom * k))
        let p = f.xf.b(q)
        let s = f.fitScale * z
        let c = BP(p.x - (q.x - f.xf.size.width / 2) / s, p.y - f.xf.sgn * (q.y - f.xf.size.height / 2) / s)
        vs.zoom = z
        vs.pan = c - f.mid
        views[mode] = vs
    }

    func resetView(fit bounds: (min: BP, max: BP)? = nil) {
        if mode == .model { modelFitToken += 1; modelPicks = []; return }
        if mode == .outline { fitBounds = bounds }
        views[mode] = .init()
    }

    // MARK: Events

    func installMonitor() {
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.scrollWheel, .magnify, .keyDown]) { [weak self] e in
            guard let self else { return e }
            return MainActor.assumeIsolated { self.handle(e) } ? nil : e
        }
    }

    /// True when the event was used.
    private func handle(_ e: NSEvent) -> Bool {
        guard let q = hover else { return false }
        // The 3D view orbits and zooms itself.
        if mode == .model { return false }
        switch e.type {
        case .scrollWheel:
            if e.hasPreciseScrollingDeltas {
                if e.modifierFlags.contains(.command) { zoom(by: exp(e.scrollingDeltaY * 0.01), at: q) }
                else { pan(by: CGSize(width: e.scrollingDeltaX, height: e.scrollingDeltaY)) }
            } else {
                zoom(by: exp(e.scrollingDeltaY * 0.08), at: q)
            }
            return true
        case .magnify:
            zoom(by: 1 + e.magnification, at: q)
            return true
        case .keyDown:
            if NSApp.keyWindow?.firstResponder is NSText { return false }
            let flags = e.modifierFlags.intersection(.deviceIndependentFlagsMask)
            if mode == .photo, photo != nil {
                if e.keyCode == 53, levelling { cancelLevelling(); return true }
                let big = flags.contains(.shift)
                if e.charactersIgnoringModifiers == "[" || e.charactersIgnoringModifiers == "{" { rotate(by: big ? -1 : -0.1); return true }
                if e.charactersIgnoringModifiers == "]" || e.charactersIgnoringModifiers == "}" { rotate(by: big ? 1 : 0.1); return true }
            }
            if (e.keyCode == 51 || e.keyCode == 117), mode == .outline, !selection.isEmpty, flags.isDisjoint(with: [.command, .option, .control]) {
                deletePoints(selection); return true
            }
            if e.keyCode == 53, measuring { toggleMeasuring(); return true }
            if e.keyCode == 53, mode == .outline, !selection.isEmpty { selection = []; return true }
            if e.charactersIgnoringModifiers?.lowercased() == "a", flags == .command, mode == .outline {
                selectAll(); return true
            }
            if e.charactersIgnoringModifiers?.lowercased() == "z", flags == .command, mode == .outline, canUndo {
                undo(); return true
            }
            return false
        default:
            return false
        }
    }
}

extension NSCursor {
    /// A fine crosshair with an open centre, so what is being measured shows through.
    static let measureCross: NSCursor = {
        let side: CGFloat = 41, c = side / 2
        let image = NSImage(size: NSSize(width: side, height: side), flipped: false) { _ in
            let lines = NSBezierPath()
            for (dx, dy) in [(1.0, 0.0), (-1, 0), (0, 1), (0, -1)] {
                lines.move(to: NSPoint(x: c + dx * 4, y: c + dy * 4))
                lines.line(to: NSPoint(x: c + dx * 19, y: c + dy * 19))
            }
            NSColor.black.withAlphaComponent(0.8).setStroke(); lines.lineWidth = 3; lines.stroke()
            NSColor.white.setStroke(); lines.lineWidth = 1; lines.stroke()
            NSColor(srgbRed: 1, green: 0.16, blue: 0.12, alpha: 1).setFill()
            NSBezierPath(ovalIn: NSRect(x: c - 1, y: c - 1, width: 2, height: 2)).fill()
            return true
        }
        return NSCursor(image: image, hotSpot: NSPoint(x: c, y: c))
    }()

    /// A red-dot gun sight: a fine ring and four ticks round a small dot that marks the exact point clicked.
    static let redDot: NSCursor = {
        let side: CGFloat = 33, c = side / 2
        let image = NSImage(size: NSSize(width: side, height: side), flipped: false) { _ in
            let sight = NSBezierPath()
            sight.appendOval(in: NSRect(x: c - 10, y: c - 10, width: 20, height: 20))
            for (dx, dy) in [(1.0, 0.0), (-1, 0), (0, 1), (0, -1)] {
                sight.move(to: NSPoint(x: c + dx * 6, y: c + dy * 6))
                sight.line(to: NSPoint(x: c + dx * 15, y: c + dy * 15))
            }
            // A dark edge under the red keeps it visible on red wood as well as on green.
            NSColor.black.withAlphaComponent(0.75).setStroke(); sight.lineWidth = 3; sight.stroke()
            NSColor(srgbRed: 1, green: 0.16, blue: 0.12, alpha: 1).setStroke(); sight.lineWidth = 1.2; sight.stroke()
            NSColor.white.setFill(); NSBezierPath(ovalIn: NSRect(x: c - 2.5, y: c - 2.5, width: 5, height: 5)).fill()
            NSColor(srgbRed: 1, green: 0.1, blue: 0.08, alpha: 1).setFill()
            NSBezierPath(ovalIn: NSRect(x: c - 1.6, y: c - 1.6, width: 3.2, height: 3.2)).fill()
            return true
        }
        return NSCursor(image: image, hotSpot: NSPoint(x: c, y: c))
    }()
}

// MARK: - Tab

struct BodyView: View {
    @EnvironmentObject var store: ModelStore
    @EnvironmentObject var project: ProjectController
    @StateObject private var editor = BodyEditor()
    @ObservedObject private var library = BodyLibraryStore.shared
    @AppStorage("bodyShowPhoto") private var showPhoto = true

    private var layout: FretboardLayout { store.layout }

    var body: some View {
        VStack(spacing: 0) {
            HStack(alignment: .top, spacing: 10) {
                BodyPanel(editor: editor, library: library).frame(width: 340)
                BodyCanvas(editor: editor, showPhoto: showPhoto)
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                    .padding(1)
                    .gmCard()
            }
            .padding(10)
            bottomBar
        }
        .onAppear {
            editor.project = project
            if editor.photo == nil, let i = CommandLine.arguments.firstIndex(of: "--body-photo"), i + 1 < CommandLine.arguments.count {
                editor.loadPhoto(URL(fileURLWithPath: CommandLine.arguments[i + 1]))
            }
            editor.installMonitor()
            editor.slideMeasure(to: project.bodySlide)
        }
        .onChange(of: project.bodySlide) { editor.slideMeasure(to: $0) }
    }

    private var bottomBar: some View {
        HStack(spacing: 14) {
            HStack(spacing: 4) {
                LatchButton(title: "PHOTO", on: editor.mode == .photo) { editor.mode = .photo }.frame(width: 66)
                    .disabled(editor.photo == nil)
                    .opacity(editor.photo == nil ? 0.45 : 1)
                    .help("The photo: click the reference points and the body")
                LatchButton(title: "OUTLINE", on: editor.mode == .outline) { editor.mode = .outline }.frame(width: 72)
                    .help("The outline in body coordinates, to edit")
                LatchButton(title: "3D", on: editor.mode == .model) { editor.mode = .model }.frame(width: 46)
                    .disabled(project.body.shape == nil)
                    .opacity(project.body.shape == nil ? 0.45 : 1)
                    .help("The body as the STL will be, in 3D: the blank at its thickness, with the neck pocket cut when NECK is on")
            }
            LatchButton(title: "FIT", on: false, tint: Theme.haze) { editor.resetView() }.frame(width: 50)
                .help("Zoom to fit")
            LatchButton(title: "MEASURE", on: editor.measuring && editor.mode != .model) { editor.toggleMeasuring() }.frame(width: 76)
                .disabled(editor.mode == .model)
                .opacity(editor.mode == .model ? 0.45 : 1)
                .help("Measure between two points on the photo or the outline, and set the scale from a distance you know. In 3D, just click two points.")
            Rectangle().fill(Theme.gold.opacity(0.25)).frame(width: 1, height: 20)
            LatchButton(title: "NECK", on: project.body.showNeck, tint: Theme.haze) { project.body.showNeck.toggle() }.frame(width: 56)
                .help("Show the board, the pocket and the centre line over the body")
            LatchButton(title: "UNDER-PHOTO", on: showPhoto && editor.photo != nil, tint: Theme.haze) { showPhoto.toggle() }.frame(width: 96)
                .disabled(editor.photo == nil)
                .help("Show the photo faintly under the outline (this session only; photos are never saved)")
            Text(editor.measuring && editor.mode != .model ? "Click two points, then drag either to adjust it (⇧ for no snapping) · zoom in for accuracy · scroll to zoom · Esc to finish"
                 : editor.mode == .outline ? "Drag points, pickups, controls, the control plate, the cavity's handles and the carves' lines · ⇧-drag a box to pick several · double-click an edge to add · click the cavity's outer line for a half circle · ⌥-click or Delete to remove · ⌘Z undo · scroll to zoom"
                 : editor.mode == .model ? "Drag to orbit · ⌘-scroll or pinch to zoom · click two points to measure · FIT to reset"
                                         : "Click to place the current point · drag to pan · scroll to zoom")
                .font(.system(size: 10.5)).foregroundStyle(Theme.dim).lineLimit(1).minimumScaleFactor(0.7)
            Spacer(minLength: 8)
            let has = project.body.shape != nil
            BigLampButton(title: "STL", systemImage: "cube", tint: Theme.haze, enabled: has) { export(.stl) }
            BigLampButton(title: "SVG", systemImage: "square.and.arrow.up", tint: Theme.haze, enabled: has) { export(.svg) }
            BigLampButton(title: "DXF", systemImage: "square.and.arrow.up", enabled: has) { export(.dxf) }
        }
        .padding(.horizontal, 14)
        .frame(height: 48)
        .background(Theme.obsidian.opacity(0.88))
        .overlay(alignment: .top) { Rectangle().fill(Theme.gold.opacity(0.4)).frame(height: 1) }
    }

    enum ExportKind: String { case stl, svg, dxf }

    private func planLines(_ shape: BodyShape) -> [BodyShape.PlanLine] {
        shape.planLines(board: layout, fit: project.pocket.fit, bassSide: BodyTrace.bassSign(trebleOnPlusY: store.markers.strings.trebleOnPlusY))
    }

    private func export(_ kind: ExportKind) {
        guard let shape = project.body.shape else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [UTType(filenameExtension: kind.rawValue) ?? .data]
        let stem = shape.displayName.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-")
        panel.nameFieldStringValue = "\(stem).\(kind.rawValue)"
        panel.message = "The body outline, 1:1 in mm. X0 = heel end of the board, Y0 = centre line"
            + (kind == .stl ? ", Z0 = body top." + (project.body.showNeck ? " With the neck pocket cut (NECK is on)." : " No neck pocket (NECK is off).") + " Pickup routs, control holes and cavity, and carves included."
               : ". The saddle line, pickup routs, control holes, cavity and carve edges are on their own layers, all as seen from the top.")
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            switch kind {
            case .stl: let input = BodyMesh.Input(shape, store: store, project: project)
                let built = input.build()
                if !built.warnings.isEmpty {
                    let alert = NSAlert()
                    alert.messageText = "Check before cutting"
                    alert.informativeText = built.warnings.joined(separator: "\n")
                    alert.runModal()
                }
                try STLWriter.binary(built.mesh).write(to: url, options: .atomic)
            case .svg: try BodyGeometry.svg(shape.outline(), name: shape.displayName, lines: planLines(shape)).write(to: url, atomically: true, encoding: .utf8)
            case .dxf: try BodyGeometry.dxf(shape.outline(), lines: planLines(shape)).write(to: url, atomically: true, encoding: .utf8)
            }
        } catch { NSAlert(error: error).runModal() }
    }
}

// MARK: - 3D

/// The body mesh the 3D view shows and the STL exports: with the neck pocket cut when the neck is shown.
@MainActor
enum BodyMesh {
    /// Everything the mesh is made from, so it can be built away from the main thread.
    struct Input: Equatable, Sendable {
        var shape: BodyShape, board: FretboardParameters, neck: NeckParameters, pocket: NeckPocketSettings
        var pocketed: Bool, bassSide: Double

        @MainActor init(_ shape: BodyShape, store: ModelStore, project: ProjectController, pocketed: Bool? = nil) {
            self.shape = shape; board = store.layout.params; neck = project.neck; pocket = project.pocket
            self.pocketed = pocketed ?? project.body.showNeck
            bassSide = BodyTrace.bassSign(trebleOnPlusY: store.markers.strings.trebleOnPlusY)
        }

        nonisolated func build() -> (mesh: IndexedMesh, warnings: [String]) {
            shape.build(board: FretboardLayout(board), neck: neck, pocket: pocket, pocketed: pocketed, bassSide: bassSide)
        }
    }

    /// Remakes the mesh when something it is made from changes. Carves take a moment, so it is built in the background
    /// and, while something is being dragged, only the latest state is built.
    @MainActor final class Cache: ObservableObject {
        private var wanted: Input?
        private var building = false
        @Published private(set) var mesh: IndexedMesh?
        @Published private(set) var warnings: [String] = []
        private(set) var version = 0

        func update(_ input: Input) {
            guard input != wanted else { return }
            wanted = input
            if !building { start() }
        }

        private func start() {
            guard let input = wanted else { return }
            building = true
            Task {
                let built = await Task.detached(priority: .userInitiated) { input.build() }.value
                version += 1
                warnings = built.warnings
                mesh = built.mesh
                building = false
                if wanted != input { start() }
            }
        }
    }
}

/// The body in 3D in the canvas: orbit, zoom and measure as in the Fretboard Designer. Follows every change to the
/// outline, thickness, board, neck and pocket.
struct Body3DView: View {
    @EnvironmentObject var store: ModelStore
    @EnvironmentObject var project: ProjectController
    @ObservedObject var editor: BodyEditor
    @StateObject private var cache = BodyMesh.Cache()
    @StateObject private var look = GuitarLook()
    @State private var back = false

    var body: some View {
        if let shape = project.body.shape {
            let layout = store.layout
            let input = BodyMesh.Input(shape, store: store, project: project)
            let bridge = shape.bridge ?? BridgeMarker()
            let x = bridge.x(layout)
            let _ = look.update(project.appearance, hardware: project.hardware, shape: shape, markers: store.markers, layout: layout,
                                neck: project.neck, nutSlot: project.toolpath.settings.nutSlot)
            Group {
                if let m = cache.mesh {
                    ModelViewer(mesh: m, layout: layout, meshVersion: cache.version, preset: .iso, presetToken: editor.modelFitToken,
                                showFrets: false, showDimensions: false, picks: $editor.modelPicks, fit: (m.boundsMin, m.boundsMax),
                                marks: marks(shape, x: x, span: bridge.span), flipped: back, dress: look.body)
                } else {
                    Color.clear
                }
            }
            .onAppear { cache.update(input) }
            .onChange(of: input) { cache.update($0) }
            .overlay(alignment: .topTrailing) {
                HStack(spacing: 4) {
                    LatchButton(title: "FRONT", on: !back, height: 22) { back = false }.frame(width: 60)
                    LatchButton(title: "BACK", on: back, height: 22) { back = true }.frame(width: 60)
                }
                .padding(12)
            }
            .overlay(alignment: .bottomLeading) { BodyWarnings(lines: cache.warnings).padding(12) }
        }
    }
}

extension Body3DView {
    /// The saddle line on the top, or nothing underneath, plus where the carve on the face in view ends.
    func marks(_ shape: BodyShape, x: Double, span: Double) -> [(SIMD3<Double>, SIMD3<Double>)] {
        let side = BodyTrace.bassSign(trebleOnPlusY: store.markers.strings.trebleOnPlusY)
        let z = back ? -shape.thickness - 0.3 : 0.3
        var out: [(SIMD3<Double>, SIMD3<Double>)] = back ? [] : [(SIMD3(x, -span / 2, z), SIMD3(x, span / 2, z))]
        let fields = shape.carveFields(board: store.layout, fit: project.pocket.fit, outline: BodyGeometry.counterClockwise(shape.outline()), bassSide: side)
        if !back, let f = fields.top { out.append((SIMD3(f.line.0.x, f.line.0.y, z), SIMD3(f.line.1.x, f.line.1.y, z))) }
        if !back, let line = fields.access?.boundary() {
            for (a, b) in zip(line, line.dropFirst()) { out.append((SIMD3(a.x, a.y, z), SIMD3(b.x, b.y, z))) }
        }
        if back, let line = fields.back?.boundary() {
            // Dashed, so it reads as a guide rather than an edge.
            for i in stride(from: 0, to: line.count - 1, by: 2) {
                out.append((SIMD3(line[i].x, line[i].y, z), SIMD3(line[i + 1].x, line[i + 1].y, z)))
            }
        }
        return out
    }
}

struct BodyWarnings: View {
    let lines: [String]
    var body: some View {
        if !lines.isEmpty {
            VStack(alignment: .leading, spacing: 4) { ForEach(lines, id: \.self) { Text($0) } }
                .font(Theme.heading(11.5)).foregroundStyle(Theme.amber)
                .padding(.horizontal, 10).padding(.vertical, 6)
                .background(RoundedRectangle(cornerRadius: 6).fill(Theme.obsidian.opacity(0.85)))
                .allowsHitTesting(false)
        }
    }
}

// MARK: - Status

struct BodyStatus: View {
    @EnvironmentObject var project: ProjectController

    var body: some View {
        HStack(spacing: 10) {
            if let s = project.body.shape {
                LedDot(on: true, color: Theme.ok)
                Text(s.name.uppercased()).font(Theme.caption(10.5)).tracking(1).foregroundStyle(Theme.text.opacity(0.85))
                let b = s.bounds
                LedReadout(text: String(format: "%.0f × %.0f mm", b.max.y - b.min.y, b.max.x - b.min.x), color: Theme.haze)
                    .help("Width × length")
            } else {
                LedDot(on: true, color: Theme.steel)
                Text("NO BODY").font(Theme.caption(10.5)).tracking(1).foregroundStyle(Theme.dim)
            }
        }
    }
}

// MARK: - Panel

struct BodyPanel: View {
    @EnvironmentObject var store: ModelStore
    @EnvironmentObject var project: ProjectController
    @ObservedObject var editor: BodyEditor
    @ObservedObject var library: BodyLibraryStore

    private var layout: FretboardLayout { store.layout }
    private var boardWidth: Double { store.params.lastFretWidth }
    /// Where the photo's last fret goes: the board's, plus however far the body has been slid to its join fret.
    private var photoX: Double { layout.xLastFret + editor.photoSlide }
    private var bassSide: Double { BodyTrace.bassSign(trebleOnPlusY: store.markers.strings.trebleOnPlusY) }
    private var pocketLength: Double { NeckPocketToolpath.length(board: layout, neck: project.neck, project.pocket, body: project.body.shape) }

    private var placement: Result<BodyTrace.Placement, Error>? {
        guard let r = editor.reference() else { return nil }
        return Result { try BodyTrace.placement(r, boardWidth: boardWidth, xLastFret: photoX, bassSide: bassSide, mmPerPixel: editor.knownScale) }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                photoSection
                if editor.photo != nil { referenceSection; traceSection }
                shapeSection
                if project.body.shape != nil { BodyFeatureSections(editor: editor) }
                librarySection
            }
            .padding(14)
        }
        .gmCard()
    }

    // MARK: Photo

    private var photoSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionLabel("Photo")
            Text("Photograph the body from straight above with the neck or fretboard on it. The picture is scaled from the board's width at the last fret (\(fmt(boardWidth)) mm, from the Fretboard Designer). If the neck in the photo is a different width, press MEASURE and set the scale from a distance you know. Photos are kept for this session only, never saved.")
                .font(.system(size: 10.5)).foregroundStyle(Theme.dim).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 6) {
                LatchButton(title: "IMPORT PHOTO…", on: false, height: 24) { editor.importPhoto() }
                if editor.photo != nil {
                    LatchButton(title: "CLEAR", on: false, tint: Theme.danger, height: 24) { editor.clearPhoto() }.frame(width: 64)
                }
            }
            LampCheck(text: "Remove background",
                      on: $editor.removeBackground,
                      detail: BodyEditor.canRemoveBackground ? "Cuts the guitar out on flat green, on this Mac." : "Needs macOS 14 or later.")
                .disabled(!BodyEditor.canRemoveBackground)
                .help("Takes the background and its shadows out of imported photos. Turn it off if it picks the wrong thing. PDF plans are left as they are.")
            HStack(spacing: 6) {
                if editor.photo != nil {
                    LatchButton(title: "RESTART TRACE", on: false, tint: Theme.gold, height: 22) { editor.restartTrace() }
                        .help("Keep the photo but undo the levelling, reference clicks and trace, and start again from step 1.")
                }
                if editor.photo != nil || project.body.shape != nil {
                    LatchButton(title: "RESET ALL", on: false, tint: Theme.danger, height: 22) { editor.resetAll() }
                        .help("Clear the photo and the body shape and start from nothing. UNDO RESET brings the shape back.")
                }
                if editor.resetShape != nil && project.body.shape == nil {
                    LatchButton(title: "UNDO RESET", on: false, height: 22) { editor.undoReset() }
                }
            }
            if let ph = editor.photo {
                HStack {
                    Text(ph.name).font(Theme.heading(11)).foregroundStyle(Theme.text.opacity(0.85)).lineLimit(1).truncationMode(.middle)
                    Spacer()
                    LedReadout(text: "\(ph.width)×\(ph.height) px", color: Theme.haze, size: 10)
                }
                alignSection
            }
        }
    }

    private var alignSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionLabel("Align")
            Text("Step 1: click a string at the bridge end, then further along it toward the neck. The photo turns so the strings run straight across with the neck to the right.")
                .font(.system(size: 10.5)).foregroundStyle(Theme.dim).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 6) {
                LatchButton(title: editor.levelling ? "CANCEL" : "LEVEL FROM A STRING", on: editor.levelling, tint: Theme.gold, height: 24) {
                    editor.levelling ? editor.cancelLevelling() : editor.startLevelling()
                }
                LatchButton(title: "GRID", on: editor.showGrid, height: 24) { editor.showGrid.toggle() }.frame(width: 56)
            }
            if editor.levelling {
                Text(editor.levelPoints.isEmpty ? "Click a string at the bridge end." : "Now click the same string toward the neck or head.")
                    .font(Theme.heading(11)).foregroundStyle(Theme.amber)
            }
            HStack(spacing: 4) {
                LatchButton(title: "↺90", on: false, height: 22) { editor.rotate(by: -90) }
                LatchButton(title: "−1°", on: false, height: 22) { editor.rotate(by: -1) }
                LatchButton(title: "−0.1", on: false, height: 22) { editor.rotate(by: -0.1) }
                LedReadout(text: String(format: "%+.2f°", editor.rotation), size: 10.5).frame(minWidth: 62)
                LatchButton(title: "+0.1", on: false, height: 22) { editor.rotate(by: 0.1) }
                LatchButton(title: "+1°", on: false, height: 22) { editor.rotate(by: 1) }
                LatchButton(title: "↻90", on: false, height: 22) { editor.rotate(by: 90) }
            }
            .help("Turn the photo clockwise (+) or anticlockwise (−). Keys over the photo: [ and ] by 0.1°, with Shift by 1°.")
            HStack(spacing: 6) {
                LatchButton(title: "FLIP 180°", on: false, height: 22) { editor.rotate(by: 180) }
                LatchButton(title: "RESET ROTATION", on: false, height: 22) { editor.setRotation(0) }
            }
        }
    }

    // MARK: Reference

    private func stepTitle(_ s: BodyEditor.Step) -> String {
        switch s {
        case .level: "1 · LEVEL STRING"
        case .bass: "2 · BASS EDGE"
        case .treble: "3 · TREBLE EDGE"
        case .centre: "4 · CENTRE LINE"
        case .seed: "5 · BODY"
        }
    }

    static func prompt(_ s: BodyEditor.Step) -> String {
        switch s {
        case .level: "Click a string at the bridge end, then the same string toward the neck."
        case .bass: "Click the bass edge of the board at the last fret."
        case .treble: "Click the treble edge of the board at the last fret."
        case .centre: "Click a point on the centre line well away from the board edges, such as the bridge's middle."
        case .seed: "Click inside the body (on its paint or wood) to select it. With edges from the background, a click on the background works too."
        }
    }

    private var referenceSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionLabel("Reference")
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 6), GridItem(.flexible(), spacing: 6)], spacing: 6) {
                ForEach(BodyEditor.Step.allCases, id: \.self) { s in
                    Button { editor.choose(s) } label: {
                        HStack(spacing: 6) {
                            LedDot(on: editor.value(of: s), color: Theme.ok, size: 6)
                            Text(stepTitle(s)).font(Theme.caption(10)).tracking(0.8).lineLimit(1)
                            Spacer(minLength: 0)
                        }
                        .padding(.horizontal, 8)
                        .frame(height: 24)
                        .foregroundStyle(editor.step == s ? Theme.obsidian : Theme.text.opacity(0.85))
                        .background(LampFace(on: editor.step == s, tint: Theme.gold))
                    }
                    .buttonStyle(.plain)
                    .help(Self.prompt(s) + (editor.value(of: s) ? " (click to redo)" : ""))
                }
            }
            Text(editor.promptText).font(Theme.heading(11)).foregroundStyle(Theme.amber)
                .fixedSize(horizontal: false, vertical: true)
            switch placement {
            case .success(let pl):
                HStack {
                    FieldCaption("Scale")
                    Spacer()
                    LedReadout(text: String(format: "%.4f mm/px", pl.mmPerPixel), color: Theme.haze, size: 10.5)
                }
                HStack(spacing: 8) {
                    FieldCaption(editor.knownScale == nil ? "From the board width" : "From a known distance")
                    Spacer()
                    if editor.knownScale != nil {
                        LatchButton(title: "USE BOARD WIDTH", on: false, height: 20) { scaleFromBoard(pl) }.frame(width: 120)
                            .help("Go back to scaling the photo from the board's width at the last fret. The outline traced from it is scaled too.")
                    }
                }
                if editor.knownScale != nil, let r = editor.reference() {
                    HStack {
                        FieldCaption("Neck in the photo")
                        Spacer()
                        LedReadout(text: String(format: "%.1f mm at last fret", pl.boardWidth(r)), color: Theme.haze, size: 10.5)
                    }
                    .help("How wide the photographed board is at the last fret at this scale. It can differ from the board you are designing.")
                }
                if let ph = editor.photo {
                    HStack {
                        FieldCaption("Picture covers")
                        Spacer()
                        LedReadout(text: String(format: "%.0f × %.0f mm", Double(ph.width) * pl.mmPerPixel, Double(ph.height) * pl.mmPerPixel),
                                   color: Theme.haze, size: 10.5)
                    }
                }
            case .failure(let e):
                Text((e as? BodyTrace.TraceError)?.description ?? e.localizedDescription)
                    .font(.system(size: 10.5)).foregroundStyle(Theme.danger)
            case nil:
                EmptyView()
            }
        }
    }

    private func scaleFromBoard(_ now: BodyTrace.Placement) {
        guard let r = editor.reference(),
              let pl = try? BodyTrace.placement(r, boardWidth: boardWidth, xLastFret: photoX, bassSide: bassSide) else { return }
        editor.setPhotoScale(nil, old: now.mmPerPixel, new: pl.mmPerPixel, xLastFret: photoX)
    }

    // MARK: Trace

    private var traceSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionLabel("Trace")
            HStack(spacing: 6) {
                FieldCaption("Edges from")
                Spacer()
                if editor.hasCutout {
                    LatchButton(title: "CUTOUT", on: editor.usingCutout, height: 22) { editor.traceCutout = true }
                        .help("Trace the guitar as cut out from the background: click it to select it, no tolerance needed.")
                }
                LatchButton(title: "BODY", on: !editor.usingCutout && editor.edgeSource == .body, height: 22) { editor.edgeSource = .body; editor.traceCutout = false }
                    .help("Grow out from the body click over colours like it. Best on a plain body.")
                LatchButton(title: "BACKGROUND", on: !editor.usingCutout && editor.edgeSource == .background, height: 22) { editor.edgeSource = .background; editor.traceCutout = false }
                    .help("Take away the background, found from the picture's border, and keep what it surrounds. Best when the background is plain and the body is not (a burst, a figured top, a pickguard).")
            }
            if !editor.usingCutout { HStack(spacing: 8) {
                FieldCaption("Tolerance")
                LevelSlider(value: $editor.tolerance, range: 0.02...0.5)
                SliderValueBox(value: $editor.tolerance, range: 0.02...0.5, decimals: 0, unit: "%", scale: 100)
            }
            .help(editor.edgeSource == .body
                  ? "How far a colour may be from the clicked one and still count as body. Raise it if the selection stops short; lower it if it spills onto the background."
                  : "How far a colour may be from the background's and still count as background. Raise it if shadow or paper texture is taken as body; lower it if the selection eats into a pale body.")
            }
            LampStepper(title: "Control points", value: $editor.controlPoints, range: 8...200)
            HStack(spacing: 8) {
                BigLampButton(title: "TRACE", systemImage: "scribble.variable", enabled: canTrace) { trace() }
                if editor.busy { ProgressView().controlSize(.small) }
            }
            if let m = editor.message {
                Text(m).font(.system(size: 10.5)).foregroundStyle(Theme.warn).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var canTrace: Bool {
        if case .success = placement, editor.mask != nil, !editor.busy { return true }
        return false
    }

    private func trace() {
        guard case .success(let pl) = placement, let mask = editor.mask, let ph = editor.photo else { return }
        let w = ph.width, h = ph.height, n = editor.controlPoints
        let half = (editor.reference().map(pl.boardWidth) ?? boardWidth) / 2   // the neck in the photo, to cut it off the outline
        editor.busy = true
        Task {
            let result = await Task.detached(priority: .userInitiated) { () -> Result<[BP], Error> in
                Result { try BodyTrace.outline(mask: mask, width: w, height: h, placement: pl, neckHalfWidth: half, controlPoints: n) }
            }.value
            editor.busy = false
            switch result {
            case .failure(let e):
                editor.message = (e as? BodyTrace.TraceError)?.description ?? e.localizedDescription
            case .success(let pts):
                guard pts.count >= 3 else { editor.message = BodyTrace.TraceError.noOutline.description; return }
                if let cur = project.body.shape, cur.id == editor.tracedID {
                    editor.pushUndo(cur)
                    project.body.shape?.points = pts
                } else {
                    let s = BodyShape(name: library.nextFreeName(), points: pts)
                    editor.tracedID = s.id
                    project.body.shape = s; editor.resetShape = nil
                }
                editor.message = nil
                editor.selected = nil
                editor.mode = .outline
                editor.resetView()
            }
        }
    }

    // MARK: Shape

    private func binding<T>(_ kp: WritableKeyPath<BodyShape, T>, _ fallback: T) -> Binding<T> {
        Binding(get: { project.body.shape?[keyPath: kp] ?? fallback },
                set: { project.body.shape?[keyPath: kp] = $0 })
    }

    private var shapeSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionLabel("Shape")
            if let shape = project.body.shape {
                BodyTextRow(title: "Name", text: binding(\.name, ""))
                BodyTextRow(title: "Inspired by", text: binding(\.inspiredBy, ""), placeholder: "e.g. Explorer")
                NumberField(title: "Thickness", value: binding(\.thickness, 45))
                let b = shape.bounds
                HStack {
                    FieldCaption("Width × length")
                    Spacer()
                    LedReadout(text: String(format: "%.1f × %.1f mm", b.max.y - b.min.y, b.max.x - b.min.x), color: Theme.haze, size: 10.5)
                }
                HStack {
                    FieldCaption("Points")
                    Spacer()
                    LedReadout(text: "\(shape.points.count)", color: Theme.haze, size: 10.5)
                }
                neckEdgeRows(shape)
                HStack(spacing: 6) {
                    LatchButton(title: "UNDO", on: false, height: 22) { editor.undo() }.disabled(!editor.canUndo)
                        .opacity(editor.canUndo ? 1 : 0.45)
                    LatchButton(title: "SELECT BOX", on: editor.boxMode, height: 22) { editor.boxMode.toggle() }
                    LatchButton(title: editor.selection.count > 1 ? "DELETE \(editor.selection.count) POINTS" : "DELETE POINT",
                                on: false, tint: Theme.danger, height: 22) {
                        editor.deletePoints(editor.selection)
                    }
                    .disabled(editor.selection.isEmpty).opacity(editor.selection.isEmpty ? 0.45 : 1)
                }
                Text("Shift-drag a box round points to pick several, or turn on SELECT BOX and drag (⇧-click adds or removes one, ⌘A picks all), then press Delete. Drag any picked point to move them together.")
                    .font(.system(size: 10.5)).foregroundStyle(Theme.dim).fixedSize(horizontal: false, vertical: true)
            } else {
                Text("No body yet. Import a photo and trace it, choose one from the library, or start from a plain outline.")
                    .font(.system(size: 10.5)).foregroundStyle(Theme.dim).fixedSize(horizontal: false, vertical: true)
            }
            LatchButton(title: "START FROM A PLAIN OUTLINE", on: false, tint: Theme.haze, height: 22) { plainOutline() }
                .help("An oval body about 330 × 250 mm on the centre line, its neck end at the pocket's length")
        }
    }

    /// Half the pocket's width where it leaves the body (the board's width there plus the fit), for measuring the edge.
    private func pocketHalfWidth(at x: Double) -> Double { layout.taperHalfWidth(at: x) + project.pocket.fit }

    @ViewBuilder private func neckEdgeRows(_ shape: BodyShape) -> some View {
        if let centre = shape.neckEdgeX, let edge = shape.neckEdge(halfWidth: pocketHalfWidth(at: centre)) {
            let len = pocketLength
            LampStepper(title: "Body joins at fret", value: Binding(get: { project.neck.bodyJoinFret }, set: { project.setBodyJoinFret($0) }),
                        range: 2...max(2, store.params.fretCount))
                .help("Slides the body and its photo along the neck so the body's edge is at this fret. The strings, saddle line and pickups stay with the neck. The same setting as in the Neck Designer.")
            if let x = shape.joinX(board: layout, fit: project.pocket.fit), abs(x - layout.fretX(project.neck.bodyJoinFret)) > 0.3 {
                HStack(spacing: 8) {
                    Text(String(format: "The body's edge is at fret %.1f now.", layout.fret(at: x)))
                        .font(.system(size: 10.5)).foregroundStyle(Theme.dim)
                    Spacer(minLength: 0)
                    LatchButton(title: "MOVE TO FRET \(project.neck.bodyJoinFret)", on: false, height: 20) { project.slideBodyToJoin() }.frame(width: 116)
                }
            }
            let needed = (edge.far * 10).rounded(.up) / 10
            HStack {
                FieldCaption("Body edge across the pocket")
                Spacer()
                LedReadout(text: abs(edge.far - edge.near) < 0.05 ? String(format: "X %.2f mm", edge.far)
                                                                  : String(format: "X %.1f – %.1f mm", edge.near, edge.far),
                           color: Theme.haze, size: 10.5)
            }
            .help(String(format: "Where the body's neck end is, across the pocket's width. On the centre line it is X %.2f mm.", centre))
            NumberField(title: "Pocket length (X0 to open end)",
                        value: Binding(get: { pocketLength },
                                       set: { project.pocket.length = max(0, $0); project.pocket.manualLength = true }))
            HStack(alignment: .top, spacing: 8) {
                Text(project.pocket.manualLength
                     ? "Set by hand (the same setting as the Neck Pocket tab's length)."
                     : NeckPocketToolpath.bodyEdge(board: layout, neck: project.neck, project.pocket, body: project.body.shape) != nil
                     ? String(format: "Automatic: %.1f mm, to the body's edge across the pocket (its furthest point). Type a length to set it by hand.", pocketLength)
                     : String(format: "Automatic: %.1f mm, the flat of the heel. Type a length to set it by hand.", pocketLength))
                    .font(.system(size: 10)).foregroundStyle(Theme.dim).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                if project.pocket.manualLength {
                    LatchButton(title: "AUTO", on: false, height: 20) { project.pocket.manualLength = false }.frame(width: 54)
                }
            }
            if len < edge.far - 0.05 {
                VStack(alignment: .leading, spacing: 6) {
                    Text(String(format: "The pocket stops %.1f mm short of the body's edge (X %.1f mm, the furthest point across its width), so it would be closed there and the neck couldn't go in.",
                                edge.far - len, edge.far))
                        .font(.system(size: 10.5)).foregroundStyle(Theme.warn).fixedSize(horizontal: false, vertical: true)
                    LatchButton(title: "SET POCKET LENGTH TO THE BODY EDGE", on: false, tint: Theme.warn, height: 22) {
                        project.pocket.manualLength = true
                        project.pocket.length = needed
                    }
                    .help("Sets the pocket length to \(fmt(needed)) mm (manual length), so the pocket is open right across the body's edge")
                }
            }
            if edge.far - edge.near > 2 {
                Text(String(format: "The body's edge is uneven across the pocket (%.1f mm between its nearest and furthest points). Tidy the points at the neck end, or delete them, for a straight edge.",
                            edge.far - edge.near))
                    .font(.system(size: 10.5)).foregroundStyle(Theme.dim).fixedSize(horizontal: false, vertical: true)
            }
        } else {
            Text("The outline doesn't cross the centre line, so there's no body edge for the neck.")
                .font(.system(size: 10.5)).foregroundStyle(Theme.warn)
        }
    }

    private func plainOutline() {
        let end = max(0, pocketLength)
        let a = 165.0, b = 138.0, cx = end - a
        let n = 24
        let pts: [BP] = (0..<n).map { i in
            let t = 2 * Double.pi * Double(i) / Double(n)
            let s = sin(t), c = cos(t)
            // A slight waist in the middle and a slightly fuller lower bout.
            let waist = 1 - 0.1 * pow(abs(s), 6) * (1 - c * c)
            let lower = c < 0 ? 1.0 : 0.94 + 0.06 * (1 - c)
            return BP(cx + a * c, b * s * waist * lower)
        }
        if let cur = project.body.shape { editor.pushUndo(cur) }
        let s = BodyShape(name: library.nextFreeName(), points: pts)
        editor.tracedID = nil
        project.body.shape = s; editor.resetShape = nil
        editor.selected = nil
        editor.mode = .outline
        editor.resetView()
    }

    // MARK: Library

    private var librarySection: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionLabel("Library")
            Menu {
                if library.shapes.isEmpty { Text("The library is empty") }
                ForEach(library.shapes) { s in
                    Button(s.displayName) { choose(s) }
                }
            } label: {
                Text(library.shapes.isEmpty ? "LIBRARY IS EMPTY" : "CHOOSE FROM LIBRARY (\(library.shapes.count))")
                    .font(Theme.caption(10.5)).tracking(0.8)
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.visible)
            .padding(.horizontal, 8)
            .frame(maxWidth: .infinity, minHeight: 24)
            .background(LampFace(on: false, tint: Theme.gold))
            .disabled(library.shapes.isEmpty)
            if let shape = project.body.shape {
                let inLib = library.contains(shape.id)
                HStack(spacing: 6) {
                    LatchButton(title: inLib ? "UPDATE IN LIBRARY" : "SAVE TO LIBRARY", on: false, height: 22) { library.addOrReplace(shape) }
                        .help(inLib ? "Replace the library's copy of \(shape.name) with this one" : "Add \(shape.displayName) to the library")
                    LatchButton(title: "SAVE AS NEW", on: false, height: 22) { saveAsNew(shape) }
                        .help("Add a copy to the library under the next free GM name")
                }
                if inLib {
                    LatchButton(title: "DELETE FROM LIBRARY", on: false, tint: Theme.danger, height: 22) { deleteFromLibrary(shape) }
                }
            }
            Text("The library keeps the outline with its pickups, controls and carves (\(library.url.path.replacingOccurrences(of: NSHomeDirectory(), with: "~"))).")
                .font(.system(size: 10)).foregroundStyle(Theme.dim).fixedSize(horizontal: false, vertical: true)
            if let e = library.lastError {
                Text(e).font(.system(size: 10.5)).foregroundStyle(Theme.danger)
            }
        }
    }

    private func choose(_ s: BodyShape) {
        if let cur = project.body.shape { editor.pushUndo(cur) }
        project.body.shape = s; editor.resetShape = nil
        editor.tracedID = nil
        editor.selected = nil
        editor.mode = .outline
        editor.resetView()
    }

    private func saveAsNew(_ shape: BodyShape) {
        var s = shape
        s.id = UUID()
        if library.shapes.contains(where: { $0.name.caseInsensitiveCompare(s.name) == .orderedSame }) { s.name = library.nextFreeName() }
        library.addOrReplace(s)
        project.body.shape = s; editor.resetShape = nil
        editor.tracedID = nil
    }

    private func deleteFromLibrary(_ shape: BodyShape) {
        let alert = NSAlert()
        alert.messageText = "Delete \(shape.displayName) from the library?"
        alert.informativeText = "The shape stays in this project. This can't be undone."
        alert.addButton(withTitle: "Delete")
        alert.addButton(withTitle: "Cancel")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        library.delete(shape.id)
    }

    private func fmt(_ v: Double) -> String { String(format: "%.2f", v) }
}

/// Label on the left, text entry on the right, in the panel's style.
struct BodyTextRow: View {
    let title: String
    @Binding var text: String
    var placeholder = ""

    var body: some View {
        HStack(spacing: 8) {
            FieldCaption(title).frame(width: 84, alignment: .leading)
            TextField(placeholder, text: $text)
                .textFieldStyle(.plain)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Theme.amber)
                .padding(.horizontal, 6)
                .padding(.vertical, 3)
                .gmWell()
        }
    }
}

// MARK: - Canvas

struct BodyCanvas: View {
    @EnvironmentObject var store: ModelStore
    @EnvironmentObject var project: ProjectController
    @ObservedObject var editor: BodyEditor
    let showPhoto: Bool

    private var layout: FretboardLayout { store.layout }
    private var bassSide: Double { BodyTrace.bassSign(trebleOnPlusY: store.markers.strings.trebleOnPlusY) }
    private var pocketLength: Double { NeckPocketToolpath.length(board: layout, neck: project.neck, project.pocket, body: project.body.shape) }

    private var photoX: Double { layout.xLastFret + editor.photoSlide }

    private var placement: BodyTrace.Placement? {
        guard let r = editor.reference() else { return nil }
        return try? BodyTrace.placement(r, boardWidth: store.params.lastFretWidth, xLastFret: photoX, bassSide: bassSide, mmPerPixel: editor.knownScale)
    }

    // MARK: Measure

    /// mm per unit of the canvas: 1 on the outline; the photo's scale on the photo, nil while it has none.
    private var canvasScale: Double? { editor.mode == .outline ? 1 : placement?.mmPerPixel ?? editor.knownScale }

    @ViewBuilder private var measureCard: some View {
        if editor.measuring, editor.mode == .outline || (editor.mode == .photo && editor.photo != nil) {
            let pts = editor.measure[editor.mode] ?? []
            VStack(alignment: .leading, spacing: 6) {
                if pts.count == 2 {
                    let d = pts[1] - pts[0]
                    if let s = canvasScale {
                        LedReadout(text: String(format: "%.2f mm", simd_length(d) * s), size: 15)
                        Text(String(format: "Along %.2f mm · across %.2f mm", abs(d.x) * s, abs(d.y) * s))
                            .font(.system(size: 10.5)).foregroundStyle(Theme.dim)
                    } else {
                        LedReadout(text: String(format: "%.1f px (no scale yet)", simd_length(d)), color: Theme.haze, size: 12)
                    }
                    squareRow(pts)
                    Text("Drag either point to adjust it. It snaps level or upright within 10°: hold ⇧ to move it freely.").fixedSize(horizontal: false, vertical: true).font(.system(size: 10.5)).foregroundStyle(Theme.dim)
                    LatchButton(title: "NEW MEASUREMENT", on: false, height: 22) { editor.measure[editor.mode] = nil; editor.measureHot = nil }
                        .help("Clear these two points and place new ones.")
                    NumberField(title: "Real distance", value: $editor.knownLength)
                    LatchButton(title: "SET SCALE FROM THIS", on: canSetScale, tint: Theme.gold, height: 24) { setScale() }
                        .disabled(!canSetScale).opacity(canSetScale ? 1 : 0.45)
                        .help("Scales the photo and the outline traced from it so these two points are this far apart. ⌘Z undoes it.")
                    if canSetScale, let s = canvasScale {
                        Text(String(format: "Changes the size by %+.1f%%.", (editor.knownLength / (simd_length(d) * s) - 1) * 100))
                            .font(.system(size: 10.5)).foregroundStyle(Theme.dim)
                    }
                } else {
                    Text(pts.isEmpty ? "Click the first point." : "Now click the second point.")
                        .font(Theme.heading(12)).foregroundStyle(Theme.amber)
                }
            }
            .padding(12)
            .frame(width: 250, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 8).fill(Theme.obsidian.opacity(0.92)))
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Theme.gold.opacity(0.4), lineWidth: 1))
            .padding(12)
        }
    }

    /// Lit when the measured line is exactly horizontal or vertical, with its angle when it is neither.
    private func squareRow(_ pts: [BP]) -> some View {
        let way = BodyGeometry.squareness(pts[0], pts[1]), d = pts[1] - pts[0]
        return HStack(spacing: 10) {
            ForEach([("HORIZONTAL", BodyGeometry.Squareness.horizontal), ("VERTICAL", .vertical)], id: \.0) { name, w in
                HStack(spacing: 5) {
                    LedDot(on: way == w, color: Theme.ok, size: 7)
                    Text(name).font(Theme.caption(10)).tracking(0.8).foregroundStyle(way == w ? Theme.ok : Theme.dim)
                }
            }
            Spacer(minLength: 0)
            if way == .angled {
                Text(String(format: "%.1f°", atan2(abs(d.y), abs(d.x)) * 180 / .pi)).font(Theme.heading(11)).foregroundStyle(Theme.amber)
                    .help("The line's angle: 0° is horizontal, 90° vertical.")
            }
        }
    }

    private var canSetScale: Bool {
        guard let p = editor.measure[editor.mode], p.count == 2 else { return false }
        return editor.knownLength > 0 && simd_length(p[1] - p[0]) > 0.5
    }

    private func setScale() {
        guard canSetScale, let p = editor.measure[editor.mode] else { return }
        let length = simd_length(p[1] - p[0]), x = photoX
        if editor.mode == .photo {
            let new = editor.knownLength / length
            editor.setPhotoScale(new, old: canvasScale ?? new, new: new, xLastFret: x)
        } else if let pl = placement {
            let new = pl.mmPerPixel * editor.knownLength / length
            editor.setPhotoScale(new, old: pl.mmPerPixel, new: new, xLastFret: x, outlineToo: true)
        } else if let shape = project.body.shape {
            editor.scaleOutline(shape, by: editor.knownLength / length, xLastFret: x)
        }
        NSApp.keyWindow?.makeFirstResponder(nil)
    }

    private func drawMeasure(_ ctx: GraphicsContext, _ pts: [BP], _ xf: CanvasXf, scale: Double?, hot: Int?) {
        let v = pts.map(xf.v)
        if v.count == 2 {
            var line = Path(); line.move(to: v[0]); line.addLine(to: v[1])
            ctx.stroke(line, with: .color(.black.opacity(0.7)), lineWidth: 4)
            let way = BodyGeometry.squareness(pts[0], pts[1])
            // Green when it is square, as the lamps in the card are.
            ctx.stroke(line, with: .color(way == .angled ? Theme.amber : Theme.ok), lineWidth: 1.6)
            let d = simd_length(pts[1] - pts[0])
            let label = ctx.resolve(Text(scale.map { String(format: "%.2f mm", d * $0) } ?? String(format: "%.1f px", d))
                .font(Theme.heading(12.5)).foregroundColor(way == .angled ? Theme.amber : Theme.ok))
            let size = label.measure(in: CGSize(width: 200, height: 40))
            let c = CGPoint(x: (v[0].x + v[1].x) / 2 + size.width / 2 + 14, y: (v[0].y + v[1].y) / 2)
            ctx.fill(Path(roundedRect: CGRect(x: c.x - size.width / 2 - 5, y: c.y - size.height / 2 - 2, width: size.width + 10, height: size.height + 4), cornerRadius: 4),
                     with: .color(Theme.obsidian.opacity(0.88)))
            ctx.draw(label, at: c)
        }
        for (i, q) in v.enumerated() {
            // A ring to take hold of, with a fine cross at the exact point.
            let on = i == hot, r: CGFloat = on ? 13 : 11, arm = r + 6
            let ring = Path(ellipseIn: CGRect(x: q.x - r, y: q.y - r, width: 2 * r, height: 2 * r))
            var cross = Path()
            cross.move(to: CGPoint(x: q.x - arm, y: q.y)); cross.addLine(to: CGPoint(x: q.x + arm, y: q.y))
            cross.move(to: CGPoint(x: q.x, y: q.y - arm)); cross.addLine(to: CGPoint(x: q.x, y: q.y + arm))
            let color = on ? Theme.offwhite : Theme.amber
            ctx.stroke(ring, with: .color(.black.opacity(0.75)), lineWidth: 4)
            ctx.stroke(cross, with: .color(.black.opacity(0.6)), lineWidth: 2.5)
            ctx.stroke(ring, with: .color(color), lineWidth: on ? 2.2 : 1.6)
            ctx.stroke(cross, with: .color(color), lineWidth: 0.9)
        }
    }

    /// Drags while measuring: a point already placed moves, anything else pans.
    private func measureDrag(_ g: DragGesture.Value, xf: CanvasXf) {
        if editor.drag == nil {
            if let i = editor.measurePoint(near: g.startLocation, xf: xf), let p = editor.measure[editor.mode]?[i],
               (editor.measure[editor.mode]?.count ?? 0) == 2 || hypot(g.translation.width, g.translation.height) > 3 {
                // Held where it was taken, so the point doesn't jump to the pointer.
                editor.drag = .measure(i, CGSize(width: xf.v(p).x - g.startLocation.x, height: xf.v(p).y - g.startLocation.y))
                editor.measureHot = i
            } else if hypot(g.translation.width, g.translation.height) > 3 { editor.drag = .pan(g.startLocation) }
        }
        switch editor.drag {
        case .measure(let i, let grab):
            guard g.translation != .zero else { break }
            var p = xf.b(CGPoint(x: g.location.x + grab.width, y: g.location.y + grab.height))
            // Level or upright with the other point when it is nearly so; Shift moves it freely.
            if let pts = editor.measure[editor.mode], pts.count == 2, !NSEvent.modifierFlags.contains(.shift) {
                p = BodyGeometry.snapped(p, to: pts[1 - i])
            }
            editor.measure[editor.mode]?[i] = p
        case .pan(let last):
            editor.pan(by: CGSize(width: g.location.x - last.x, height: g.location.y - last.y))
            editor.drag = .pan(g.location)
        default: break
        }
    }

    var body: some View {
        GeometryReader { geo in
            let size = geo.size
            if editor.mode == .photo, let ph = editor.photo {
                photoCanvas(ph, size: size)
            } else if editor.mode == .model, project.body.shape != nil {
                Body3DView(editor: editor)
            } else {
                outlineCanvas(size: size)
            }
        }
        .background(Theme.track.opacity(0.6))
        .onContinuousHover { phase in
            switch phase {
            case .active(let p):
                editor.hover = p
                if editor.measuring, editor.mode != .model {
                    NSCursor.measureCross.set()
                    let hot = editor.frames[editor.mode].flatMap { editor.measurePoint(near: p, xf: $0.xf) }
                    if hot != editor.measureHot { editor.measureHot = hot }
                }
            case .ended:
                editor.hover = nil
                if editor.measuring { NSCursor.arrow.set(); if editor.drag == nil { editor.measureHot = nil } }
            }
        }
        .overlay(alignment: .top) { prompt }
        .overlay(alignment: .topTrailing) { measureCard }
    }

    @ViewBuilder private var prompt: some View {
        if editor.measuring, editor.mode != .model {
            EmptyView()
        } else if editor.mode == .photo, editor.photo != nil {
            Text(editor.levelling
                 ? (editor.levelPoints.isEmpty ? "LEVEL: click a string at the bridge end (Esc to cancel)." : "LEVEL: now click the same string toward the neck or head.")
                 : editor.promptText)
                .font(Theme.heading(12.5)).foregroundStyle(Theme.amber)
                .padding(.horizontal, 12).padding(.vertical, 6)
                .background(RoundedRectangle(cornerRadius: 6).fill(Theme.obsidian.opacity(0.85)))
                .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Theme.gold.opacity(0.4), lineWidth: 1))
                .padding(10)
                .allowsHitTesting(false)
        } else if project.body.shape == nil {
            Text("No body yet: import a photo, choose from the library, or start from a plain outline.")
                .font(Theme.heading(12)).foregroundStyle(Theme.dim).padding(12).allowsHitTesting(false)
        }
    }

    // MARK: Photo

    private func photoCanvas(_ ph: BodyPhoto, size: CGSize) -> some View {
        let xf = editor.frame(.photo, size: size, content: (BP(0, 0), BP(Double(ph.width), Double(ph.height))))
        let img = Image(decorative: ph.cg, scale: 1)
        let tint = editor.maskImage.map { Image(decorative: $0, scale: 1) }
        let refs = (editor.bass, editor.treble, editor.centre, editor.seed)
        let showGrid = editor.showGrid
        let levels = editor.levelling ? editor.levelPoints : []
        let ruler = editor.measuring ? editor.measure[.photo] ?? [] : [], rulerScale = canvasScale, hot = editor.measureHot
        return Canvas { ctx, _ in
            let r0 = xf.v(BP(0, 0)), r1 = xf.v(BP(Double(ph.width), Double(ph.height)))
            let rect = CGRect(x: r0.x, y: r0.y, width: r1.x - r0.x, height: r1.y - r0.y)
            ctx.draw(img, in: rect)
            if let tint { ctx.draw(tint, in: rect) }
            let (bass, treble, centre, seed) = refs
            if let bass, let treble {
                var p = Path(); p.move(to: xf.v(bass)); p.addLine(to: xf.v(treble))
                ctx.stroke(p, with: .color(Theme.gold), style: StrokeStyle(lineWidth: 1.5))
                if let centre {
                    let mid = (bass + treble) / 2
                    let d = centre - mid
                    var c = Path(); c.move(to: xf.v(mid - d * 0.6)); c.addLine(to: xf.v(centre + d * 0.3))
                    ctx.stroke(c, with: .color(Theme.haze), style: StrokeStyle(lineWidth: 1.2, dash: [7, 5]))
                }
            }
            func marker(_ p: BP?, _ label: String, _ color: Color) {
                guard let p else { return }
                let q = xf.v(p)
                let r: CGFloat = 6
                ctx.stroke(Path(ellipseIn: CGRect(x: q.x - r, y: q.y - r, width: 2 * r, height: 2 * r)), with: .color(.black.opacity(0.8)), lineWidth: 3.5)
                ctx.stroke(Path(ellipseIn: CGRect(x: q.x - r, y: q.y - r, width: 2 * r, height: 2 * r)), with: .color(color), lineWidth: 2)
                var cross = Path()
                cross.move(to: CGPoint(x: q.x - 2, y: q.y)); cross.addLine(to: CGPoint(x: q.x + 2, y: q.y))
                cross.move(to: CGPoint(x: q.x, y: q.y - 2)); cross.addLine(to: CGPoint(x: q.x, y: q.y + 2))
                ctx.stroke(cross, with: .color(color), lineWidth: 1)
                ctx.draw(Text(label).font(Theme.caption(11)).foregroundColor(color), at: CGPoint(x: q.x + 10, y: q.y - 10), anchor: .bottomLeading)
            }
            marker(bass, "BASS", Theme.gold)
            marker(treble, "TREBLE", Theme.gold)
            marker(centre, "CENTRE", Theme.haze)
            marker(seed.map { BP(Double($0.x), Double($0.y)) }, "BODY", Theme.ok)
            if showGrid {
                var g = Path()
                let step: CGFloat = 40
                var x = size.width.truncatingRemainder(dividingBy: step) / 2
                while x < size.width { g.move(to: CGPoint(x: x, y: 0)); g.addLine(to: CGPoint(x: x, y: size.height)); x += step }
                var y = size.height.truncatingRemainder(dividingBy: step) / 2
                while y < size.height { g.move(to: CGPoint(x: 0, y: y)); g.addLine(to: CGPoint(x: size.width, y: y)); y += step }
                ctx.stroke(g, with: .color(Theme.haze.opacity(0.35)), lineWidth: 0.7)
            }
            if !levels.isEmpty {
                for (i, p) in levels.enumerated() { marker(p, i == 0 ? "BRIDGE END" : "NECK END", Theme.amber) }
            }
            drawMeasure(ctx, ruler, xf, scale: rulerScale, hot: hot)
        }
        .contentShape(Rectangle())
        .onContinuousHover { phase in
            if editor.measuring { return }   // the canvas shows the measuring crosshair
            // Every click on the picture places a point, so over it the pointer is a sight.
            if case .active(let q) = phase, CGRect(origin: xf.v(BP(0, 0)), size: CGSize(width: Double(ph.width) * xf.scale, height: Double(ph.height) * xf.scale)).contains(q) {
                NSCursor.redDot.set()
            } else {
                NSCursor.arrow.set()
            }
        }
        .gesture(DragGesture(minimumDistance: 0)
            .onChanged { g in
                if editor.drag == nil { NSApp.keyWindow?.makeFirstResponder(nil) }
                if editor.measuring { measureDrag(g, xf: xf); return }
                let moved = hypot(g.translation.width, g.translation.height) > 3
                if case .pan(let last) = editor.drag {
                    editor.pan(by: CGSize(width: g.location.x - last.x, height: g.location.y - last.y))
                    editor.drag = .pan(g.location)
                } else if moved {
                    editor.pan(by: g.translation)
                    editor.drag = .pan(g.location)
                }
            }
            .onEnded { g in
                if editor.drag == nil {
                    if editor.measuring { editor.addMeasurePoint(xf.b(g.location)) } else { editor.click(xf.b(g.location)) }
                }
                editor.drag = nil
            })
    }

    // MARK: Outline

    private func contentBounds(_ outline: [BP]) -> (min: BP, max: BP) {
        if let b = editor.fitBounds { return b }
        var lo = BP(0, -layout.outlineHalfWidth(at: 0)), hi = BP(layout.xNut, layout.outlineHalfWidth(at: layout.xNut))
        if !outline.isEmpty {
            let b = Geometry2D.bounds([outline])
            lo = simd_min(lo, b.min); hi = simd_max(hi, b.max)
        } else {
            lo = simd_min(lo, BP(-360, -140)); hi = simd_max(hi, BP(hi.x, 140))
        }
        let box = (min: lo, max: hi)
        DispatchQueue.main.async { if editor.fitBounds == nil { editor.fitBounds = box } }
        return box
    }

    private func boardRing() -> [BP] {
        let L = layout
        let n = 60
        var top: [BP] = []
        for i in 0...n {
            let x = L.xNut * Double(i) / Double(n)
            top.append(BP(x, L.outlineHalfWidth(at: x)))
        }
        return top + top.reversed().map { BP($0.x, -$0.y) }
    }

    private func outlineCanvas(size: CGSize) -> some View {
        let shape = project.body.shape
        let outline = shape.map { editor.outline($0.points) } ?? []
        let xf = editor.frame(.outline, size: size, content: contentBounds(outline))
        let showNeck = project.body.showNeck
        let board = showNeck ? boardRing() : []
        let len = pocketLength
        let pocket = showNeck ? NeckPocketToolpath.wall(layout, offset: project.pocket.fit, to: len).map { BP(min($0.x, len), $0.y) } : []
        let xLast = layout.xLastFret, halfLast = layout.outlineHalfWidth(at: layout.xLastFret)
        let underlay: (Image, CGAffineTransform)? = {
            guard showPhoto, let ph = editor.photo, let pl = placement else { return nil }
            return (Image(decorative: ph.clear ?? ph.cg, scale: 1), photoTransform(pl, xf))
        }()
        let pts = shape?.points ?? []
        let picked = editor.selection
        let box = editor.box
        let lines = shape?.planLines(board: layout, fit: project.pocket.fit, bassSide: bassSide) ?? []
        let pocketRegion = showNeck ? shape.map { NeckPocketToolpath.region(board: layout, neck: project.neck, project.pocket, body: $0) } ?? [] : []
        let routs = shape?.routs(board: layout, outline: BodyGeometry.counterClockwise(outline), pocket: pocketRegion,
                                 fit: project.pocket.fit, bassSide: bassSide).kept ?? []
        let routable = Set(routs.map { "PICKUP_\($0.pickup.slot.rawValue.uppercased())" })
        let controls = shape?.controlPlan(outline: BodyGeometry.counterClockwise(outline),
                                          blocked: routs.map(\.ring) + (pocketRegion.count > 2 ? [pocketRegion] : [])) ?? ControlPlan()
        let cavityGrips: [(at: BP, own: Bool)] = shape.map { s in
            controls.cavities.flatMap { c in editor.handles(c, s).map { (at: $0, own: c.shape != nil) } }
        } ?? []
        let marker = shape.map { $0.bridge ?? BridgeMarker() }
        let scale = layout.params.scaleLength
        let saddleX = marker?.x(layout) ?? 0
        let pickups = shape?.pickups ?? []
        let carveDepth = shape?.forearm?.depth ?? 0, bellyDepth = shape?.belly?.depth ?? 0
        let bellyGrips = bellyDepth > 0 ? shape?.belly?.grips(outline: outline, bassSide: bassSide) ?? [] : []
        let accessDepth = shape?.access?.depth ?? 0, accessGrips = accessField()?.grips ?? []
        let routLayout = layout
        let edge = shape?.neckEdgeX
        let bass = bassSide
        let ruler = editor.measuring ? editor.measure[.outline] ?? [] : [], hot = editor.measureHot

        return Canvas { ctx, sz in
            if let (img, t) = underlay, let ph = editor.photo {
                var c = ctx
                c.opacity = 0.35
                c.concatenate(t)
                c.draw(img, in: CGRect(x: 0, y: 0, width: ph.width, height: ph.height))
            }
            // Centre line and origin
            if showNeck {
                var cl = Path()
                cl.move(to: CGPoint(x: 0, y: xf.v(.zero).y)); cl.addLine(to: CGPoint(x: sz.width, y: xf.v(.zero).y))
                ctx.stroke(cl, with: .color(Theme.haze.opacity(0.55)), style: StrokeStyle(lineWidth: 1, dash: [8, 6]))
                let o = xf.v(.zero)
                var x0 = Path()
                x0.move(to: CGPoint(x: o.x, y: o.y - 14)); x0.addLine(to: CGPoint(x: o.x, y: o.y + 14))
                ctx.stroke(x0, with: .color(Theme.haze.opacity(0.8)), lineWidth: 1)
                ctx.draw(Text("X0 Y0").font(Theme.caption(10)).foregroundColor(Theme.haze), at: CGPoint(x: o.x + 4, y: o.y + 6), anchor: .topLeading)
                ctx.draw(Text("BASS").font(Theme.caption(10)).foregroundColor(Theme.dim),
                         at: CGPoint(x: 12, y: bass > 0 ? 12 : sz.height - 12), anchor: bass > 0 ? .topLeading : .bottomLeading)
                ctx.draw(Text("TREBLE").font(Theme.caption(10)).foregroundColor(Theme.dim),
                         at: CGPoint(x: 12, y: bass > 0 ? sz.height - 12 : 12), anchor: bass > 0 ? .bottomLeading : .topLeading)
            }
            // The body
            if outline.count > 2 {
                var p = Path()
                p.addLines(outline.map(xf.v)); p.closeSubpath()
                ctx.fill(p, with: .color(Theme.gold.opacity(0.10)))
                ctx.stroke(p, with: .color(Theme.gold), style: StrokeStyle(lineWidth: 1.8, lineJoin: .round))
            }
            // The board and pocket
            if showNeck {
                var b = Path()
                b.addLines(board.map(xf.v)); b.closeSubpath()
                ctx.fill(b, with: .color(Theme.haze.opacity(0.08)))
                ctx.stroke(b, with: .color(Theme.haze.opacity(0.9)), lineWidth: 1.2)
                var lf = Path()
                lf.move(to: xf.v(BP(xLast, -halfLast))); lf.addLine(to: xf.v(BP(xLast, halfLast)))
                ctx.stroke(lf, with: .color(Theme.haze.opacity(0.7)), style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
                if pocket.count > 2 {
                    var pk = Path()
                    pk.addLines(pocket.map(xf.v)); pk.closeSubpath()
                    ctx.stroke(pk, with: .color(Theme.amber.opacity(0.9)), style: StrokeStyle(lineWidth: 1.2, dash: [5, 3]))
                    let q = xf.v(BP(len, 0))
                    ctx.draw(Text(String(format: "POCKET %.1f", len)).font(Theme.caption(10)).foregroundColor(Theme.amber),
                             at: CGPoint(x: q.x + 6, y: q.y - 18), anchor: .bottomLeading)
                }
                if let edge {
                    let q = xf.v(BP(edge, 0))
                    var d = Path()
                    d.move(to: CGPoint(x: q.x, y: q.y - 6)); d.addLine(to: CGPoint(x: q.x + 6, y: q.y))
                    d.addLine(to: CGPoint(x: q.x, y: q.y + 6)); d.addLine(to: CGPoint(x: q.x - 6, y: q.y)); d.closeSubpath()
                    let off = abs(edge - len) > 0.5
                    ctx.fill(d, with: .color(off ? Theme.warn : Theme.ok))
                    ctx.draw(Text(String(format: "BODY EDGE %.1f", edge)).font(Theme.caption(10)).foregroundColor(off ? Theme.warn : Theme.ok),
                             at: CGPoint(x: q.x - 8, y: q.y + 10), anchor: .topTrailing)
                }
            }
            // Carve edges, pickup routs and the saddle line
            for line in lines where line.points.count > 1 && !line.layer.hasPrefix("CONTROL") && line.layer != "CAVITY_COVER" {
                var path = Path()
                path.addLines(line.points.map(xf.v))
                if line.closed { path.closeSubpath() }
                if line.layer.hasPrefix("PICKUP") {
                    let ok = routable.contains(line.layer)
                    ctx.fill(path, with: .color((ok ? Theme.offwhite : Theme.danger).opacity(0.14)))
                    ctx.stroke(path, with: .color(ok ? Theme.offwhite : Theme.danger), lineWidth: 1.4)
                } else if line.layer == "SADDLE" {
                    ctx.stroke(path, with: .color(Theme.ok), style: StrokeStyle(lineWidth: 3, lineCap: .round))
                } else if line.layer == "FOREARM_CARVE" {
                    ctx.stroke(path, with: .color(Theme.amber), lineWidth: 2)
                    // Square handles to turn it by.
                    for f in Self.turnHandles { squareHandle(ctx, at: xf.v(line.points[0] + (line.points[1] - line.points[0]) * f), Theme.amber) }
                    ctx.draw(Text(String(format: "FOREARM %.1f mm", carveDepth)).font(Theme.caption(9.5)).foregroundColor(Theme.amber),
                             at: xf.v((line.points[0] + line.points[1]) / 2), anchor: .topLeading)
                } else if line.layer == "ACCESS_CARVE" {
                    ctx.stroke(path, with: .color(Theme.amber), lineWidth: 2)
                    // The middle handle's arms, as on a pen tool's curve.
                    let arms = accessGrips.filter { $0.grip == .tailArm || $0.grip == .neckArm }.map { xf.v($0.at) }
                    var bar = Path()
                    bar.addLines(arms)
                    ctx.stroke(bar, with: .color(Theme.offwhite.opacity(0.7)), lineWidth: 1)
                    for q in arms {
                        let dot = Path(ellipseIn: CGRect(x: q.x - 4, y: q.y - 4, width: 8, height: 8))
                        ctx.fill(dot, with: .color(Theme.offwhite))
                        ctx.stroke(dot, with: .color(Theme.obsidian), lineWidth: 1)
                    }
                    if let m = accessGrips.first(where: { $0.grip == .middle })?.at {
                        ctx.draw(Text(String(format: "ACCESS %.1f mm", accessDepth)).font(Theme.caption(9.5)).foregroundColor(Theme.amber),
                                 at: CGPoint(x: xf.v(m).x - 9, y: xf.v(m).y), anchor: .trailing)
                    }
                } else {
                    // Dashed, being on the back. Square handles for its ends and its reach.
                    ctx.stroke(path, with: .color(Theme.haze), style: StrokeStyle(lineWidth: 2, dash: [5, 4]))
                    for g in bellyGrips { squareHandle(ctx, at: xf.v(g.at), Theme.haze) }
                    if let m = bellyGrips.first(where: { $0.grip == .middle })?.at {
                        let q = xf.v(m), inward: CGFloat = xf.v(BP(m.x, 0)).y > q.y ? 1 : -1
                        ctx.draw(Text(String(format: "BELLY %.1f mm (BACK)", bellyDepth)).font(Theme.caption(9.5)).foregroundColor(Theme.haze),
                                 at: CGPoint(x: q.x, y: q.y + 9 * inward), anchor: inward > 0 ? .top : .bottom)
                    }
                }
            }
            if let c = controls.plate {
                let bad = c.problem != nil
                func path(_ r: [BP]) -> Path { var p = Path(); p.addLines(r.map(xf.v)); p.closeSubpath(); return p }
                ctx.fill(path(c.plate.outline), with: .color((bad ? Theme.danger : Theme.offwhite).opacity(0.10)))
                ctx.stroke(path(c.plate.outline), with: .color(bad ? Theme.danger : Theme.offwhite), lineWidth: 1.4)
                ctx.stroke(path(c.plate.cavity), with: .color(bad ? Theme.danger : Theme.haze), style: StrokeStyle(lineWidth: 1.2, dash: [5, 3]))
                for r in c.plate.screwRings { ctx.stroke(path(r), with: .color(bad ? Theme.danger : Theme.offwhite), lineWidth: 1.2) }
                for part in c.plate.parts {
                    for r in part.rings { ctx.stroke(path(r), with: .color(Theme.dim), lineWidth: 1) }
                    if part.kind != .blade { ctx.stroke(path(part.component), with: .color(Theme.dim), style: StrokeStyle(lineWidth: 1, dash: [1.5, 2.5])) }
                }
                squareHandle(ctx, at: xf.v(c.plate.at + c.plate.along * c.plate.length / 2), bad ? Theme.danger : Theme.offwhite)
            }
            // The control cavity, dashed for being on the back, and the holes with the knobs' size round them.
            for c in controls.cavities {
                let color = c.problem == nil ? Theme.haze : Theme.danger
                func ring(_ r: [BP]) -> Path { var p = Path(); p.addLines(r.map(xf.v)); p.closeSubpath(); return p }
                ctx.fill(ring(c.inner), with: .color(color.opacity(0.10)))
                ctx.stroke(ring(c.inner), with: .color(color), style: StrokeStyle(lineWidth: 1.6, dash: [5, 4]))
                ctx.stroke(ring(c.cover), with: .color(color.opacity(0.6)), style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
            }
            for d in controls.drills {
                let color = d.problem == nil ? Theme.offwhite : Theme.danger, q = xf.v(d.control.at)
                let blade = d.control.kind == .blade
                let r = max(1.5, d.control.hole / 2 * xf.scale), knob = max(8, (d.control.kind == .toggle ? 9 : 12.6) * xf.scale)
                func circle(_ r: Double) -> Path { Path(ellipseIn: CGRect(x: q.x - r, y: q.y - r, width: 2 * r, height: 2 * r)) }
                if blade {
                    for ring in d.rings {
                        var p = Path(); p.addLines(ring.map(xf.v)); p.closeSubpath()
                        ctx.fill(p, with: .color(Theme.obsidian))
                        ctx.stroke(p, with: .color(color), lineWidth: 1.4)
                    }
                } else {
                    ctx.stroke(circle(knob), with: .color(color.opacity(0.75)), lineWidth: 1.2)
                    ctx.fill(circle(r), with: .color(Theme.obsidian))
                    ctx.stroke(circle(r), with: .color(color), lineWidth: 1.6)
                }
                let low = blade ? max(8, (d.rings.joined().map { xf.v($0).y }.max() ?? q.y) - q.y) : knob
                ctx.draw(Text((d.control.kind.isSwitch ? d.control.kind.rawValue : d.control.kind.title).uppercased()).font(Theme.caption(9)).foregroundColor(color),
                         at: CGPoint(x: q.x, y: q.y + low + 3), anchor: .top)
            }
            if let marker {
                let top = xf.v(BP(saddleX, marker.span / 2 + 14)), bottom = xf.v(BP(saddleX, -marker.span / 2 - 14))
                var tick = Path()
                tick.move(to: top); tick.addLine(to: bottom)
                ctx.stroke(tick, with: .color(Theme.ok.opacity(0.6)), style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
                let label = marker.setback == 0 ? String(format: "SADDLE · %.0f SCALE", scale)
                    : String(format: "SADDLE · %.0f SCALE %+.1f", scale, marker.setback)
                ctx.draw(Text(label).font(Theme.caption(10)).foregroundColor(Theme.ok),
                         at: CGPoint(x: top.x, y: min(top.y, bottom.y) - 3), anchor: .bottom)
            }
            for p in pickups {
                let c = p.centre(board: routLayout)
                ctx.draw(Text("\(p.slot.rawValue.uppercased())").font(Theme.caption(9)).foregroundColor(Theme.offwhite), at: xf.v(c))
            }
            // What the half circles have to keep clear of.
            if !controls.lugs.isEmpty {
                for d in controls.drills where d.problem == nil {
                    var p = Path(); p.addLines(d.control.component.map(xf.v)); p.closeSubpath()
                    ctx.stroke(p, with: .color(Theme.amber.opacity(0.7)), style: StrokeStyle(lineWidth: 1, dash: [1.5, 2.5]))
                }
            }
            for l in controls.lugs {
                let color = l.problem == nil && controls.cavities[l.cavity].problem == nil ? Theme.haze : Theme.danger, q = xf.v(l.grip)
                if l.problem != nil {
                    var p = Path(); p.addLines(l.circle.map(xf.v)); p.closeSubpath()
                    ctx.stroke(p, with: .color(color), style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
                }
                ctx.fill(Path(ellipseIn: CGRect(x: q.x - 3.5, y: q.y - 3.5, width: 7, height: 7)), with: .color(color))
            }
            for g in cavityGrips {
                let q = xf.v(g.at), dot = Path(ellipseIn: CGRect(x: q.x - 3.5, y: q.y - 3.5, width: 7, height: 7))
                ctx.fill(dot, with: .color(Theme.obsidian))
                ctx.stroke(dot, with: .color(Theme.haze.opacity(g.own ? 1 : 0.7)), lineWidth: 1.4)
            }
            // Control points
            for (i, p) in pts.enumerated() {
                let q = xf.v(p)
                let on = picked.contains(i)
                let r: CGFloat = on ? 5.5 : 4
                let rect = CGRect(x: q.x - r, y: q.y - r, width: 2 * r, height: 2 * r)
                ctx.fill(Path(ellipseIn: rect), with: .color(on ? Theme.amber : Theme.obsidian))
                ctx.stroke(Path(ellipseIn: rect), with: .color(on ? Theme.offwhite : Theme.gold), lineWidth: 1.4)
            }
            if let box {
                ctx.fill(Path(box), with: .color(Theme.amber.opacity(0.10)))
                ctx.stroke(Path(box), with: .color(Theme.amber), style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
            }
            // Over the outline's points, which its ends share the edge with.
            for g in accessGrips where g.grip != .tailArm && g.grip != .neckArm { squareHandle(ctx, at: xf.v(g.at), Theme.amber) }
            drawMeasure(ctx, ruler, xf, scale: 1, hot: hot)
            // Scale bar: 100 mm
            let bar = 100 * xf.scale
            if bar > 20 && bar < sz.width * 0.6 {
                let y = sz.height - 16, x = sz.width - 16 - bar
                var sb = Path()
                sb.move(to: CGPoint(x: x, y: y - 4)); sb.addLine(to: CGPoint(x: x, y: y)); sb.addLine(to: CGPoint(x: x + bar, y: y))
                sb.addLine(to: CGPoint(x: x + bar, y: y - 4))
                ctx.stroke(sb, with: .color(Theme.dim), lineWidth: 1)
                ctx.draw(Text("100 mm").font(Theme.caption(10)).foregroundColor(Theme.dim), at: CGPoint(x: x + bar / 2, y: y - 4), anchor: .bottom)
            }
        }
        .contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance: 0)
            .onChanged { g in
                if editor.measuring {
                    if editor.drag == nil { NSApp.keyWindow?.makeFirstResponder(nil) }
                    measureDrag(g, xf: xf)
                } else {
                    outlineDrag(g, xf: xf)
                }
            }
            .onEnded { g in
                if editor.measuring, editor.drag == nil { editor.addMeasurePoint(xf.b(g.location)) }
                if case .pan = editor.drag, hypot(g.translation.width, g.translation.height) < 3 {
                    editor.selection = []
                    if NSEvent.modifierFlags.isDisjoint(with: [.option, .command]) { addLug(at: g.startLocation, xf: xf) }
                }
                editor.drag = nil
                editor.box = nil
            })
        .simultaneousGesture(SpatialTapGesture(count: 2).onEnded { e in if !editor.measuring { insertPoint(at: e.location, xf: xf) } })
    }

    private func hit(_ q: CGPoint, xf: CanvasXf) -> Int? {
        guard let pts = project.body.shape?.points else { return nil }
        var best: Int?, bd = 9.0
        for (i, p) in pts.enumerated() {
            let v = xf.v(p)
            let d = hypot(v.x - q.x, v.y - q.y)
            if d < bd { bd = d; best = i }
        }
        return best
    }

    private func outlineDrag(_ g: DragGesture.Value, xf: CanvasXf) {
        if editor.drag == nil {
            // Take the keyboard from a text field, so Delete and ⌘Z reach the canvas.
            NSApp.keyWindow?.makeFirstResponder(nil)
            let flags = NSEvent.modifierFlags
            if flags.isDisjoint(with: [.shift, .option]), !editor.boxMode, let d = accessGrab(g.startLocation, xf: xf) {
                editor.drag = d
            } else if let i = hit(g.startLocation, xf: xf), let shape = project.body.shape {
                if flags.contains(.option) {
                    editor.deletePoints(editor.selection.contains(i) ? editor.selection : [i])
                    editor.drag = .ignore
                } else if flags.contains(.shift) {
                    if editor.selection.contains(i) { editor.selection.remove(i) } else { editor.selection.insert(i) }
                    editor.drag = .ignore
                } else if editor.selection.count > 1, editor.selection.contains(i) {
                    editor.pushUndo(shape)
                    var orig: [Int: BP] = [:]
                    for j in editor.selection where shape.points.indices.contains(j) { orig[j] = shape.points[j] }
                    editor.drag = .group(g.startLocation, orig)
                } else {
                    editor.pushUndo(shape)
                    editor.selected = i
                    editor.drag = .point(i)
                }
            } else if flags.isDisjoint(with: [.shift, .option]), !editor.boxMode, let d = plateGrab(g.startLocation, xf: xf) {
                editor.drag = d
            } else if !flags.contains(.shift), !editor.boxMode, let l = lugGrab(g.startLocation, xf: xf) {
                if flags.contains(.option) {
                    if let s = project.body.shape { editor.pushControls(s) }
                    project.body.shape?.removeLug(l.lug.id)
                    editor.drag = .ignore
                } else {
                    editor.drag = .lug(l.lug.id, g.startLocation, l.at, moved: false)
                }
            } else if !flags.contains(.shift), !editor.boxMode, let grab = cavityGrab(g.startLocation, xf: xf) {
                if flags.contains(.option) {
                    removeCavityHandle(grab)
                    editor.drag = .ignore
                } else {
                    editor.drag = .cavity(grab)
                }
            } else if !flags.contains(.shift), !editor.boxMode, control(at: g.startLocation, xf: xf) == nil, let d = carveGrab(g.startLocation, xf: xf) {
                editor.drag = d
            } else if let s = project.body.shape, !flags.contains(.shift), !editor.boxMode, let c = control(at: g.startLocation, xf: xf) {
                editor.pushControls(s)
                editor.drag = .control(c.id, g.startLocation, c.at)
            } else if let s = project.body.shape, !flags.contains(.shift), !editor.boxMode,
                      let p = (s.pickups ?? []).first(where: { Geometry2D.contains($0.ring(board: layout, bassSide: bassSide), xf.b(g.startLocation)) }) {
                editor.drag = .pickup(p.slot, g.startLocation, p.fromSaddle)
            } else if flags.contains(.shift) || editor.boxMode {
                editor.drag = .box(g.startLocation, flags.contains(.shift) ? editor.selection : [])
            } else {
                editor.drag = .pan(g.startLocation)
            }
        }
        switch editor.drag {
        case .point(let i):
            guard let n = project.body.shape?.points.count, i < n else { return }
            project.body.shape?.points[i] = xf.b(g.location)
        case .group(let start, let orig):
            guard let n = project.body.shape?.points.count else { return }
            let d = xf.b(g.location) - xf.b(start)
            for (j, p) in orig where j < n { project.body.shape?.points[j] = p + d }
        case .pickup(let slot, let start, let from):
            // Pickups stay on the centre line, so only the movement along the body counts.
            let d = xf.b(g.location).x - xf.b(start).x
            project.body.shape?[slot]?.fromSaddle = ((from + d) * 10).rounded() / 10
        case .control(let id, let start, let from):
            guard let i = project.body.shape?.controls?.firstIndex(where: { $0.id == id }) else { return }
            let p = from + xf.b(g.location) - xf.b(start)
            project.body.shape?.controls?[i].at = BP((p.x * 10).rounded() / 10, (p.y * 10).rounded() / 10)
        case .plate(let start, let from, let moved):
            guard let s = project.body.shape, s.plate != nil else { return }
            if !moved {
                guard hypot(g.translation.width, g.translation.height) > 2 else { return }
                editor.pushControls(s)
                editor.drag = .plate(start, from, moved: true)
            }
            let p = from + xf.b(g.location) - xf.b(start)
            project.body.shape?.plate?.at = BP((p.x * 10).rounded() / 10, (p.y * 10).rounded() / 10)
        case .plateTurn(let moved):
            guard let s = project.body.shape, let plate = s.plate else { return }
            if !moved {
                guard hypot(g.translation.width, g.translation.height) > 2 else { return }
                editor.pushControls(s)
                editor.drag = .plateTurn(moved: true)
            }
            let v = xf.b(g.location) - plate.at
            guard simd_length(v) > 5 else { return }
            project.body.shape?.plate?.angle = (atan2(v.y, v.x) * 180 / .pi * 2).rounded() / 2
        case .lug(let id, let start, let from, let moved):
            guard let s = project.body.shape else { return }
            if !moved {
                guard hypot(g.translation.width, g.translation.height) > 2 else { return }
                editor.pushControls(s)
                editor.drag = .lug(id, start, from, moved: true)
            }
            project.body.shape?.moveLug(id, near: from + xf.b(g.location) - xf.b(start), controlPlan())
        case .cavity(var grab):
            guard let s = project.body.shape else { return }
            if !grab.moved {
                guard hypot(g.translation.width, g.translation.height) > 2 else { return }
                editor.pushControls(s)
                grab.shape = store(grab.handles, as: grab.shape)
                grab.moved = true
                editor.drag = .cavity(grab)
            }
            guard let n = grab.shape, project.body.shape?.cavityShapes?.indices.contains(n) == true,
                  project.body.shape!.cavityShapes![n].indices.contains(grab.index) else { return }
            project.body.shape!.cavityShapes![n][grab.index] = grab.handles[grab.index] + xf.b(g.location) - xf.b(grab.start)
        case .bevelMove(let start, let from):
            guard let s = project.body.shape, var bevel = s.forearm else { return }
            let to = from + xf.b(g.location) - xf.b(start)
            bevel.hold(at: to, outline: editor.outline(s.points), bassSide: bassSide)
            project.body.shape?.forearm = bevel
        case .bevelTurn(let pivot, let end):
            let v = (xf.b(g.location) - pivot) * end
            let a = atan2(v.y, v.x * bassSide) * 180 / .pi
            project.body.shape?.forearm?.angle = min(Bevel.angles.upperBound, max(Bevel.angles.lowerBound, a.rounded()))
        case .belly(let grip, let start, let from):
            guard let s = project.body.shape, s.belly != nil else { return }
            project.body.shape?.belly = from.dragged(grip, by: xf.b(g.location) - xf.b(start), outline: editor.outline(s.points), bassSide: bassSide)
        case .access(let grip, let start, let from):
            guard project.body.shape?.access != nil else { return }
            project.body.shape?.access = from.dragged(grip, by: xf.b(g.location) - xf.b(start))
        case .box(let start, let before):
            let rect = CGRect(x: min(start.x, g.location.x), y: min(start.y, g.location.y),
                              width: abs(g.location.x - start.x), height: abs(g.location.y - start.y))
            editor.box = rect
            var inside = Set<Int>()
            for (i, p) in (project.body.shape?.points ?? []).enumerated() where rect.contains(xf.v(p)) { inside.insert(i) }
            editor.selection = before.union(inside)
        case .pan(let last):
            editor.pan(by: CGSize(width: g.location.x - last.x, height: g.location.y - last.y))
            editor.drag = .pan(g.location)
        default:
            break
        }
    }

    /// The control plate: the square at its neck end turns it, anywhere else on it moves it.
    private func plateGrab(_ q: CGPoint, xf: CanvasXf) -> BodyEditor.Drag? {
        guard let p = project.body.shape?.plate else { return nil }
        let end = xf.v(p.at + p.along * p.length / 2)
        if hypot(end.x - q.x, end.y - q.y) < 9 { return .plateTurn(moved: false) }
        // A knob or switch of its own that has been put over the plate can still be picked up.
        return Geometry2D.contains(p.outline, xf.b(q)) && control(at: q, xf: xf) == nil ? .plate(q, p.at, moved: false) : nil
    }

    // MARK: The control cavity's handles

    private func controlPlan() -> ControlPlan {
        guard let s = project.body.shape, s.cavity != nil, !(s.controls ?? []).isEmpty else { return ControlPlan() }
        let ring = BodyGeometry.counterClockwise(editor.outline(s.points))
        let pocket = project.body.showNeck ? NeckPocketToolpath.region(board: layout, neck: project.neck, project.pocket, body: s) : []
        let routs = s.routs(board: layout, outline: ring, pocket: pocket, fit: project.pocket.fit, bassSide: bassSide).kept
        return s.controlPlan(outline: ring, blocked: routs.map(\.ring) + (pocket.count > 2 ? [pocket] : []))
    }

    /// A half circle standing in a cavity: its dot, or anywhere on it.
    private func lugGrab(_ q: CGPoint, xf: CanvasXf) -> ControlPlan.Lug? {
        let plan = controlPlan(), p = xf.b(q)
        func far(_ l: ControlPlan.Lug) -> Double { let v = xf.v(l.grip); return hypot(v.x - q.x, v.y - q.y) }
        guard let l = plan.lugs.min(by: { far($0) < far($1) }) else { return nil }
        if let h = cavityGrab(q, xf: xf) {
            let v = xf.v(h.handles[h.index])
            if hypot(v.x - q.x, v.y - q.y) <= far(l) { return nil }
        }
        return far(l) < 8 || (simd_distance(p, l.at) < l.lug.radius && Geometry2D.contains(plan.cavities[l.cavity].wall, p) && control(at: q, xf: xf) == nil) ? l : nil
    }

    /// A click on a cover's edge adds a half circle to the wall there; one nearer the wall itself is for its handles.
    private func addLug(at q: CGPoint, xf: CanvasXf) {
        guard let s = project.body.shape, !editor.boxMode else { return }
        let plan = controlPlan(), p = xf.b(q)
        guard plan.cavities.contains(where: { c in
            let d = Geometry2D.ringDistance(c.cover, p)
            return d * xf.scale < 7 && d < Geometry2D.ringDistance(c.wall, p)
        }) else { return }
        editor.pushControls(s)
        project.body.shape?.addLug(near: p, plan)
    }

    private func cavityGrab(_ q: CGPoint, xf: CanvasXf) -> BodyEditor.CavityGrab? {
        guard let s = project.body.shape else { return nil }
        var best: (d: Double, grab: BodyEditor.CavityGrab)?
        for c in controlPlan().cavities {
            let handles = editor.handles(c, s)
            for (i, h) in handles.enumerated() {
                let v = xf.v(h), d = hypot(v.x - q.x, v.y - q.y)
                if d < 8, d < best?.d ?? .infinity { best = (d, .init(shape: c.shape, handles: handles, index: i, start: q)) }
            }
        }
        return best?.grab
    }

    /// Puts a cavity's handles in the body: over its hand-made shape `n`, or as a new one. Returns which it is.
    @discardableResult private func store(_ handles: [BP], as n: Int?) -> Int {
        project.body.shape?.shapeCavity(handles, as: n) ?? 0
    }

    private func removeCavityHandle(_ grab: BodyEditor.CavityGrab) {
        guard grab.handles.count > 4, let s = project.body.shape else { return }
        editor.pushControls(s)
        var h = grab.handles
        h.remove(at: grab.index)
        store(h, as: grab.shape)
    }

    /// Adds a handle where a cavity's edge was double-clicked. False when no edge is there.
    private func insertCavityHandle(at q: CGPoint, xf: CanvasXf) -> Bool {
        guard let s = project.body.shape else { return false }
        if cavityGrab(q, xf: xf) != nil || lugGrab(q, xf: xf) != nil { return true }
        let p = xf.b(q)
        guard let c = controlPlan().cavities.first(where: { let d = Geometry2D.ringDistance($0.wall, p); return d * xf.scale < 8 && d <= Geometry2D.ringDistance($0.cover, p) }) else { return false }
        var h = editor.handles(c, s)
        h.insert(p, at: min(h.count, BodyGeometry.insertionIndex(h, near: p) + 1))
        editor.pushControls(s)
        store(h, as: c.shape)
        return true
    }

    /// The knob or switch under the pointer.
    private func control(at q: CGPoint, xf: CanvasXf) -> BodyControl? {
        var best: (d: Double, c: BodyControl)?
        for c in project.body.shape?.controls ?? [] {
            // A blade is grabbed anywhere along it.
            let half: Double = c.kind == .blade ? max(c.slotLength, c.screwSpan) / 2 : 0
            let p = xf.b(q), t: Double = min(half, max(-half, simd_dot(p - c.at, c.along)))
            let v = xf.v(c.at + c.along * t), d: Double = hypot(v.x - q.x, v.y - q.y)
            let size: Double = (c.kind == .toggle ? 9 : c.kind == .blade ? 5 : 12.6) * xf.scale
            if d < max(9, size), d < best?.d ?? .infinity { best = (d, c) }
        }
        return best?.c
    }

    private static let turnHandles = [0.15, 0.85]

    private func squareHandle(_ ctx: GraphicsContext, at q: CGPoint, _ color: Color) {
        let box = Path(CGRect(x: q.x - 4.5, y: q.y - 4.5, width: 9, height: 9))
        ctx.fill(box, with: .color(Theme.obsidian))
        ctx.stroke(box, with: .color(color), lineWidth: 1.6)
    }

    /// A drag starting on a carve's line. Handles come before lines, so no carve's line hides another's handles.
    private func carveGrab(_ q: CGPoint, xf: CanvasXf) -> BodyEditor.Drag? {
        let bevel = bevelGrab(q, xf: xf)
        if case .bevelTurn = bevel { return bevel }
        func near(_ grips: [(grip: Carve.Grip, at: BP)]) -> Carve.Grip? {
            grips.map { g in (g.grip, hypot(xf.v(g.at).x - q.x, xf.v(g.at).y - q.y)) }.filter { $0.1 < 10 }.min { $0.1 < $1.1 }?.0
        }
        func on(_ line: [BP]) -> Bool {
            zip(line, line.dropFirst()).contains { Geometry2D.segmentDistance(xf.b(q), $0, $1) * xf.scale < 7 }
        }
        let access = accessField()
        if let access, let grip = near(access.grips) { return .access(grip, q, access) }
        let belly = bellyGrab(q, near: near, on: on)
        if case .belly(let grip, _, _) = belly, grip != .line { return belly }
        if let bevel { return bevel }
        if let access, on(access.boundary()) { return .access(.line, q, access) }
        return belly
    }

    /// The access carve's end handles are on the outline, so they come before a point of it that is no nearer.
    private func accessGrab(_ q: CGPoint, xf: CanvasXf) -> BodyEditor.Drag? {
        guard let f = accessField() else { return nil }
        func far(_ p: BP) -> Double { let v = xf.v(p); return hypot(v.x - q.x, v.y - q.y) }
        guard let g = f.grips.min(by: { far($0.at) < far($1.at) }), far(g.at) < 10 else { return nil }
        if let i = hit(q, xf: xf), let p = project.body.shape?.points[i], far(p) < far(g.at) { return nil }
        return .access(g.grip, q, f)
    }

    private func accessField() -> AccessField? {
        guard let s = project.body.shape, let c = s.access, c.depth > 0 else { return nil }
        let ring = BodyGeometry.counterClockwise(editor.outline(s.points))
        return Cutaway(outline: ring, board: layout, fit: project.pocket.fit, bassSide: bassSide).map { AccessField(c, edge: $0, outline: ring) }
    }

    private func bellyGrab(_ q: CGPoint, near: ([(grip: Carve.Grip, at: BP)]) -> Carve.Grip?, on: ([BP]) -> Bool) -> BodyEditor.Drag? {
        guard let s = project.body.shape, let belly = s.belly, belly.depth > 0 else { return nil }
        let outline = editor.outline(s.points)
        if let grip = near(belly.grips(outline: outline, bassSide: bassSide)) { return .belly(grip, q, belly) }
        return on(CarveField(belly, outline: outline, bassSide: bassSide).boundary()) ? .belly(.line, q, belly) : nil
    }

    /// A drag starting on the forearm line: its square handles turn it, anywhere else on it moves it.
    private func bevelGrab(_ q: CGPoint, xf: CanvasXf) -> BodyEditor.Drag? {
        guard let s = project.body.shape, var bevel = s.forearm else { return nil }
        let outline = editor.outline(s.points)
        guard let f = BevelField(bevel, outline: outline, bassSide: bassSide) else { return nil }
        let (a, b) = f.line, mid = (a + b) / 2
        for (i, h) in Self.turnHandles.enumerated() {
            let v = xf.v(a + (b - a) * h)
            if hypot(v.x - q.x, v.y - q.y) < 10 {
                // Turn about the middle of the line, so it stays where it is.
                bevel.hold(at: mid, outline: outline, bassSide: bassSide)
                project.body.shape?.forearm = bevel
                return .bevelTurn(mid, i == 0 ? -1 : 1)
            }
        }
        guard Geometry2D.segmentDistance(xf.b(q), a, b) * xf.scale < 7,
              let held = bevel.anchor(outline: outline, bassSide: bassSide) else { return nil }
        return .bevelMove(q, held)
    }

    private func insertPoint(at q: CGPoint, xf: CanvasXf) {
        guard let shape = project.body.shape, hit(q, xf: xf) == nil, !insertCavityHandle(at: q, xf: xf) else { return }
        let p = xf.b(q)
        // Only near the curve.
        let ring = editor.outline(shape.points)
        guard ring.count > 2 else { return }
        var bd = Double.infinity
        for i in 0..<ring.count {
            bd = min(bd, Geometry2D.segmentDistance(p, ring[i], ring[(i + 1) % ring.count]))
        }
        guard bd * xf.scale < 12 else { return }
        let i = BodyGeometry.insertionIndex(shape.points, near: p)
        editor.pushUndo(shape)
        project.body.shape?.points.insert(p, at: min(shape.points.count, i + 1))
        editor.selected = min(shape.points.count, i + 1)
    }

    /// Photo pixels -> view points through the placement and the canvas mapping.
    private func photoTransform(_ pl: BodyTrace.Placement, _ xf: CanvasXf) -> CGAffineTransform {
        let L = pl.linear, o = pl.offset, s = xf.scale, sg = xf.sgn
        let c0 = L[0], c1 = L[1]   // columns: body = c0 * px + c1 * py + o
        return CGAffineTransform(a: s * c0.x, b: sg * s * c0.y, c: s * c1.x, d: sg * s * c1.y,
                                 tx: xf.size.width / 2 + (o.x - xf.centre.x) * s,
                                 ty: xf.size.height / 2 + sg * (o.y - xf.centre.y) * s)
    }
}
