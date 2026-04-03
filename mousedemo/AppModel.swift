//
//  AppModel.swift
//  mousedemo
//
//  Implements the "Perspective Cursor" approach from:
//  "Perspective and Geometry Approaches to Mouse Cursor Control in SAR"
//  (Kim, Joshi, Vogel — CHI '23)
//
//  The controller stick adjusts the azimuth/elevation of a ray cast from
//  the user's head. The cursor appears wherever that ray intersects a surface.

import SwiftUI
import RealityKit
import ARKit
import GameController

@MainActor
@Observable
class AppModel {

    var immersiveSpaceOpen = false

    // MARK: - Scene References

    var sceneRoot: Entity?
    var cursorEntity: ModelEntity?
    var rayVisualizerEntity: ModelEntity?
    var surfaceEntities: [ModelEntity] = []

    // MARK: - Perspective Cursor State

    /// The locked cursor position and surface normal in world space.
    /// Only updated when the stick is actively moving.
    var cursorWorldPos: SIMD3<Float>? = nil
    var cursorWorldNormal: SIMD3<Float> = SIMD3<Float>(0, 1, 0)

    /// The aiming direction used when the stick is moving (world space).
    /// Stored so we can continue rotating from where we left off.
    var aimDirection: SIMD3<Float> = SIMD3<Float>(0, 0, -1)

    /// Whether the aim direction has been initialized from the head pose.
    var rayInitialized = false

    /// How fast the stick rotates the ray (radians/sec at full deflection).
    let rayRotationSpeed: Float = 1.2
    let fineRotationSpeed: Float = 0.2
    var fineMode = false

    /// Last known head transform from ARKit.
    var headTransform: simd_float4x4 = matrix_identity_float4x4
    var hasValidHeadPose = false

    /// For HUD display: approximate azimuth/elevation for readout.
    var rayAzimuth: Float = 0
    var rayElevation: Float = 0

    /// Name of the surface the ray last hit (for HUD display).
    var lastHitSurface: String = "---"

    // MARK: - Controller State

    var stickX: Float = 0
    var stickY: Float = 0
    var stickWasIdle = true   // tracks whether stick was idle last frame
    var controllerConnected = false

    // MARK: - Tracking

    private var gameLoopTask: Task<Void, Never>?
    private var arSession: ARKitSession?
    private var worldTracking: WorldTrackingProvider?
    private var controllerObservers: [Any] = []

    // MARK: - Lifecycle

    func startSession() {
        setupControllerInput()
        startARKit()
        startGameLoop()
    }

    func stopSession() {
        gameLoopTask?.cancel()
        gameLoopTask = nil
        arSession?.stop()
        arSession = nil
        worldTracking = nil
        controllerObservers.removeAll()
        resetState()
    }

    private func resetState() {
        surfaceEntities.removeAll()
        controllerConnected = false
        stickX = 0
        stickY = 0
        cursorWorldPos = nil
        cursorWorldNormal = SIMD3<Float>(0, 1, 0)
        aimDirection = SIMD3<Float>(0, 0, -1)
        rayInitialized = false
        hasValidHeadPose = false
        rayAzimuth = 0
        rayElevation = 0
        lastHitSurface = "---"
    }

    // MARK: - ARKit (Head Tracking)

    private func startARKit() {
        let session = ARKitSession()
        let worldProvider = WorldTrackingProvider()
        arSession = session
        worldTracking = worldProvider

        Task {
            do {
                try await session.run([worldProvider])
                print("[ARKit] World tracking started")
            } catch {
                print("[ARKit] Failed to start: \(error)")
            }
        }
    }

    private func updateHeadPose() {
        guard let worldTracking else { return }
        guard let anchor = worldTracking.queryDeviceAnchor(atTimestamp: CACurrentMediaTime()) else {
            return
        }
        headTransform = anchor.originFromAnchorTransform
        hasValidHeadPose = true
    }

    // MARK: - Controller Input

    private func setupControllerInput() {
        let connectObs = NotificationCenter.default.addObserver(
            forName: .GCControllerDidConnect, object: nil, queue: .main
        ) { [weak self] note in
            if let controller = note.object as? GCController {
                Task { @MainActor in self?.configureController(controller) }
            }
        }
        controllerObservers.append(connectObs)

        let disconnectObs = NotificationCenter.default.addObserver(
            forName: .GCControllerDidDisconnect, object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                print("[Controller] Disconnected")
                self?.controllerConnected = false
            }
        }
        controllerObservers.append(disconnectObs)

        if let controller = GCController.controllers().first {
            configureController(controller)
        }
    }

    private func configureController(_ controller: GCController) {
        controllerConnected = true
        print("[Controller] Connected: \(controller.productCategory) — vendor: \(controller.vendorName ?? "unknown")")

        guard let gamepad = controller.extendedGamepad else {
            print("[Controller] No extended gamepad profile")
            return
        }

        gamepad.leftThumbstick.valueChangedHandler = { [weak self] _, xValue, yValue in
            Task { @MainActor [weak self] in
                self?.stickX = xValue
                self?.stickY = yValue
            }
        }

        gamepad.buttonA.pressedChangedHandler = { [weak self] _, _, pressed in
            Task { @MainActor [weak self] in
                guard let self else { return }
                print("[Button A] \(pressed ? "DOWN" : "UP")  hit: \(self.lastHitSurface)")
            }
        }

        // Right shoulder = fine aiming mode (hold)
        gamepad.rightShoulder.pressedChangedHandler = { [weak self] _, _, pressed in
            Task { @MainActor [weak self] in
                self?.fineMode = pressed
            }
        }

        // B button resets ray to wherever you're currently looking
        gamepad.buttonB.pressedChangedHandler = { [weak self] _, _, pressed in
            if pressed {
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    self.aimDirection = self.headForwardVector()
                    let headPos = self.headPosition()
                    if let (pos, normal, name) = self.raycastScene(origin: headPos, direction: self.aimDirection) {
                        self.cursorWorldPos = pos
                        self.cursorWorldNormal = normal
                        self.lastHitSurface = name
                    }
                    print("[Button B] Ray reset to current head forward")
                }
            }
        }
    }

    // MARK: - Game Loop

    private func startGameLoop() {
        gameLoopTask = Task { [weak self] in
            var lastTime = CACurrentMediaTime()
            while !Task.isCancelled {
                let now = CACurrentMediaTime()
                let dt = Float(now - lastTime)
                lastTime = now

                self?.updateFrame(dt: dt)
                try? await Task.sleep(for: .milliseconds(16))
            }
        }
    }

    private func updateFrame(dt: Float) {
        // 1. Update head pose from ARKit
        updateHeadPose()

        guard hasValidHeadPose else { return }

        let headPos = headPosition()

        // Initialize aim direction from head forward on first valid frame
        if !rayInitialized {
            aimDirection = headForwardVector()
            rayInitialized = true
            // Do an initial raycast to place the cursor
            if let (pos, normal, name) = raycastScene(origin: headPos, direction: aimDirection) {
                cursorWorldPos = pos
                cursorWorldNormal = normal
                lastHitSurface = name
            }
            print("[Ray] Initialized")
        }

        // 2. Only move the cursor when the stick is active
        let dx = abs(stickX) > 0.1 ? stickX : 0
        let dy = abs(stickY) > 0.1 ? stickY : 0
        let stickActive = dx != 0 || dy != 0

        if stickActive {
            // When stick starts moving after being idle, re-anchor the aim direction
            // from the current head position toward the cursor's last known position.
            // This prevents the cursor from jumping after the user moves their head.
            if stickWasIdle, let cursorPos = cursorWorldPos {
                let toCursor = cursorPos - headPos
                if length(toCursor) > 0.01 {
                    aimDirection = normalize(toCursor)
                }
            }

            let headRight = headRightVector()
            let headUp = headUpVector()
            let speed = fineMode ? fineRotationSpeed : rayRotationSpeed

            if dx != 0 {
                aimDirection = rotateVector(
                    aimDirection, around: headUp, by: -dx * speed * dt
                )
            }
            if dy != 0 {
                aimDirection = rotateVector(
                    aimDirection, around: headRight, by: dy * speed * dt
                )
            }
            aimDirection = normalize(aimDirection)

            // Raycast from current head position along the aim direction
            if let (pos, normal, name) = raycastScene(origin: headPos, direction: aimDirection) {
                cursorWorldPos = pos
                cursorWorldNormal = normal
                lastHitSurface = name
            }
        }

        stickWasIdle = !stickActive

        // Update HUD readout
        let headFwd = headForwardVector()
        rayAzimuth = atan2(dot(aimDirection, headRightVector()), dot(aimDirection, headFwd))
        rayElevation = asin(max(-1, min(1, dot(aimDirection, headUpVector()))))

        // 3. Place cursor at its locked world position (doesn't move unless stick is active)
        if let pos = cursorWorldPos {
            cursorEntity?.position = pos + cursorWorldNormal * 0.002
            cursorEntity?.isEnabled = true
            orientCursor(normal: cursorWorldNormal)
        }

        // 4. Always draw the ray visualizer from the head to show where it's aiming
        updateRayVisualizer(origin: headPos, direction: aimDirection)
    }

    // MARK: - Head Pose Helpers

    private func headPosition() -> SIMD3<Float> {
        SIMD3<Float>(headTransform.columns.3.x, headTransform.columns.3.y, headTransform.columns.3.z)
    }

    private func headForwardVector() -> SIMD3<Float> {
        normalize(SIMD3<Float>(-headTransform.columns.2.x, -headTransform.columns.2.y, -headTransform.columns.2.z))
    }

    private func headRightVector() -> SIMD3<Float> {
        normalize(SIMD3<Float>(headTransform.columns.0.x, headTransform.columns.0.y, headTransform.columns.0.z))
    }

    private func headUpVector() -> SIMD3<Float> {
        normalize(SIMD3<Float>(headTransform.columns.1.x, headTransform.columns.1.y, headTransform.columns.1.z))
    }

    /// Rodrigues' rotation: rotate vector v around unit axis k by angle theta.
    private func rotateVector(_ v: SIMD3<Float>, around k: SIMD3<Float>, by theta: Float) -> SIMD3<Float> {
        let cosT = cos(theta)
        let sinT = sin(theta)
        return v * cosT + cross(k, v) * sinT + k * dot(k, v) * (1 - cosT)
    }

    // MARK: - Raycasting

    /// Returns (position, normal, entityName) of the nearest hit, or nil.
    private func raycastScene(origin: SIMD3<Float>, direction: SIMD3<Float>) -> (SIMD3<Float>, SIMD3<Float>, String)? {
        guard let sceneRoot else { return nil }

        let results = sceneRoot.scene?.raycast(
            origin: origin,
            direction: direction,
            length: 10.0,
            query: .nearest,
            mask: .all,
            relativeTo: nil
        ) ?? []

        guard let hit = results.first else { return nil }
        let name = hit.entity.name.isEmpty ? "unnamed" : hit.entity.name
        return (hit.position, hit.normal, name)
    }

    // MARK: - Ray Visualizer

    private func updateRayVisualizer(origin: SIMD3<Float>, direction: SIMD3<Float>) {
        guard let ray = rayVisualizerEntity, let cursorPos = cursorWorldPos else {
            rayVisualizerEntity?.isEnabled = false
            return
        }
        ray.isEnabled = true

        // Draw from head to cursor position
        let toTarget = cursorPos - origin
        let rayLength = length(toTarget)
        guard rayLength > 0.01 else { return }

        let dir = normalize(toTarget)
        let midpoint = origin + toTarget * 0.5
        ray.position = midpoint
        ray.scale = SIMD3<Float>(1, rayLength, 1)

        // Orient cylinder's Y axis along the head-to-cursor direction
        let up = SIMD3<Float>(0, 1, 0)
        if abs(dot(dir, up)) > 0.999 {
            ray.orientation = dir.y > 0
                ? simd_quatf(ix: 0, iy: 0, iz: 0, r: 1)
                : simd_quatf(angle: .pi, axis: SIMD3<Float>(1, 0, 0))
        } else {
            let axis = normalize(cross(up, dir))
            let angle = acos(max(-1, min(1, dot(up, dir))))
            ray.orientation = simd_quatf(angle: angle, axis: axis)
        }
    }

    /// Orients the cursor disc so it lies flush against the surface.
    private func orientCursor(normal: SIMD3<Float>) {
        guard let cursor = cursorEntity else { return }
        // The cylinder's natural up is Y. We want Y to align with the surface normal.
        let up = SIMD3<Float>(0, 1, 0)
        if abs(dot(normal, up)) > 0.999 {
            // Normal is nearly vertical — no rotation needed (or 180° flip)
            cursor.orientation = normal.y > 0
                ? simd_quatf(ix: 0, iy: 0, iz: 0, r: 1)
                : simd_quatf(angle: .pi, axis: SIMD3<Float>(1, 0, 0))
        } else {
            let axis = normalize(cross(up, normal))
            let angle = acos(max(-1, min(1, dot(up, normal))))
            cursor.orientation = simd_quatf(angle: angle, axis: axis)
        }
    }
}
