import FlightKit
import SceneKit
import SwiftUI
import UIKit

private func rad(_ d: Double) -> Double { d * .pi / 180 }

/// A 3D globe from the built-in NASA images: day side Blue Marble, night side city lights,
/// the day/night line computed for `time`. Routes and tracks are drawn on it; drag to turn,
/// pinch to zoom. Works offline.
///
/// The sphere is built here (not SCNSphere) so the image and the lines use the same mapping:
/// (lat, lon) -> (cos lat sin lon, sin lat, cos lat cos lon), texture u = (lon + 180) / 360.
struct GlobeView: UIViewRepresentable {
    struct Label: Equatable {
        var point: LatLon
        var text: String
        var major = false
    }

    struct Line: Equatable {
        var points: [LatLon]
        var color: UIColor
        var dashed = false
    }

    var lines: [Line] = []
    var dots: [LatLon] = []
    /// Place names (cities, airports), drawn facing the viewer and hidden behind the globe.
    var labels: [Label] = []
    var plane: (point: LatLon, trackDeg: Double)?
    /// Where the globe faces when not dragged (and follows, e.g. the aircraft).
    var center: LatLon
    var time = Date()
    /// Camera distance in globe radii (about 3.4 fills a square view).
    var distance: Double = 3.6
    var onZoomedIn: (() -> Void)?

    /// Advisory zone outlines and names. (Small restricted areas would only clutter the globe.)
    static func zoneLines(_ zones: [Zone]) -> [Line] {
        zones.filter { $0.isAdvisory && $0.ring.count >= 3 }.map { Line(points: $0.ring + [$0.ring[0]], color: .systemOrange) }
    }

    static func zoneLabels(_ zones: [Zone]) -> [Label] {
        var seen = Set<String>()
        return zones.filter { $0.isAdvisory && !$0.ring.isEmpty && seen.insert($0.id).inserted }.map { z in
            let n = Double(z.ring.count), lon0 = z.ring[0].lon
            return Label(point: LatLon(z.ring.map(\.lat).reduce(0, +) / n, Geo.normLon(z.ring.map { Geo.nearLon($0.lon, lon0) }.reduce(0, +) / n)), text: z.id)
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> SCNView {
        let v = SCNView()
        v.backgroundColor = .black
        v.antialiasingMode = .multisampling4X
        v.scene = context.coordinator.scene
        v.pointOfView = context.coordinator.cameraNode
        v.isPlaying = false
        v.addGestureRecognizer(UIPanGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.pan(_:))))
        v.addGestureRecognizer(UIPinchGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.pinch(_:))))
        context.coordinator.distance = distance
        return v
    }

    func updateUIView(_ v: SCNView, context: Context) {
        let c = context.coordinator
        c.onZoomedIn = onZoomedIn
        c.setTime(time)
        c.setOverlays(lines: lines, dots: dots, labels: labels, plane: plane)
        c.follow(center)
    }

    @MainActor
    final class Coordinator: NSObject {
        let scene = SCNScene()
        let cameraNode = SCNNode()
        let globe = SCNNode()
        let overlay = SCNNode()
        var distance = 3.6 {
            didSet {
                cameraNode.position = SCNVector3(0, 0, Float(distance))
                labelNodes.forEach { $0.scale = Self.labelScale(distance) }
                updateLabels()
            }
        }
        private var labelNodes: [SCNNode] = []
        private var lastLabels: [Label] = []
        var onZoomedIn: (() -> Void)?
        private var lat0 = 0.0, lon0 = 0.0
        private var draggedAt: Date?
        private var lastTexture: Date?
        private var lastLines: [Line] = []
        private var lastDots: [LatLon] = []
        private var planeNode: SCNNode?

        override init() {
            super.init()
            let cam = SCNCamera()
            cam.fieldOfView = 30
            cam.zNear = 0.01
            cameraNode.camera = cam
            cameraNode.position = SCNVector3(0, 0, Float(distance))
            scene.rootNode.addChildNode(cameraNode)
            globe.geometry = Self.sphere()
            let m = SCNMaterial()
            m.lightingModel = .constant
            m.isDoubleSided = true
            m.diffuse.contents = GlobeTexture.shared.image(at: Date())
            globe.geometry?.firstMaterial = m
            scene.rootNode.addChildNode(globe)
            globe.addChildNode(overlay)
            // Thin atmosphere rim.
            let rim = SCNNode(geometry: SCNSphere(radius: 1.025))
            let rm = SCNMaterial()
            rm.lightingModel = .constant
            rm.diffuse.contents = UIColor(red: 0.35, green: 0.6, blue: 1, alpha: 1)
            rm.transparency = 0.18
            rm.cullMode = .front
            rim.geometry?.firstMaterial = rm
            scene.rootNode.addChildNode(rim)
        }

        func setTime(_ t: Date) {
            if let l = lastTexture, abs(t.timeIntervalSince(l)) < 300 { return }
            lastTexture = t
            globe.geometry?.firstMaterial?.diffuse.contents = GlobeTexture.shared.image(at: t)
        }

        func follow(_ c: LatLon) {
            if let d = draggedAt, Date().timeIntervalSince(d) < 8 { return }
            lat0 = c.lat; lon0 = c.lon
            orient()
        }

        private func orient() {
            let qx = simd_quatf(angle: Float(rad(lat0)), axis: SIMD3(1, 0, 0))
            let qy = simd_quatf(angle: Float(rad(-lon0)), axis: SIMD3(0, 1, 0))
            globe.simdOrientation = qx * qy
            updateLabels()
        }

        /// Shows only the labels on the side facing the camera (in front of the horizon).
        func updateLabels() {
            let horizon = Float(1 / distance) + 0.03
            for n in labelNodes { n.isHidden = n.simdWorldPosition.z / 1.012 < horizon }
        }

        @objc func pan(_ g: UIPanGestureRecognizer) {
            let t = g.translation(in: g.view)
            g.setTranslation(.zero, in: g.view)
            let k = 0.25 * (distance - 1) / 2.6
            lon0 -= Double(t.x) * k
            lat0 = max(-85, min(85, lat0 + Double(t.y) * k))
            draggedAt = Date()
            orient()
        }

        @objc func pinch(_ g: UIPinchGestureRecognizer) {
            distance = max(1.25, min(9, distance / Double(g.scale)))
            g.scale = 1
            draggedAt = Date()
            if g.state == .ended && distance < 1.4 { onZoomedIn?(); distance = 1.8 }
        }

        func setOverlays(lines: [Line], dots: [LatLon], labels: [Label], plane: (point: LatLon, trackDeg: Double)?) {
            if lines != lastLines || dots != lastDots || labels != lastLabels {
                lastLines = lines; lastDots = dots; lastLabels = labels
                overlay.childNodes.forEach { $0.removeFromParentNode() }
                for l in lines where l.points.count >= 2 { overlay.addChildNode(Self.lineNode(l)) }
                for d in dots {
                    let n = SCNNode(geometry: SCNSphere(radius: 0.008))
                    n.geometry?.firstMaterial?.lightingModel = .constant
                    n.geometry?.firstMaterial?.diffuse.contents = UIColor.white
                    n.simdPosition = Self.vec(d, r: 1.004)
                    overlay.addChildNode(n)
                }
                labelNodes = labels.map { l in
                    let n = Self.labelNode(l)
                    n.simdPosition = Self.vec(l.point, r: 1.012)
                    n.scale = Self.labelScale(distance)
                    overlay.addChildNode(n)
                    return n
                }
                updateLabels()
                planeNode = nil
            }
            if let p = plane {
                if planeNode == nil {
                    let n = SCNNode(geometry: SCNPlane(width: 0.06, height: 0.06))
                    let m = SCNMaterial()
                    m.lightingModel = .constant
                    m.isDoubleSided = true
                    m.diffuse.contents = Self.planeImage
                    n.geometry?.firstMaterial = m
                    overlay.addChildNode(n)
                    planeNode = n
                }
                planeNode?.simdTransform = Self.frame(p.point, trackDeg: p.trackDeg, r: 1.012)
            } else {
                planeNode?.removeFromParentNode(); planeNode = nil
            }
        }

        // MARK: geometry

        static func vec(_ p: LatLon, r: Float = 1) -> SIMD3<Float> {
            let la = Float(rad(p.lat)), lo = Float(rad(p.lon))
            let x: Float = cos(la) * sin(lo), y: Float = sin(la), z: Float = cos(la) * cos(lo)
            return SIMD3<Float>(x, y, z) * r
        }

        /// Local frame on the surface: x along the track, z up (out of the globe).
        static func frame(_ p: LatLon, trackDeg: Double, r: Float) -> simd_float4x4 {
            let up = simd_normalize(vec(p))
            let north = simd_normalize(SIMD3<Float>(0, 1, 0) - simd_dot(SIMD3<Float>(0, 1, 0), up) * up)
            let east = simd_cross(north, up)
            let a = Float(rad(trackDeg))
            let fwd: SIMD3<Float> = cos(a) * north + sin(a) * east
            let left = simd_cross(up, fwd)
            return simd_float4x4(SIMD4(fwd, 0), SIMD4(left, 0), SIMD4(up, 0), SIMD4(up * r, 1))
        }

        static func sphere(rows: Int = 64, cols: Int = 128) -> SCNGeometry {
            var v: [SCNVector3] = [], n: [SCNVector3] = [], t: [CGPoint] = []
            for r in 0...rows {
                let lat = 90 - 180 * Double(r) / Double(rows)
                for c in 0...cols {
                    let lon = -180 + 360 * Double(c) / Double(cols)
                    let p = vec(LatLon(lat, lon))
                    v.append(SCNVector3(p)); n.append(SCNVector3(p))
                    t.append(CGPoint(x: Double(c) / Double(cols), y: Double(r) / Double(rows)))
                }
            }
            var idx: [Int32] = []
            for r in 0..<rows {
                for c in 0..<cols {
                    let a = Int32(r * (cols + 1) + c), b = a + Int32(cols + 1)
                    idx += [a, b, a + 1, a + 1, b, b + 1]
                }
            }
            return SCNGeometry(sources: [SCNGeometrySource(vertices: v), SCNGeometrySource(normals: n), SCNGeometrySource(textureCoordinates: t)],
                               elements: [SCNGeometryElement(indices: idx, primitiveType: .triangles)])
        }

        static func lineNode(_ l: Line) -> SCNNode {
            // Great-circle segments every ~50 km, just above the surface.
            var pts: [LatLon] = []
            for (a, b) in zip(l.points, l.points.dropFirst()) {
                let k = max(1, Int(Geo.distanceKm(a, b) / 50))
                for i in 0..<k { pts.append(Geo.interpolate(a, b, Double(i) / Double(k))) }
            }
            pts.append(l.points.last!)
            let v = pts.map { SCNVector3(vec($0, r: 1.003)) }
            var idx: [Int32] = []
            for i in 0..<(v.count - 1) where !l.dashed || (i / 3) % 2 == 0 { idx += [Int32(i), Int32(i + 1)] }
            let g = SCNGeometry(sources: [SCNGeometrySource(vertices: v)], elements: [SCNGeometryElement(indices: idx, primitiveType: .line)])
            let m = SCNMaterial()
            m.lightingModel = .constant
            m.diffuse.contents = l.color
            g.firstMaterial = m
            return SCNNode(geometry: g)
        }

        /// Labels keep about the same size on screen as you zoom.
        static func labelScale(_ distance: Double) -> SCNVector3 {
            let s = Float((distance - 1) / 2.6)
            return SCNVector3(s, s, s)
        }

        /// Text on a plane that always faces the camera, anchored at its left middle.
        static func labelNode(_ l: Label) -> SCNNode {
            let font = UIFont.systemFont(ofSize: l.major ? 30 : 24, weight: l.major ? .bold : .semibold)
            let text = l.text as NSString
            let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: UIColor.white]
            let ts = text.size(withAttributes: attrs)
            let size = CGSize(width: ceil(ts.width) + 24, height: ceil(ts.height) + 8)
            let img = UIGraphicsImageRenderer(size: size).image { ctx in
                let shadow = NSShadow(); shadow.shadowColor = UIColor.black; shadow.shadowBlurRadius = 4
                var a = attrs; a[.shadow] = shadow
                UIColor.white.setFill()
                ctx.cgContext.fillEllipse(in: CGRect(x: 2, y: size.height / 2 - 4, width: 8, height: 8))
                text.draw(at: CGPoint(x: 16, y: 4), withAttributes: a)
            }
            let k: CGFloat = 0.0016   // world units per image point at the default distance
            let plane = SCNPlane(width: size.width * k, height: size.height * k)
            let m = SCNMaterial()
            m.lightingModel = .constant
            m.diffuse.contents = img
            m.isDoubleSided = true
            m.readsFromDepthBuffer = false     // drawn on top; hidden behind the globe by updateLabels()
            plane.firstMaterial = m
            let inner = SCNNode(geometry: plane)
            inner.renderingOrder = 10
            inner.position = SCNVector3(Float(size.width * k / 2) - Float(6 * k), 0, 0)   // dot on the place
            let n = SCNNode()
            n.addChildNode(inner)
            n.constraints = [SCNBillboardConstraint()]
            return n
        }

        static let planeImage: UIImage = {
            let cfg = UIImage.SymbolConfiguration(pointSize: 64, weight: .bold)
            let img = UIImage(systemName: "airplane", withConfiguration: cfg)!.withTintColor(.systemYellow, renderingMode: .alwaysOriginal)
            return UIGraphicsImageRenderer(size: CGSize(width: 96, height: 96)).image { _ in
                img.draw(in: CGRect(x: 8, y: 8, width: 80, height: 80))
            }
        }()
    }
}

/// Day and night globe image: Blue Marble on the day side, Black Marble city lights on the
/// night side, blended across twilight. Computed on the CPU at 2048 x 1024.
final class GlobeTexture: @unchecked Sendable {
    static let shared = GlobeTexture()
    private let w = 2048, h = 1024
    private var day: [UInt8] = [], night: [UInt8] = []
    private let lock = NSLock()

    private init() {
        day = load("day"); night = load("night")
    }

    private func load(_ name: String) -> [UInt8] {
        guard let url = Bundle.main.url(forResource: name, withExtension: "jpg"), let src = UIImage(contentsOfFile: url.path)?.cgImage else {
            return [UInt8](repeating: 0, count: w * h * 4)
        }
        var buf = [UInt8](repeating: 0, count: w * h * 4)
        let ctx = CGContext(data: &buf, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
        ctx?.interpolationQuality = .high
        ctx?.draw(src, in: CGRect(x: 0, y: 0, width: w, height: h))
        return buf
    }

    func image(at time: Date) -> UIImage {
        lock.lock(); defer { lock.unlock() }
        let w = self.w, h = self.h
        let s = Sun.subsolar(at: time)
        let sd = sin(rad(s.lat)), cd = cos(rad(s.lat))
        let cosDl = (0..<w).map { c -> Double in cos(rad(-180 + 360 * (Double(c) + 0.5) / Double(w) - s.lon)) }
        var out = [UInt8](repeating: 255, count: w * h * 4)
        day.withUnsafeBufferPointer { D in
            night.withUnsafeBufferPointer { N in
                out.withUnsafeMutableBufferPointer { O in
                    for r in 0..<h {
                        let lat = rad(90 - 180 * (Double(r) + 0.5) / Double(h))
                        let a = sin(lat) * sd, b = cos(lat) * cd
                        for c in 0..<w {
                            let z = a + b * cosDl[c]                       // cos of the sun's zenith angle
                            let dayW = max(0, min(1, (z + 0.1) / 0.2))      // twilight about ±6°
                            let lit = 0.55 + 0.45 * max(0, min(1, z * 2.5))
                            let i = (r * w + c) * 4
                            for k in 0..<3 {
                                let dv = Double(D[i + k]), nv = Double(N[i + k])
                                let v = dv * lit * dayW + max(nv * 1.1, dv * 0.08) * (1 - dayW)
                                O[i + k] = UInt8(min(255, v))
                            }
                        }
                    }
                }
            }
        }
        let ctx = CGContext(data: &out, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
        guard let cg = ctx?.makeImage() else { return UIImage() }
        return UIImage(cgImage: cg)
    }
}
