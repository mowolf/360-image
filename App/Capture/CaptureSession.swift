import ARKit
import AVFoundation
import Observation
import PanoramaCore
import RealityKit
import SwiftUI
import UIKit

struct CapturedShot: Identifiable, Sendable {
    let id: UUID
    let targetID: Int
    let url: URL
    let intrinsics: Intrinsics
    let rotation: Mat3
    /// Camera position (ARKit world, metres).
    let position: Vec3
    /// LiDAR depth saved next to the photo (Pro models), used for parallax compensation.
    let depthURL: URL?
    /// Monocular relative depth (Depth Anything V2), all devices.
    let relativeDepthURL: URL?
    /// GPS position + camera heading at capture time (if location access was granted).
    var location: ShotLocation? = nil
    /// Merged scene radiance (16-bit log PNG) and the shot's auto exposure (duration × ISO).
    var hdrURL: URL? = nil
    var exposureValue: Double? = nil
}

/// Drives the guided capture: tracks the phone's orientation with ARKit, decides which
/// target dot to show next, auto-captures when the phone is held steady on the dot,
/// and pins each captured photo into the AR scene so the user sees the sphere fill up.
@Observable
final class CaptureSession: NSObject, ARSessionDelegate {
    // MARK: Published UI state
    enum Phase: Equatable { case starting, capturing, complete, failed(String) }

    var phase: Phase = .starting
    var shots: [CapturedShot] = []
    var totalTargets = 0
    /// Screen position of the active target (nil when off-screen).
    var targetPoint: CGPoint?
    /// Direction (radians, screen space) towards an off-screen target.
    var arrowAngle: Double?
    /// Faint dots for remaining targets that are on-screen.
    var otherPoints: [CGPoint] = []
    var holdProgress: Double = 0
    var isAligned = false
    var hint = String(localized: "Hold your phone upright")
    var isCapturingPhoto = false
    var trackingMessage: String?
    /// True when the phone has moved away from where the first photos were taken.
    var driftWarning = false
    /// Where the phone is relative to its spot, in screen terms (metres): x = right,
    /// y = up, z = away from the user. nil while the phone is close enough.
    var driftOffset: SIMD3<Double>?

    // MARK: Internals
    @ObservationIgnored let arView: ARView
    @ObservationIgnored private var plan: CapturePlan?
    @ObservationIgnored private var baseYaw: Double = 0
    @ObservationIgnored private var capturedTargets: Set<Int> = []
    @ObservationIgnored private var activeTarget: CaptureTarget?
    @ObservationIgnored private var lastForward: Vec3?
    @ObservationIgnored private var lastTimestamp: TimeInterval = 0
    @ObservationIgnored private var holdTime: Double = 0
    @ObservationIgnored private var previewAnchors: [UUID: AnchorEntity] = [:]
    @ObservationIgnored private var exposureLocked = false
    @ObservationIgnored private let haptics = UIImpactFeedbackGenerator(style: .medium)
    @ObservationIgnored let sessionDirectory: URL
    /// Mean position of the photos taken so far (the panorama's centre).
    @ObservationIgnored private var anchorPosition: Vec3?
    @ObservationIgnored private var holdingScreen = false
    /// Set by `stop()`: a burst still in flight must not add a shot after the hand-off.
    @ObservationIgnored private var stopped = false
    @ObservationIgnored let locationRecorder = LocationRecorder()
    /// While true (e.g. the intro card is shown) nothing is captured automatically.
    var guidancePaused = false
    @ObservationIgnored private var videoFrameWaiter: (Int, CheckedContinuation<ARFrame?, Never>)?
    @ObservationIgnored private var featurePoints: [UInt64: SIMD3<Float>] = [:]
    @ObservationIgnored private var frameCounter = 0
    @ObservationIgnored private let processingQueue = DispatchQueue(label: "pano.shot-processing", qos: .userInitiated)
    @ObservationIgnored private let processingGroup = DispatchGroup()
    /// Exposure bracketing per target (HDR); can be turned off in Settings for faster capture.
    var hdrBracketing: Bool { UserDefaults.standard.object(forKey: Settings.hdrBracketing) as? Bool ?? true }

    // Tuning
    private let alignTolerance = 3.5.radians
    private let rollTolerance = 15.0.radians
    private let maxAngularSpeed = 12.0.radians   // per second
    private let holdDuration = 0.45               // seconds
    private let photoMaxLongSide = 2048
    private let driftWarnDistance = 0.10
    private let maxFeaturePoints = 40_000

    override init() {
        arView = ARView(frame: .zero, cameraMode: .ar, automaticallyConfigureSession: false)
        sessionDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent("capture-\(UUID().uuidString)", isDirectory: true)
        super.init()
        try? FileManager.default.createDirectory(at: sessionDirectory, withIntermediateDirectories: true)
        arView.renderOptions = [.disableMotionBlur, .disableDepthOfField, .disableCameraGrain, .disableGroundingShadows]
        arView.session.delegate = self
    }

    @MainActor
    func start() {
        guard ARWorldTrackingConfiguration.isSupported else {
            phase = .failed(String(localized: "This device does not support ARKit world tracking."))
            return
        }
        let config = ARWorldTrackingConfiguration()
        config.worldAlignment = .gravity
        config.planeDetection = []
        config.environmentTexturing = .none
        if let format = ARWorldTrackingConfiguration.recommendedVideoFormatForHighResolutionFrameCapturing {
            config.videoFormat = format
        }
        // LiDAR depth lets the stitcher undo parallax of nearby objects.
        if ARWorldTrackingConfiguration.supportsFrameSemantics(.smoothedSceneDepth) {
            config.frameSemantics.insert(.smoothedSceneDepth)
        }
        stopped = false
        arView.session.run(config, options: [.resetTracking, .removeExistingAnchors])
        if !holdingScreen {
            holdingScreen = true
            ScreenKeeper.hold()
        }
        locationRecorder.start()
        ScreenKeeper.pinBrightness()
        haptics.prepare()
    }

    @MainActor
    func stop() {
        stopped = true
        if let (_, cont) = videoFrameWaiter {
            videoFrameWaiter = nil
            cont.resume(returning: nil)
        }
        arView.session.pause()
        if holdingScreen {
            holdingScreen = false
            ScreenKeeper.release()
        }
        locationRecorder.stop()
        ScreenKeeper.unpinBrightness()
    }

    func discardFiles() {
        try? FileManager.default.removeItem(at: sessionDirectory)
    }

    private func updateAnchor() {
        anchorPosition = shots.isEmpty ? nil : shots.map(\.position).reduce(Vec3.zero, +) / Double(shots.count)
    }

    func undoLast() {
        guard let last = shots.popLast() else { return }
        updateAnchor()
        deleteFiles(of: last)
        capturedTargets.remove(last.targetID)
        if let anchor = previewAnchors.removeValue(forKey: last.id) {
            arView.scene.removeAnchor(anchor)
        }
        if phase == .complete { phase = .capturing }
        if shots.isEmpty { unlockExposure() }
    }

    @MainActor
    func restart() {
        for s in shots { deleteFiles(of: s) }
        for a in previewAnchors.values { arView.scene.removeAnchor(a) }
        previewAnchors.removeAll()
        shots.removeAll()
        anchorPosition = nil
        featurePoints.removeAll()
        capturedTargets.removeAll()
        plan = nil
        phase = .starting
        unlockExposure()
        start()
    }

    /// Removes every file of a shot. Runs on the (serial) processing queue so it happens after
    /// the shot's own merge has written them, and inside the group so a hand-off waits for it.
    private func deleteFiles(of shot: CapturedShot) {
        let files = [shot.url, shot.depthURL, shot.relativeDepthURL, shot.hdrURL,
                     shot.url.deletingPathExtension().appendingPathExtension("merge.json")].compactMap { $0 }
        processingQueue.async(group: processingGroup) {
            for url in files { try? FileManager.default.removeItem(at: url) }
        }
    }

    #if DEBUG || SCREENSHOTS
    /// App Store screenshots (Simulator, no ARKit): a capture in progress with the next dot
    /// almost reached.
    @MainActor
    func stageForScreenshot() {
        let plan = CapturePlan(horizontalFOV: 50.radians, verticalFOV: 64.radians)
        let K = Intrinsics(fx: 1, fy: 1, cx: 0, cy: 0, width: 1, height: 1)
        shots = plan.targets.prefix(11).map {
            CapturedShot(id: UUID(), targetID: $0.id, url: sessionDirectory.appendingPathComponent("\($0.id).jpg"),
                         intrinsics: K, rotation: .identity, position: .zero, depthURL: nil, relativeDepthURL: nil)
        }
        totalTargets = plan.targets.count
        phase = .capturing
        let b = UIScreen.main.bounds
        targetPoint = CGPoint(x: b.midX + 9, y: b.midY - 6)
        isAligned = true
        holdProgress = 0.62
        otherPoints = [CGPoint(x: b.minX + 34, y: b.midY - 40), CGPoint(x: b.maxX - 30, y: b.midY + 20),
                       CGPoint(x: b.midX - 60, y: b.minY + 150), CGPoint(x: b.midX + 90, y: b.maxY - 190)]
        hint = String(localized: "Hold still…")
    }
    #endif

    // MARK: ARSessionDelegate

    func session(_ session: ARSession, didUpdate frame: ARFrame) {
        if let (skip, cont) = videoFrameWaiter {
            if skip <= 0 {
                videoFrameWaiter = nil
                cont.resume(returning: frame)
            } else {
                videoFrameWaiter = (skip - 1, cont)
            }
        }
        accumulateFeaturePoints(frame)
        update(with: frame)
    }

    func session(_ session: ARSession, cameraDidChangeTrackingState camera: ARCamera) {
        switch camera.trackingState {
        case .normal: trackingMessage = nil
        case .notAvailable: trackingMessage = String(localized: "Tracking unavailable")
        case .limited(let reason):
            switch reason {
            case .initializing: trackingMessage = String(localized: "Starting… move the phone slightly")
            case .excessiveMotion: trackingMessage = String(localized: "Slow down")
            case .insufficientFeatures: trackingMessage = String(localized: "Point at something with more detail")
            default: trackingMessage = String(localized: "Hold on…")
            }
        @unknown default: trackingMessage = nil
        }
    }

    func session(_ session: ARSession, didFailWithError error: Error) {
        phase = .failed(error.localizedDescription)
    }

    // MARK: Per-frame guidance

    private func update(with frame: ARFrame) {
        let R = Mat3(frame.camera.transform)
        let forward = R * Vec3(0, 0, -1)
        let dt = lastTimestamp > 0 ? frame.timestamp - lastTimestamp : 0
        let speed = (dt > 0 && lastForward != nil) ? lastForward!.angle(to: forward) / dt : 0
        lastForward = forward
        lastTimestamp = frame.timestamp

        if plan == nil {
            guard case .normal = frame.camera.trackingState else { return }
            let res = frame.camera.imageResolution
            let K = Intrinsics(frame.camera.intrinsics, width: Int(res.width), height: Int(res.height))
            // Phone held in portrait: the sensor's long side is vertical.
            plan = CapturePlan(horizontalFOV: K.verticalFOV, verticalFOV: K.horizontalFOV)
            totalTargets = plan!.targets.count
            baseYaw = Equirect.lonLat(forward).lon
            phase = .capturing
        }
        guard let plan, phase == .capturing else {
            targetPoint = nil; arrowAngle = nil; otherPoints = []
            return
        }

        activeTarget = plan.nextTarget(captured: capturedTargets, currentDirection: forward, baseYaw: baseYaw)
        guard let target = activeTarget else {
            phase = .complete
            targetPoint = nil; arrowAngle = nil; otherPoints = []
            return
        }

        let camPos = SIMD3<Float>(frame.camera.transform.columns.3.x, frame.camera.transform.columns.3.y,
                                  frame.camera.transform.columns.3.z)
        let Rt = R.transposed
        func screenPoint(_ dir: Vec3) -> CGPoint? {
            let c = Rt * dir
            if c.z > -0.05 { return nil }
            guard let p = arView.project(camPos + dir.float3 * 2) else { return nil }
            let b = arView.bounds
            return b.insetBy(dx: -30, dy: -30).contains(p) ? p : nil
        }

        let targetDir = target.direction(baseYaw: baseYaw)
        let p = screenPoint(targetDir)
        let inset = arView.bounds.insetBy(dx: 24, dy: 60)
        if let p, inset.contains(p) {
            targetPoint = p
            arrowAngle = nil
        } else {
            targetPoint = nil
            // Portrait: screen right = camera +y, screen down = camera +x.
            let c = Rt * targetDir
            arrowAngle = atan2(c.x, c.y)
        }
        otherPoints = plan.targets
            .filter { $0.id != target.id && !capturedTargets.contains($0.id) }
            .compactMap { screenPoint($0.direction(baseYaw: baseYaw)) }

        // Alignment + roll + steadiness.
        let angleError = forward.angle(to: targetDir)
        let up = Vec3(0, 1, 0)
        let heldUp = R * Vec3(-1, 0, 0)   // top of the phone in portrait
        let heldRight = R * Vec3(0, 1, 0)
        let roll = atan2(up.dot(heldRight), up.dot(heldUp))
        let rollOK = target.isPole || abs(roll) < rollTolerance
        let steady = speed < maxAngularSpeed
        // Parallax guard: the phone should turn around itself, not around the user.
        let position = Vec3(Double(camPos.x), Double(camPos.y), Double(camPos.z))
        // Drift is only advice now: depth-based parallax correction and content-aware seams
        // cope with moderate movement, so photos are never blocked.
        let driftVector = anchorPosition.map { position - $0 } ?? .zero
        driftWarning = driftVector.length > driftWarnDistance
        if driftWarning {
            // Directions the user can follow even when pointing at the floor or ceiling:
            // up/down = gravity, away/right = horizontal, relative to where the user faces.
            var fwd = R * Vec3(0, 0, -1)
            fwd.y = 0
            if fwd.length < 0.3 {
                // Looking straight up/down: the top of the phone points away from the user (down) or towards them.
                fwd = R * Vec3(-1, 0, 0)
                fwd.y = 0
            }
            fwd = fwd.normalized
            let right = fwd.cross(Vec3(0, 1, 0)).normalized
            driftOffset = SIMD3(driftVector.dot(right), driftVector.y, driftVector.dot(fwd))
        } else {
            driftOffset = nil
        }
        isAligned = angleError < alignTolerance && rollOK

        if isCapturingPhoto {
            hint = String(localized: "Hold still…")
        } else if let d = driftOffset, angleError > alignTolerance {
            hint = Self.driftHint(d)
        } else if trackingMessage != nil {
            hint = trackingMessage!
        } else if angleError < alignTolerance * 2.5 && !rollOK {
            hint = roll > 0 ? String(localized: "Rotate the phone clockwise") : String(localized: "Rotate the phone counter-clockwise")
        } else if isAligned && !steady {
            hint = String(localized: "Hold still")
        } else if isAligned {
            hint = String(localized: "Hold still…")
        } else {
            hint = shots.isEmpty ? String(localized: "Point the circle at the dot") : String(localized: "Move to the next dot")
        }

        if isAligned && steady && !isCapturingPhoto && !guidancePaused, case .normal = frame.camera.trackingState {
            holdTime += dt
            holdProgress = min(1, holdTime / holdDuration)
            if holdTime >= holdDuration {
                holdTime = 0
                capture(target: target, fallbackFrame: frame)
            }
        } else if !isCapturingPhoto {
            holdTime = max(0, holdTime - dt * 2)
            holdProgress = min(1, holdTime / holdDuration)
        }
    }

    /// "Move the phone 12 cm left and 6 cm closer" – the way back to the phone's spot.
    static func driftHint(_ d: SIMD3<Double>) -> String {
        var parts: [String] = []
        func cm(_ v: Double) -> Int { Int((abs(v) * 100).rounded()) }
        if abs(d.x) >= 0.04 {
            parts.append(d.x > 0 ? String(localized: "\(cm(d.x)) cm left") : String(localized: "\(cm(d.x)) cm right"))
        }
        if abs(d.y) >= 0.04 {
            parts.append(d.y > 0 ? String(localized: "\(cm(d.y)) cm down") : String(localized: "\(cm(d.y)) cm up"))
        }
        if abs(d.z) >= 0.04 {
            parts.append(d.z > 0 ? String(localized: "\(cm(d.z)) cm closer to you") : String(localized: "\(cm(d.z)) cm further away"))
        }
        if parts.isEmpty { return String(localized: "Keep the phone in one spot and turn around it") }
        let steps = ListFormatter.localizedString(byJoining: parts)
        return String(localized: "Move the phone \(steps) – then turn around it")
    }

    // MARK: Capture

    /// One grabbed camera frame (pixel buffer released as soon as it is converted).
    private struct GrabbedFrame {
        let image: CGImage
        let intrinsics: Intrinsics
        let pose: simd_float4x4
        let exposure: Double
        let depth: ARDepthData?
    }

    /// Captures the burst for one target. Exposure is metered automatically for every
    /// direction (a dark start point must not decide the bright side); the meter reading
    /// (duration × ISO) is recorded so all shots can be put on one brightness scale later.
    /// Two full-resolution frames at that exposure plus −2 EV and −4 EV video frames keep
    /// highlights. Files are merged and written on a background queue.
    private func capture(target: CaptureTarget, fallbackFrame: ARFrame) {
        isCapturingPhoto = true
        lockWhiteBalanceIfNeeded()
        Task { @MainActor in
            let meter = self.currentExposure()
            var frames: [GrabbedFrame] = []
            for _ in 0..<2 {
                if let f = await self.grabHighResolution() { frames.append(f) }
            }
            if frames.isEmpty, let f = self.convert(fallbackFrame, exposure: 1) { frames.append(f) }
            if self.hdrBracketing, !frames.isEmpty, let meter {
                for ev in [-2.0, -4.0] {
                    guard await self.setExposure(ev: ev, base: meter) else { break }
                    if let dark = await self.grabVideoFrame(skip: 3, exposure: pow(2, ev)) { frames.append(dark) }
                }
                self.restoreAutoExposure()
            }
            guard let first = frames.first else {
                self.isCapturingPhoto = false
                return
            }
            let exposureValue = meter.map { CMTimeGetSeconds($0.0) * Double($0.1) }
            self.finishCapture(target: target, frames: frames, preview: first, exposureValue: exposureValue)
        }
    }

    private func grabHighResolution() async -> GrabbedFrame? {
        let session = arView.session
        return await withCheckedContinuation { cont in
            session.captureHighResolutionFrame { [weak self] frame, _ in
                guard let self, let frame else { cont.resume(returning: nil); return }
                DispatchQueue.global(qos: .userInitiated).async {
                    cont.resume(returning: self.convert(frame, exposure: 1))
                }
            }
        }
    }

    /// Waits for a later video frame (after an exposure change has taken effect).
    private func grabVideoFrame(skip: Int, exposure: Double) async -> GrabbedFrame? {
        let frame: ARFrame? = await withCheckedContinuation { cont in
            videoFrameWaiter = (skip, cont)
        }
        guard let frame else { return nil }
        return await withCheckedContinuation { cont in
            DispatchQueue.global(qos: .userInitiated).async {
                cont.resume(returning: self.convert(frame, exposure: exposure))
            }
        }
    }

    private func convert(_ frame: ARFrame, exposure: Double) -> GrabbedFrame? {
        let buffer = frame.capturedImage
        guard let image = ImageSupport.cgImage(from: buffer, maxLongSide: photoMaxLongSide) else { return nil }
        let res = frame.camera.imageResolution
        var K = Intrinsics(frame.camera.intrinsics, width: Int(res.width), height: Int(res.height))
        let bufW = CVPixelBufferGetWidth(buffer), bufH = CVPixelBufferGetHeight(buffer)
        if K.width != bufW || K.height != bufH { K = K.scaled(toWidth: bufW, height: bufH) }
        K = K.scaled(toWidth: image.width, height: image.height)
        return GrabbedFrame(image: image, intrinsics: K, pose: frame.camera.transform, exposure: exposure,
                            depth: frame.smoothedSceneDepth ?? frame.sceneDepth)
    }

    private func finishCapture(target: CaptureTarget, frames: [GrabbedFrame], preview first: GrabbedFrame,
                               exposureValue: Double?) {
        isCapturingPhoto = false
        holdProgress = 0
        guard phase == .capturing, !stopped else { return }
        let id = UUID()
        let url = sessionDirectory.appendingPathComponent("\(id.uuidString).jpg")
        let depthURL = first.depth != nil ? sessionDirectory.appendingPathComponent("\(id.uuidString).depth") : nil
        let relURL = DepthEstimator.shared.isAvailable ? sessionDirectory.appendingPathComponent("\(id.uuidString).rel") : nil
        let pose = first.pose
        let pos = SIMD3<Float>(pose.columns.3.x, pose.columns.3.y, pose.columns.3.z)
        let hdrURL = exposureValue != nil ? sessionDirectory.appendingPathComponent("\(id.uuidString).hdr.png") : nil
        let shot = CapturedShot(id: id, targetID: target.id, url: url, intrinsics: first.intrinsics,
                                rotation: Mat3(pose), position: Vec3(pos), depthURL: depthURL,
                                relativeDepthURL: relURL, location: locationRecorder.snapshot(),
                                hdrURL: hdrURL, exposureValue: exposureValue)
        shots.append(shot)
        capturedTargets.insert(target.id)
        updateAnchor()
        haptics.impactOccurred()

        // Merge + save in the background (serially, to bound memory).
        processingGroup.enter()
        processingQueue.async { [processingGroup] in
            defer { processingGroup.leave() }
            let (merged, radiance, info) = Self.merge(frames, exposureValue: exposureValue)
            ImageSupport.writeJPEG(merged, to: url, quality: 0.93)
            // Scene radiance (16-bit log PNG) for the panorama-wide HDR tone mapping.
            if let hdrURL, let radiance {
                ImageSupport.write16BitPNG(HDRRadiance.encode(radiance), width: radiance.width,
                                           height: radiance.height, to: hdrURL)
            }
            // Diagnostics (requested vs measured exposure ratios etc.), kept with capture data.
            if let info { try? info.write(to: url.deletingPathExtension().appendingPathExtension("merge.json")) }
            if let depthURL, let d = first.depth { _ = DepthIO.write(d, to: depthURL) }
            if let relURL { DepthEstimator.shared.estimate(merged, saveTo: relURL) }
        }

        let preview = ImageSupport.downscaled(first.image, maxLongSide: 512) ?? first.image
        let radius = Float(1.6) - Float(shots.count) * 0.006
        Task { @MainActor in
            if let anchor = await ShotPreviewMesh.makeAnchor(shot: shot, preview: preview,
                                                             cameraPosition: pos, radius: radius) {
                // The shot may have been undone while the texture loaded.
                guard self.shots.contains(where: { $0.id == shot.id }) else { return }
                self.arView.scene.addAnchor(anchor)
                self.previewAnchors[shot.id] = anchor
            }
        }
    }

    /// HDR-merges the burst onto the first frame's geometry. Returns a display image (for
    /// previews and depth estimation), the scene radiance and a JSON report.
    private static func merge(_ frames: [GrabbedFrame], exposureValue: Double?) -> (CGImage, FloatImage?, Data?) {
        let burst = frames.map {
            BurstFrame(image: ImageSupport.floatImage(from: $0.image), intrinsics: $0.intrinsics,
                       rotation: Mat3($0.pose), exposure: $0.exposure)
        }
        let (radiance, report) = ShotMerger.mergeRadiance(burst, reference: 0)
        let display = HighlightCurve.standard.apply(radiance)
        let stats = HDRRadiance.stats(radiance)
        var info: [String: Any] = [
            "requestedExposure": frames.map(\.exposure),
            "measuredExposure": report.exposures,
            "shifts": report.shifts.map { [$0.0, $0.1] },
            "sharpness": report.sharpness,
            "sizes": frames.map { [$0.image.width, $0.image.height] },
            "radianceMedian": stats.median,
            "radianceP999": stats.p999,
        ]
        if let exposureValue { info["exposureValue"] = exposureValue }
        let data = try? JSONSerialization.data(withJSONObject: info, options: [.prettyPrinted])
        return (ImageSupport.cgImage(from: display) ?? frames[0].image, radiance, data)
    }

    /// Resolves once every captured shot has been merged and written to disk.
    func waitForProcessing() async {
        await withCheckedContinuation { cont in
            processingGroup.notify(queue: .main) { cont.resume() }
        }
    }

    /// ARKit's tracked 3D feature points, accumulated over the session (world coordinates).
    var scenePoints: [Vec3] {
        featurePoints.values.map { Vec3(Double($0.x), Double($0.y), Double($0.z)) }
    }

    private func accumulateFeaturePoints(_ frame: ARFrame) {
        frameCounter += 1
        guard frameCounter % 6 == 0, let cloud = frame.rawFeaturePoints else { return }
        for (id, p) in zip(cloud.identifiers, cloud.points) {
            if featurePoints[id] != nil || featurePoints.count < maxFeaturePoints {
                featurePoints[id] = p
            }
        }
    }

    // MARK: Exposure

    /// Locks white balance at the first photo so colours match; exposure stays automatic
    /// (each shot's exposure is recorded instead). Focus stays automatic too.
    private func lockWhiteBalanceIfNeeded() {
        guard !exposureLocked, let device = ARWorldTrackingConfiguration.configurableCaptureDeviceForPrimaryCamera else { return }
        do {
            try device.lockForConfiguration()
            if device.isWhiteBalanceModeSupported(.locked) { device.whiteBalanceMode = .locked }
            device.unlockForConfiguration()
            exposureLocked = true
        } catch {}
    }

    /// The auto-exposure currently in use (duration, ISO).
    private func currentExposure() -> (CMTime, Float)? {
        guard let device = ARWorldTrackingConfiguration.configurableCaptureDeviceForPrimaryCamera else { return nil }
        return (device.exposureDuration, device.iso)
    }

    private func restoreAutoExposure() {
        guard let device = ARWorldTrackingConfiguration.configurableCaptureDeviceForPrimaryCamera,
              device.isExposureModeSupported(.continuousAutoExposure) else { return }
        do {
            try device.lockForConfiguration()
            device.exposureMode = .continuousAutoExposure
            device.unlockForConfiguration()
        } catch {}
    }

    /// Sets a custom exposure `ev` stops relative to `base` (duration, ISO).
    private func setExposure(ev: Double, base: (CMTime, Float)) async -> Bool {
        guard let device = ARWorldTrackingConfiguration.configurableCaptureDeviceForPrimaryCamera,
              device.isExposureModeSupported(.custom) else { return false }
        let format = device.activeFormat
        let minD = CMTimeGetSeconds(format.minExposureDuration)
        let maxD = min(CMTimeGetSeconds(format.maxExposureDuration), 1.0 / 15)
        let target = CMTimeGetSeconds(base.0) * Double(base.1) * pow(2, ev) // duration × ISO
        var duration = max(minD, min(maxD, CMTimeGetSeconds(base.0) * pow(2, ev)))
        var iso = Float(target / duration)
        iso = max(format.minISO, min(format.maxISO, iso))
        duration = max(minD, min(maxD, target / Double(iso)))
        do { try device.lockForConfiguration() } catch { return false }
        return await withCheckedContinuation { cont in
            device.setExposureModeCustom(duration: CMTime(seconds: duration, preferredTimescale: 1_000_000), iso: iso) { _ in
                cont.resume(returning: true)
            }
            device.unlockForConfiguration()
        }
    }

    private func unlockExposure() {
        guard exposureLocked, let device = ARWorldTrackingConfiguration.configurableCaptureDeviceForPrimaryCamera else { return }
        do {
            try device.lockForConfiguration()
            if device.isExposureModeSupported(.continuousAutoExposure) { device.exposureMode = .continuousAutoExposure }
            if device.isWhiteBalanceModeSupported(.continuousAutoWhiteBalance) { device.whiteBalanceMode = .continuousAutoWhiteBalance }
            device.unlockForConfiguration()
            exposureLocked = false
        } catch {}
    }
}
