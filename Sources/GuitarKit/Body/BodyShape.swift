import Foundation
import simd

// Body shapes: a guitar body's plan outline, placed in the neck's own coordinates so the body, the neck and the
// neck pocket job all line up.
//
// Body coordinates (mm), the same as the neck model and the Neck Pocket job: X0 = the heel end of the fretboard,
// +X toward the headstock (so the body lies mostly at negative X), Y0 = the guitar's centre line (through the truss
// rod), Z0 = the body's top surface. The bass side is the same side of Y as in the neck model.
//
// INTERFACE FILE: the types and signatures here are shared by the engine (GuitarKit) and the app. Change them only
// together with every caller.

/// One body outline in the library or a project.
public struct BodyShape: Codable, Equatable, Sendable, Identifiable {
    public var id = UUID()
    /// Short name, e.g. "GM1", "T-shaped", "S-shaped", "Single cut".
    public var name: String
    /// The kind of guitar it is like, shown as "(Inspired by …)"; empty for none.
    public var inspiredBy: String
    /// Control points of the closed outline, counter-clockwise, in body coordinates (mm). The outline is a smooth
    /// closed curve through them (`outline()`); the user edits these.
    public var points: [SIMD2<Double>]
    /// Body blank thickness for the STL, in mm.
    public var thickness: Double
    // Added after 2.2: optional, so libraries and projects saved before still open.
    /// The pickups routed into the top, at most one per slot.
    public var pickups: [Pickup]?
    /// The forearm bevel (top, bass side) and the belly cut (back, bass side).
    public var forearm: Bevel?
    public var belly: Carve?
    /// The scoop out of the top along the treble cutaway (see `AccessField`).
    public var access: Carve?
    public var bridge: BridgeMarker?
    /// Knobs and switches on the top, and the cavity behind them (nil: only their holes, right through the body).
    public var controls: [BodyControl]?
    public var cavity: ControlCavity?
    /// Cavities shaped by hand: each one's handles, which a smooth closed curve runs through as it does for the outline.
    /// The controls inside one use it; the rest get an automatic one.
    public var cavityShapes: [[SIMD2<Double>]]?
    /// Half circles on the edge of the cavities' covers.
    public var coverLugs: [CoverLug]?
    /// A Telecaster-style control plate on the top, over its own cavity.
    public var plate: ControlPlate?

    public init(name: String, inspiredBy: String = "", points: [SIMD2<Double>], thickness: Double = 45) {
        self.name = name; self.inspiredBy = inspiredBy; self.points = points; self.thickness = thickness
    }

    /// "GM1 (Inspired by Explorer)", or just the name.
    public var displayName: String { inspiredBy.isEmpty ? name : "\(name) (Inspired by \(inspiredBy))" }

    /// The smooth closed outline through `points` (centripetal Catmull-Rom), counter-clockwise, not repeating the
    /// first point. `perSpan` samples between neighbouring control points.
    public func outline(perSpan: Int = 16) -> [SIMD2<Double>] { BodyGeometry.smoothClosed(points, perSpan: perSpan) }

    /// Bounding box of the outline.
    public var bounds: (min: SIMD2<Double>, max: SIMD2<Double>) { Geometry2D.bounds([outline()]) }

    /// Where the outline crosses the centre line on the neck side (largest X with Y = 0): the body edge the neck
    /// enters at. nil if the outline doesn't cross Y = 0.
    public var neckEdgeX: Double? { BodyGeometry.centreLineCrossings(outline()).max() }

    /// The body's neck-end edge across a pocket `halfWidth` either side of the centre line (see `BodyGeometry.edgeAcross`).
    public func neckEdge(halfWidth: Double) -> (near: Double, far: Double)? {
        BodyGeometry.edgeAcross(outline(), halfWidth: halfWidth)
    }

    /// Where the neck leaves the body, for a pocket with `fit` a side: the furthest point of the body's edge across it,
    /// which is where the automatic pocket length ends too.
    public func joinX(board L: FretboardLayout, fit: Double = 0) -> Double? {
        guard let centre = neckEdgeX else { return nil }
        return neckEdge(halfWidth: L.taperHalfWidth(at: centre) + fit)?.far
    }

    /// How far to slide the body along the neck so it joins at `fret`. nil when it has no edge across the neck.
    public func slide(toJoinAt fret: Int, board L: FretboardLayout, fit: Double = 0) -> Double? {
        let target = L.fretX(fret)
        var moved = self, total = 0.0
        // The neck's width changes a little along its length, so settle it in a few steps.
        for _ in 0..<4 {
            guard let x = moved.joinX(board: L, fit: fit) else { return nil }
            total += target - x
            moved.points = points.map { $0 + SIMD2(total, 0) }
        }
        return total
    }

    /// The body blank: the outline extruded from Z = 0 (top surface) down to -thickness. Closed and watertight.
    public func mesh() -> IndexedMesh { BodyGeometry.extrude(outline(), from: -thickness, to: 0) }
}

/// What a project keeps about its body.
public struct BodySettings: Codable, Equatable, Sendable {
    public var shape: BodyShape?
    /// Draw the neck (board outline and pocket) over the body.
    public var showNeck = true
    public init() {}
}

/// Geometry helpers for body outlines (implemented in BodyGeometry.swift).
public enum BodyGeometry {}

/// Reading a body outline from a photo or scan (implemented in BodyTrace.swift).
///
/// Pictures are in pixel coordinates: origin at the top-left, +y down.
public enum BodyTrace {
    /// The user's clicks that put the picture into body coordinates.
    public struct Reference: Codable, Equatable, Sendable {
        /// The board's edges at the last fret, in pixels: bass side and treble side.
        public var bassEdge: SIMD2<Double>
        public var trebleEdge: SIMD2<Double>
        /// A point on the centre line out on the body, toward the tail (the bridge's middle, or the strap button), in
        /// pixels. The centre line runs through it and the board-edge midpoint, which sets its direction far more
        /// accurately than the short line across the board, and says which way the body lies.
        public var centreLinePoint: SIMD2<Double>
        public init(bassEdge: SIMD2<Double>, trebleEdge: SIMD2<Double>, centreLinePoint: SIMD2<Double>) {
            self.bassEdge = bassEdge; self.trebleEdge = trebleEdge; self.centreLinePoint = centreLinePoint
        }
    }

    /// Pixel <-> body coordinates: a similarity transform (scale, rotation, translation, possibly mirrored so the bass
    /// side lands on the neck model's bass side).
    public struct Placement: Equatable, Sendable {
        /// mm per pixel.
        public var mmPerPixel: Double
        /// Body = linear * pixel + offset.
        public var linear: simd_double2x2
        public var offset: SIMD2<Double>
        public init(mmPerPixel: Double, linear: simd_double2x2, offset: SIMD2<Double>) {
            self.mmPerPixel = mmPerPixel; self.linear = linear; self.offset = offset
        }
        public func toBody(_ p: SIMD2<Double>) -> SIMD2<Double> { linear * p + offset }
        /// Width in mm of the board in the picture at the last fret (the board's own width unless the scale was set another way).
        public func boardWidth(_ r: Reference) -> Double { abs((toBody(r.trebleEdge) - toBody(r.bassEdge)).y) }
        public func toImage(_ b: SIMD2<Double>) -> SIMD2<Double> { linear.inverse * (b - offset) }
    }

    public enum TraceError: Error, Equatable, CustomStringConvertible {
        case emptyMask, noOutline, badReference, centreTooClose
        public var description: String {
            switch self {
            case .emptyMask: "Nothing was selected. Click inside the body, or raise the tolerance."
            case .noOutline: "No body outline was found."
            case .badReference: "The two board-edge points are too close together."
            case .centreTooClose: "The centre-line point is too close to the board edges: click it further away, such as the middle of the bridge (or level the photo from a string, which sets the centre line for you)."
            }
        }
    }
}
