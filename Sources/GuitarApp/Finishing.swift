import SwiftUI
import SceneKit
import GuitarKit

/// Turns an `Appearance` into SceneKit materials. The wood is a solid texture worked out in the shader from each
/// point's place in the guitar (mm), so the grain runs through faces, carves and end grain alike.
enum Finishing {
    enum Part { case body, neck, board }

    private static let geometryShader = """
    #pragma varyings
    float3 woodPos;
    float3 woodNormal;
    #pragma body
    out.woodPos = _geometry.position.xyz;
    out.woodNormal = _geometry.normal;
    """

    private static let surface = """
    #pragma arguments
    float3 lightA;
    float3 darkA;
    float4 grainA;
    float3 extraA;
    float3 lightB;
    float3 darkB;
    float4 grainB;
    float3 extraB;
    float capDepth;
    float3 tint;
    float3 edgeColour;
    float3 middleColour;
    float3 solidColour;
    float3 paintFlags;
    float2 edgeRange;
    float2 mapOrigin;
    float2 mapSize;
    float3 inlayColour;
    float2 axis;
    float flake;
    float haze;
    texture2d<float> planMap;

    #pragma declarations
    float woodHash(float3 p) {
        p = fract(p * 0.3183099 + float3(0.1, 0.2, 0.3));
        p *= 17.0;
        return fract(p.x * p.y * p.z * (p.x + p.y + p.z));
    }
    float woodNoise(float3 x) {
        float3 i = floor(x), f = fract(x);
        f = f * f * (3.0 - 2.0 * f);
        return mix(mix(mix(woodHash(i + float3(0,0,0)), woodHash(i + float3(1,0,0)), f.x),
                       mix(woodHash(i + float3(0,1,0)), woodHash(i + float3(1,1,0)), f.x), f.y),
                   mix(mix(woodHash(i + float3(0,0,1)), woodHash(i + float3(1,0,1)), f.x),
                       mix(woodHash(i + float3(0,1,1)), woodHash(i + float3(1,1,1)), f.x), f.y), f.z);
    }
    // grain: ring spacing, sharpness, contrast, pores.  extra: streaks, figure, unused.
    float3 woodColour(float3 p, float2 axis, float3 light, float3 dark, float4 grain, float3 extra) {
        float warp = (woodNoise(p * float3(0.006, 0.025, 0.025)) - 0.5) * 26.0 + (woodNoise(p * float3(0.02, 0.08, 0.08)) - 0.5) * 5.0;
        float r = length(p.yz - axis) + warp + p.x * 0.012;
        float ring = fract(r / grain.x);
        float late = smoothstep(1.0 - mix(0.9, 0.22, grain.y), 1.0, ring) * (1.0 - smoothstep(0.96, 1.0, ring));
        float band = woodNoise(float3(floor(r / grain.x) * 1.7, p.x * 0.004, 3.0));
        float3 c = mix(light, dark, clamp(late * grain.z + (band - 0.5) * 0.35 * grain.z, 0.0, 1.0));
        float streak = woodNoise(float3(p.x * 0.012, p.y * 0.9, p.z * 0.9)) - 0.5;
        streak += (woodNoise(float3(p.x * 0.05, p.y * 2.6, p.z * 2.6)) - 0.5) * 0.6;
        c = mix(c, streak > 0.0 ? dark : light * 1.08, clamp(fabs(streak) * extra.x, 0.0, 0.8));
        float pore = woodNoise(float3(p.x * 0.28, p.y * 1.7, p.z * 1.7));
        c = mix(c, dark * 0.55, smoothstep(0.66, 0.88, pore) * grain.w);
        if (extra.y > 0.5 && extra.y < 1.5) {
            float w = woodNoise(p * float3(0.03, 0.03, 0.03)) * 7.0 + woodNoise(p * float3(0.01, 0.09, 0.09)) * 4.0;
            float f = sin(p.x * 0.55 + p.y * 0.07 + w);
            float strength = 0.35 + 0.65 * woodNoise(p * float3(0.02, 0.015, 0.015));
            c *= 1.0 + f * 0.24 * strength;
        } else if (extra.y > 1.5) {
            float3 q = p * float3(0.075, 0.042, 0.042);
            q += (woodNoise(q * 1.3) - 0.5) * 1.4;
            float n = woodNoise(q);
            float pillow = 1.0 - fabs(n - 0.5) * 2.0;
            c *= 0.72 + 0.52 * smoothstep(0.35, 1.0, pillow) + 0.12 * woodNoise(q * 3.0);
        }
        return c;
    }

    #pragma body
    float3 p = in.woodPos;
    float3 n = normalize(in.woodNormal);
    constexpr sampler planSampler(filter::linear, address::clamp_to_edge);
    float2 uv = (p.xy - mapOrigin) / mapSize;
    float plan = planMap.sample(planSampler, uv).r;
    bool cap = capDepth > 0.0 && p.z > -capDepth;
    float3 c = cap ? woodColour(p, float2(20.0, -140.0), lightB, darkB, grainB, extraB)
                   : woodColour(p, axis, lightA, darkA, grainA, extraA);
    // paintFlags: has an edge colour, has a middle colour, solid.
    if (paintFlags.z > 0.5) {
        c = solidColour;
    } else {
        c *= tint;
        if (paintFlags.x > 0.5) {
            float d = fabs(n.z) < 0.5 ? 0.0 : plan * 127.5;
            float t = smoothstep(edgeRange.x, edgeRange.y, d + (woodNoise(p * 0.05) - 0.5) * 6.0);
            if (paintFlags.y > 0.5) {
                float3 ring = mix(c, c * 0.25 + middleColour * 0.75, 1.0 - smoothstep(0.45, 0.95, t));
                c = mix(edgeColour, ring, smoothstep(0.02, 0.42, t));
            } else {
                c = mix(edgeColour, c, t);
            }
        }
    }
    // On the fretboard the map marks the inlays.
    if (paintFlags.x < -0.5 && plan > 0.5) {
        float shimmer = woodNoise(p * float3(0.35, 0.35, 0.35));
        c = inlayColour * (0.82 + 0.3 * shimmer);
        c += (float3(woodNoise(p * 0.6), woodNoise(p * 0.6 + 9.0), woodNoise(p * 0.6 + 4.0)) - 0.5) * 0.14;
    }
    // Metallic paint: fine flecks that catch the light differently.
    if (flake > 0.0) {
        c *= 1.0 + (woodNoise(p * 2.2) - 0.5) * flake;
    }
    // Matte scatters a little light off its surface whatever the colour under it, so it looks paler and chalkier.
    if (haze > 0.0) {
        float grey = dot(c, float3(0.299, 0.587, 0.114));
        c = mix(mix(c, float3(grey), haze), float3(0.62), haze * 0.75);
    }
    _surface.diffuse = float4(pow(max(c, float3(0.0)), float3(2.2)), 1.0);
    """

    private static func vector(_ v: RGB) -> NSValue { NSValue(scnVector3: SCNVector3(v.x, v.y, v.z)) }

    private static func image(_ m: PlanMap) -> CGImage {
        let data = CGDataProvider(data: Data(m.bytes) as CFData)!
        // Images run top row first; the shader's v = 0 is the first row, which is the lowest y.
        return CGImage(width: m.width, height: m.height, bitsPerComponent: 8, bitsPerPixel: 8, bytesPerRow: m.width,
                       space: CGColorSpace(name: CGColorSpace.linearGray)!, bitmapInfo: CGBitmapInfo(rawValue: 0),
                       provider: data, decode: nil, shouldInterpolate: true, intent: .defaultIntent)!
    }

    /// `map`: the body's distance-to-edge map (for bursts) or the board's inlay mask.
    static func material(_ part: Part, _ a: Appearance, map: PlanMap?, thickness: Double = 45) -> SCNMaterial {
        let wood: Wood, paint: Paint, sheen: Sheen, axis: SIMD2<Double>
        switch part {
        case .body: (wood, paint, sheen, axis) = (a.bodyWood, a.bodyPaint, a.bodySheen, SIMD2(35, -190))
        case .neck: (wood, paint, sheen, axis) = (a.neckWood, a.neckPaint, a.neckSheen, SIMD2(160, -60))
        case .board: (wood, paint, sheen, axis) = (a.boardWood, .natural, .satin, SIMD2(120, -40))
        }
        let m = SCNMaterial()
        m.lightingModel = .physicallyBased
        m.diffuse.contents = NSColor.white
        let chart = part == .board ? nil : RALColour.find(part == .body ? a.bodyRAL : a.neckRAL)
        let metallic = chart?.isMetallic ?? (part != .board && paint.isMetallic)
        m.metalness.contents = metallic ? 0.45 : 0.0
        m.roughness.contents = part == .board ? 0.75 : sheen == .gloss ? (metallic ? 0.22 : 0.16) : sheen == .satin ? 0.6 : 1.0
        m.isDoubleSided = true
        m.shaderModifiers = [.geometry: geometryShader, .surface: surface]

        func set(_ key: String, _ value: Any) { m.setValue(value, forKey: key) }
        func setWood(_ w: Wood, _ suffix: String) {
            let g = w.grain
            set("light" + suffix, vector(g.light)); set("dark" + suffix, vector(g.dark))
            set("grain" + suffix, NSValue(scnVector4: SCNVector4(g.rings, g.sharpness, g.contrast, g.pores)))
            set("extra" + suffix, NSValue(scnVector3: SCNVector3(g.streaks, Double(g.figure), 0)))
        }
        let top = part == .body ? a.topWood : nil
        setWood(wood, "A"); setWood(top ?? wood, "B")
        set("capDepth", top == nil ? 0.0 : min(6.0, thickness / 3))
        var coat = paint.coat
        if let chart { coat = Paint.Coat(tint: RGB(1, 1, 1), solid: chart.colour) }
        set("haze", part != .board && sheen == .matte ? 0.12 : 0.0)
        set("flake", metallic ? (sheen == .matte ? 0.15 : 0.45) : 0.0)
        set("tint", vector(coat.tint))
        set("edgeColour", vector(coat.edge ?? .zero))
        set("middleColour", vector(coat.middle ?? .zero))
        set("solidColour", vector(coat.solid ?? .zero))
        let edgeFlag: Double = part == .board ? -1 : (part == .body && coat.edge != nil ? 1 : 0)
        set("paintFlags", NSValue(scnVector3: SCNVector3(edgeFlag, coat.middle != nil ? 1 : 0, coat.solid != nil ? 1 : 0)))
        set("edgeRange", NSValue(point: NSPoint(x: coat.edgeFull, y: max(coat.edgeFull + 1, coat.edgeClear))))
        set("inlayColour", vector(a.inlay.colour))
        set("axis", NSValue(point: NSPoint(x: axis.x, y: axis.y)))
        let map = map ?? PlanMap(width: 1, height: 1, origin: .zero, cell: 1, bytes: [0])
        set("mapOrigin", NSValue(point: NSPoint(x: map.origin.x, y: map.origin.y)))
        set("mapSize", NSValue(point: NSPoint(x: Double(map.width) * map.cell, y: Double(map.height) * map.cell)))
        set("planMap", SCNMaterialProperty(contents: image(map)))
        return m
    }

    /// Puts a finished material on a node. SceneKit will not draw a material that samples a picture on geometry
    /// without texture coordinates, so blank ones are added (the shader works from position instead).
    @MainActor
    static func dress(_ node: SCNNode, _ material: SCNMaterial) {
        guard var g = node.geometry, let count = g.sources(for: .vertex).first?.vectorCount else { return }
        if g.sources(for: .texcoord).isEmpty {
            let blank = SCNGeometrySource(textureCoordinates: [CGPoint](repeating: .zero, count: count))
            g = SCNGeometry(sources: g.sources + [blank], elements: g.elements)
            node.geometry = g
        }
        g.materials = [material]
    }

    static func bodyMap(_ shape: BodyShape) -> PlanMap { PlanMap.edgeDistance(shape.outline(perSpan: 8)) }

    static func inlayMap(_ markers: MarkerSettings, _ L: FretboardLayout) -> PlanMap {
        PlanMap.mask(markers.dotCentres(L).map(markers.dotRing) + markers.inlayRings(L))
    }

    private static func colour(_ c: RGB) -> NSColor { NSColor(srgbRed: c.x, green: c.y, blue: c.z, alpha: 1) }

    static func hardwareMaterial(_ material: HardwareMaterial) -> SCNMaterial {
        let m = SCNMaterial()
        m.lightingModel = .physicallyBased
        m.isDoubleSided = true
        // Metals are only part metal here: the room they would mirror is dark, and they would read as black.
        func set(_ c: RGB, metal: Double, rough: Double) {
            m.diffuse.contents = colour(c); m.metalness.contents = metal; m.roughness.contents = rough
        }
        switch material {
        case .metal(.black): set(RGB(0.11, 0.11, 0.12), metal: 0.5, rough: 0.2)
        case .metal(.nickel): set(RGB(0.84, 0.80, 0.70), metal: 0.4, rough: 0.3)
        case .metal(.chrome): set(RGB(0.95, 0.96, 1.0), metal: 0.4, rough: 0.12)
        case .metal(.gold): set(RGB(1.0, 0.79, 0.34), metal: 0.38, rough: 0.2)
        case .sheet(.black): set(RGB(0.07, 0.07, 0.08), metal: 0.5, rough: 0.35)
        case .sheet(.nickel): set(RGB(0.42, 0.40, 0.35), metal: 0.5, rough: 0.35)
        case .sheet(.chrome): set(RGB(0.44, 0.45, 0.48), metal: 0.5, rough: 0.3)
        case .sheet(.gold): set(RGB(0.56, 0.42, 0.16), metal: 0.5, rough: 0.35)
        case .plastic(let c): set(c, metal: 0, rough: 0.34)
        case .bone: set(RGB(0.91, 0.88, 0.78), metal: 0, rough: 0.42)
        case .winding: set(RGB(0.56, 0.27, 0.14), metal: 0.4, rough: 0.38)
        }
        return m
    }

    static func node(_ parts: [HardwarePart]) -> SCNNode {
        let root = SCNNode()
        for part in parts where !part.positions.isEmpty {
            let v = { (p: SIMD3<Double>) in SCNVector3(p.x, p.y, p.z) }
            let g = SCNGeometry(sources: [SCNGeometrySource(vertices: part.positions.map(v)), SCNGeometrySource(normals: part.normals.map(v))],
                                elements: [SCNGeometryElement(indices: (0..<Int32(part.positions.count)).map { $0 }, primitiveType: .triangles)])
            g.materials = [hardwareMaterial(part.material)]
            root.addChildNode(SCNNode(geometry: g))
        }
        return root
    }

    /// The fret wires, crowned and following the board's radius. The nut is separate (see `HardwareModel`).
    static func frets(_ L: FretboardLayout, _ a: Appearance) -> SCNNode {
        var pos: [SCNVector3] = [], nor: [SCNVector3] = [], idx: [Int32] = []
        let across = 40, around = 10, radius = 1.15
        for n in 1...L.params.fretCount {
            let x = L.fretX(n)
            let hw = L.taperHalfWidth(at: x) - 0.2
            let base = Int32(pos.count)
            for i in 0...across {
                let y = -hw + 2 * hw * Double(i) / Double(across)
                let z = L.topZ(x: x, y: y)
                for k in 0...around {
                    let t = Double(k) / Double(around) * .pi
                    pos.append(SCNVector3(x + cos(t) * radius, y, z + sin(t) * radius * 0.95))
                    nor.append(SCNVector3(cos(t), 0, sin(t)))
                }
            }
            let row = Int32(around + 1)
            for i in 0..<Int32(across) {
                for k in 0..<Int32(around) {
                    let p = base + i * row + k
                    idx += [p, p + row, p + 1, p + 1, p + row, p + row + 1]
                }
            }
            // Close the ends.
            for end in [base, base + Int32(across) * row] {
                for k in 1..<Int32(around) { idx += [end, end + k, end + k + 1] }
            }
        }
        let g = SCNGeometry(sources: [SCNGeometrySource(vertices: pos), SCNGeometrySource(normals: nor)],
                            elements: [SCNGeometryElement(indices: idx, primitiveType: .triangles)])
        let m = SCNMaterial()
        m.lightingModel = .physicallyBased
        let c = a.frets.colour
        m.diffuse.contents = NSColor(srgbRed: c.x, green: c.y, blue: c.z, alpha: 1)
        // Part metal: all metal, the wire would only mirror the dark room and read as black on a pale board.
        m.metalness.contents = 0.45
        m.roughness.contents = 0.3
        m.isDoubleSided = true
        g.materials = [m]
        return SCNNode(geometry: g)
    }

    /// Something for gloss and metal to reflect: a dim room with two soft lamps.
    static let studio: CGImage = {
        let w = 512, h = 256
        let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        let room = CGGradient(colorsSpace: nil, colors: [CGColor(gray: 0.08, alpha: 1), CGColor(gray: 0.22, alpha: 1), CGColor(gray: 0.34, alpha: 1)] as CFArray,
                              locations: [0, 0.5, 1])!
        ctx.drawLinearGradient(room, start: .zero, end: CGPoint(x: 0, y: h), options: [])
        for (x, y, r, g) in [(140.0, 200.0, 46.0, 1.0), (390.0, 180.0, 30.0, 0.9)] {
            let glow = CGGradient(colorsSpace: nil, colors: [CGColor(gray: g, alpha: 1), CGColor(gray: g, alpha: 0)] as CFArray, locations: [0.35, 1])!
            ctx.drawRadialGradient(glow, startCenter: CGPoint(x: x, y: y), startRadius: 0, endCenter: CGPoint(x: x, y: y), endRadius: r, options: [])
        }
        return ctx.makeImage()!
    }()

    /// Call once the scene's lamps are in: the finished materials are physically based and need less from them
    /// than the plain ones do, and take their soft light from the studio instead of an ambient lamp.
    static func light(_ scene: SCNScene) {
        guard scene.lightingEnvironment.contents == nil else { return }
        for n in scene.rootNode.childNodes { if let l = n.light { l.intensity = l.type == .ambient ? 0 : l.intensity * 0.75 } }
        scene.lightingEnvironment.contents = studio
        scene.lightingEnvironment.intensity = 0.8
    }
}
