import AppKit
import Foundation
import ImageIO
import PanoramaCore
import UniformTypeIdentifiers

// screenshot-tool capture <panorama.jpg> <out-dir>
//     Renders a phone-like capture of an equirectangular panorama (one photo per target of
//     the app's CapturePlan, with aiming errors and sensor noise) as an app capture folder.
// screenshot-tool view <panorama.jpg> <out.jpg> <yaw°> <pitch°> <width> <height> <vertical fov°>
//     Renders one perspective view (the "live camera" behind the capture screenshot).
// screenshot-tool frame <raw-dir> <out-dir> <captions.json> <language>
//     Frames raw Simulator screenshots with a caption for the App Store (1320 × 2868).

struct Equirectangular {
    let width: Int, height: Int
    var pixels: [UInt8]

    init(_ path: String) {
        guard let src = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil),
              let image = CGImageSourceCreateImageAtIndex(src, 0, nil) else { fatalError("Cannot read \(path)") }
        width = image.width; height = image.height
        pixels = [UInt8](repeating: 0, count: width * height * 4)
        let ctx = CGContext(data: &pixels, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
    }

    /// Bilinear sample in a world direction (wraps around horizontally).
    func sample(_ d: Vec3) -> (Double, Double, Double) {
        let (lon, lat) = Equirect.lonLat(d)
        let x = (lon + .pi) / (2 * .pi) * Double(width) - 0.5
        let y = max(0, min(Double(height - 1), (.pi / 2 - lat) / .pi * Double(height) - 0.5))
        let x0 = Int(floor(x)), y0 = min(height - 2, Int(floor(y)))
        let fx = x - floor(x), fy = y - Double(y0)
        func p(_ xx: Int, _ yy: Int, _ c: Int) -> Double {
            Double(pixels[(yy * width + ((xx % width) + width) % width) * 4 + c])
        }
        var rgb = [0.0, 0.0, 0.0]
        for c in 0..<3 {
            rgb[c] = (p(x0, y0, c) * (1 - fx) + p(x0 + 1, y0, c) * fx) * (1 - fy)
                + (p(x0, y0 + 1, c) * (1 - fx) + p(x0 + 1, y0 + 1, c) * fx) * fy
        }
        return (rgb[0], rgb[1], rgb[2])
    }

    func render(_ K: Intrinsics, rotation R: Mat3, gain: Double = 1) -> CGImage {
        var out = [UInt8](repeating: 255, count: K.width * K.height * 4)
        out.withUnsafeMutableBufferPointer { buf in
            let base = buf.baseAddress!
            DispatchQueue.concurrentPerform(iterations: K.height) { v in
                for u in 0..<K.width {
                    let (r, g, b) = sample((R * K.ray(u: Double(u), v: Double(v))).normalized)
                    let o = (v * K.width + u) * 4
                    base[o] = UInt8(min(255, r * gain)); base[o + 1] = UInt8(min(255, g * gain)); base[o + 2] = UInt8(min(255, b * gain))
                }
            }
        }
        let ctx = CGContext(data: &out, width: K.width, height: K.height, bitsPerComponent: 8, bytesPerRow: K.width * 4,
                            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        return ctx.makeImage()!
    }
}

/// Camera-to-world rotation looking along `forward`, upright, rolled by `roll` radians.
func lookRotation(_ forward: Vec3, yaw: Double, roll: Double = 0) -> Mat3 {
    var upRef = Vec3(0, 1, 0)
    if abs(forward.y) > 0.99 { upRef = Equirect.direction(lon: yaw, lat: 0) * (forward.y > 0 ? 1 : -1) }
    var right = forward.cross(upRef).normalized
    var up = right.cross(forward).normalized
    (right, up) = (right * cos(roll) + up * sin(roll), up * cos(roll) - right * sin(roll))
    return Mat3(columns: right, up, forward * -1)
}

func writeJPEG(_ image: CGImage, _ url: URL, quality: Double = 0.9) {
    let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.jpeg.identifier as CFString, 1, nil)!
    CGImageDestinationAddImage(dest, image, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
    guard CGImageDestinationFinalize(dest) else { fatalError("Cannot write \(url.path)") }
}

func capture(panorama: String, out: URL) throws {
    let pano = Equirectangular(panorama)
    try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
    // Portrait phone photo, about 50° × 64°.
    let K = Intrinsics(fx: 1560, fy: 1560, cx: 719.5, cy: 959.5, width: 1440, height: 1920)
    let plan = CapturePlan(horizontalFOV: K.horizontalFOV, verticalFOV: K.verticalFOV)
    var rng = SystemRandomNumberGenerator()
    func jitter(_ degrees: Double) -> Double { Double.random(in: -degrees...degrees, using: &rng) * .pi / 180 }

    var shots: [[String: Any]] = []
    for t in plan.targets {
        // Aimed within ~1.5° of the dot, slightly rolled, ±6% exposure; the recorded sensor
        // pose is off by ~0.5° so the stitcher has to align the photos itself.
        let forward = Equirect.direction(lon: t.yaw + jitter(1.5), lat: t.pitch + jitter(1.5)).normalized
        let R = lookRotation(forward, yaw: t.yaw, roll: jitter(3))
        let name = "shot-\(t.id).jpg"
        writeJPEG(pano.render(K, rotation: R, gain: 1 + Double.random(in: -0.06...0.06)), out.appendingPathComponent(name))
        let sensor = Mat3.rotation(Vec3(jitter(0.5), jitter(0.5), jitter(0.5))) * R
        shots.append(["id": UUID().uuidString, "targetID": t.id, "image": name,
                      "intrinsics": ["fx": K.fx, "fy": K.fy, "cx": K.cx, "cy": K.cy, "width": K.width, "height": K.height],
                      "rotation": (0..<9).map { sensor[$0 / 3, $0 % 3] }, "position": [0.0, 0.0, 0.0]])
    }
    let manifest: [String: Any] = ["version": 1, "appVersion": "screenshots",
                                   "created": ISO8601DateFormatter().string(from: Date()),
                                   "shots": shots, "scenePoints": [Float]()]
    try JSONSerialization.data(withJSONObject: manifest, options: .prettyPrinted)
        .write(to: out.appendingPathComponent("manifest.json"))
    // Marks the capture as interrupted, so the app stitches it at launch.
    try Data("0".utf8).write(to: out.appendingPathComponent("pending"))
    print("\(plan.targets.count) photos written to \(out.path)")
}

func view(panorama: String, out: URL, yaw: Double, pitch: Double, width: Int, height: Int, vfov: Double) {
    let f = Double(height) / 2 / tan(vfov * .pi / 360)
    let K = Intrinsics(fx: f, fy: f, cx: Double(width) / 2 - 0.5, cy: Double(height) / 2 - 0.5, width: width, height: height)
    let yawRad = yaw * .pi / 180
    let R = lookRotation(Equirect.direction(lon: yawRad, lat: pitch * .pi / 180), yaw: yawRad)
    writeJPEG(Equirectangular(panorama).render(K, rotation: R), out)
}

// MARK: App Store frames

func frame(rawDir: URL, outDir: URL, captions: URL, language: String) throws {
    let all = try JSONDecoder().decode([String: [String: [String]]].self, from: Data(contentsOf: captions))
    guard let texts = all[language] else { fatalError("No captions for \(language)") }
    try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)
    let W = 1320, H = 2868
    for (name, lines) in texts.sorted(by: { $0.key < $1.key }) {
        guard let raw = NSImage(contentsOf: rawDir.appendingPathComponent("\(name).png")) else {
            print("missing \(name).png, skipped"); continue
        }
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: W, pixelsHigh: H, bitsPerSample: 8,
                                   samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                   colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        rep.size = NSSize(width: W, height: H)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        let canvas = NSRect(x: 0, y: 0, width: W, height: H)
        NSGradient(colors: [NSColor(red: 0.10, green: 0.10, blue: 0.12, alpha: 1),
                            NSColor(red: 0.02, green: 0.02, blue: 0.03, alpha: 1)])!.draw(in: canvas, angle: -90)
        // Warm glow behind the headline (the app's orange accent).
        NSGradient(colors: [NSColor.systemOrange.withAlphaComponent(0.35), NSColor.systemOrange.withAlphaComponent(0)])!
            .draw(fromCenter: NSPoint(x: W / 2, y: H - 260), radius: 0, toCenter: NSPoint(x: W / 2, y: H - 260), radius: 900, options: [])

        let center = NSMutableParagraphStyle(); center.alignment = .center
        let title = NSAttributedString(string: lines[0], attributes: [
            .font: NSFont.systemFont(ofSize: 104, weight: .bold), .foregroundColor: NSColor.white, .paragraphStyle: center])
        title.draw(with: NSRect(x: 70, y: H - 330, width: W - 140, height: 240), options: [.usesLineFragmentOrigin])
        if lines.count > 1 {
            let sub = NSAttributedString(string: lines[1], attributes: [
                .font: NSFont.systemFont(ofSize: 54, weight: .medium),
                .foregroundColor: NSColor.white.withAlphaComponent(0.72), .paragraphStyle: center])
            sub.draw(with: NSRect(x: 90, y: H - 470, width: W - 180, height: 140), options: [.usesLineFragmentOrigin])
        }

        // The screenshot in a simple phone outline.
        let phoneW = 1040.0, phoneH = phoneW * Double(raw.size.height / raw.size.width)
        let phone = NSRect(x: (Double(W) - phoneW) / 2, y: -phoneH * 0.16, width: phoneW, height: phoneH)
        let bezel = phone.insetBy(dx: -22, dy: -22)
        let shadow = NSShadow(); shadow.shadowBlurRadius = 60; shadow.shadowColor = .black.withAlphaComponent(0.7)
        NSGraphicsContext.saveGraphicsState()
        shadow.set()
        NSColor(white: 0.08, alpha: 1).setFill()
        NSBezierPath(roundedRect: bezel, xRadius: 150, yRadius: 150).fill()
        NSGraphicsContext.restoreGraphicsState()
        NSColor(white: 0.32, alpha: 1).setStroke()
        let rim = NSBezierPath(roundedRect: bezel.insetBy(dx: 3, dy: 3), xRadius: 147, yRadius: 147)
        rim.lineWidth = 6; rim.stroke()
        NSGraphicsContext.saveGraphicsState()
        NSBezierPath(roundedRect: phone, xRadius: 128, yRadius: 128).addClip()
        raw.draw(in: phone)
        NSGraphicsContext.restoreGraphicsState()

        NSGraphicsContext.restoreGraphicsState()
        // App Store Connect rejects screenshots with an alpha channel: flatten to RGB.
        let flat = CGContext(data: nil, width: W, height: H, bitsPerComponent: 8, bytesPerRow: 0,
                             space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        flat.draw(rep.cgImage!, in: CGRect(x: 0, y: 0, width: W, height: H))
        let url = outDir.appendingPathComponent("\(name).png")
        let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(dest, flat.makeImage()!, nil)
        guard CGImageDestinationFinalize(dest) else { fatalError("Cannot write \(url.path)") }
        print("framed \(url.path)")
    }
}

let args = CommandLine.arguments
switch args.count > 1 ? args[1] : "" {
case "capture" where args.count == 4:
    try capture(panorama: args[2], out: URL(fileURLWithPath: args[3]))
case "view" where args.count == 9:
    view(panorama: args[2], out: URL(fileURLWithPath: args[3]), yaw: Double(args[4])!, pitch: Double(args[5])!,
         width: Int(args[6])!, height: Int(args[7])!, vfov: Double(args[8])!)
case "frame" where args.count == 6:
    try frame(rawDir: URL(fileURLWithPath: args[2]), outDir: URL(fileURLWithPath: args[3]),
              captions: URL(fileURLWithPath: args[4]), language: args[5])
default:
    print("usage: screenshot-tool capture|view|frame … (see the comment in main.swift)")
    exit(1)
}
