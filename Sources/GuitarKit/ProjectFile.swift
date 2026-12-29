import Foundation

/// Everything the app saves: the board, the board job, the markers and their jobs, and the inlay source image.
public struct ProjectFile: Codable, Equatable, Sendable {
    public struct SourceImage: Codable, Equatable, Sendable {
        public var name: String
        /// PNG data of the grayscale image the inlay was traced from.
        public var png: Data
        public init(name: String, png: Data) { self.name = name; self.png = png }
    }

    public static let currentVersion = 1
    public static let fileExtension = "guitar"
    /// Also opened: what projects were saved as before 3.0.
    public static let openableExtensions = [fileExtension, "fretboard"]

    public var version = ProjectFile.currentVersion
    public var params = FretboardParameters()
    public var cnc = CNCSettings()
    public var markers = MarkerSettings()
    public var dots = DotCutSettings()
    public var inlay = InlayCutSettings()
    public var trace = InlayTracer.Options()
    public var image: SourceImage?
    /// The neck. Files without it (from Fretboard Modeller 1.x) get the default neck; 1.x ignores it.
    public var neck = NeckParameters()
    /// The neck pocket job for the body.
    public var pocket = NeckPocketSettings()
    /// The body shape. Files from before body shapes get none.
    public var body = BodySettings()
    /// Woods and finishes for the 3D views.
    public var appearance = Appearance()
    /// Hardware shown on the finished guitar.
    public var hardware = Hardware()
    /// RAL references and the paint order.
    public var paint = PaintJob()

    public init() {}

    public func encoded() throws -> Data {
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try e.encode(self)
    }

    /// Decodes a project. Settings missing from the file (saved by an older version) take their defaults.
    public static func decode(_ data: Data) throws -> ProjectFile {
        let saved = try JSONSerialization.jsonObject(with: data)
        guard let savedObject = saved as? [String: Any] else {
            throw CocoaError(.fileReadCorruptFile)
        }
        if let v = savedObject["version"] as? Int, v > currentVersion {
            throw CocoaError(.fileReadUnsupportedScheme, userInfo: [NSLocalizedDescriptionKey: "This project was saved by a newer version of Guitar Modeller."])
        }
        let defaults = try JSONSerialization.jsonObject(with: JSONEncoder().encode(ProjectFile())) as! [String: Any]
        var merged = merge(defaults, savedObject)
        // Projects saved before the Gibson/Fender choice had a free "nut thickness": any extension means Fender.
        if var params = merged["params"] as? [String: Any],
           (savedObject["params"] as? [String: Any])?["fenderNut"] == nil,
           let t = (savedObject["params"] as? [String: Any])?["nutThickness"] as? Double, t > 0 {
            params["fenderNut"] = true
            merged["params"] = params
        }
        return try JSONDecoder().decode(ProjectFile.self, from: JSONSerialization.data(withJSONObject: merged))
    }

    /// Values from `over` replace those in `base`; nested objects are merged key by key.
    static func merge(_ base: [String: Any], _ over: [String: Any]) -> [String: Any] {
        var out = base
        for (k, v) in over {
            if let b = base[k] as? [String: Any], let o = v as? [String: Any] { out[k] = merge(b, o) } else { out[k] = v }
        }
        return out
    }
}

/// The user's own starting values for new projects: everything in a project that has a default, plus the
/// Fret Template tool's settings. Saved separately from projects; anything missing takes the factory default.
public struct DefaultsFile: Codable, Equatable, Sendable {
    public var project = ProjectFile()
    public var fretTemplate = FretTemplate.Settings()
    public init() {}

    /// A project's starting point: the defaults, with no image or traced artwork.
    public var template: ProjectFile {
        var p = project
        p.image = nil
        p.markers.inlay.artwork = nil
        // A new design always starts as raw wood with no order: a look or a customer saved with the defaults
        // (there is nowhere to set either on purpose) is not carried over.
        p.appearance = Appearance()
        p.paint = PaintJob()
        return p
    }

    public func encoded() throws -> Data {
        var d = self
        d.project = template
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try e.encode(d)
    }

    public static func decode(_ data: Data) throws -> DefaultsFile {
        guard let saved = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw CocoaError(.fileReadCorruptFile)
        }
        let base = try JSONSerialization.jsonObject(with: JSONEncoder().encode(DefaultsFile())) as! [String: Any]
        let merged = ProjectFile.merge(base, saved)
        var d = try JSONDecoder().decode(DefaultsFile.self, from: JSONSerialization.data(withJSONObject: merged))
        // 40 x 20 mm was the factory size when the inlay didn't start from these values: nobody chose it.
        let factory = InlayPlacement()
        if d.project.markers.inlay.width == 40, d.project.markers.inlay.height == 20 {
            d.project.markers.inlay.width = factory.width; d.project.markers.inlay.height = factory.height
        }
        return d
    }
}
