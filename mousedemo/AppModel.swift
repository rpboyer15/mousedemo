//
//  AppModel.swift
//  mousedemo
//

import SwiftUI
import RealityKit
import ARKit
import GameController

@MainActor
@Observable
class AppModel {
    let immersiveSpaceID = "ImmersiveSpace"

    enum ImmersiveSpaceState {
        case closed, inTransition, open
    }

    var immersiveSpaceState = ImmersiveSpaceState.closed

    // MARK: - Table Geometry (meters)

    /// The floor/table entity bounds — cursor is clamped to this area.
    static let tableWidth: Float = 2.0
    static let tableDepth: Float = 1.5
    static let tableThickness: Float = 0.01
    static let tableCenterX: Float = 0
    static let tableCenterZ: Float = -1.5

    static let tableMinX: Float = tableCenterX - tableWidth / 2
    static let tableMaxX: Float = tableCenterX + tableWidth / 2
    static let tableMinZ: Float = tableCenterZ - tableDepth / 2
    static let tableMaxZ: Float = tableCenterZ + tableDepth / 2

    // MARK: - Scene References

    var sceneRoot: Entity?
    var cursorEntity: ModelEntity?
    var floorEntity: ModelEntity?
    var unitEntities: [ModelEntity] = []
    var selectionRectEntity: ModelEntity?

    // MARK: - Selection

    var selectedUnitIDs: Set<ObjectIdentifier> = []
    var highlightedUnit: ModelEntity?

    var selectedCount: Int { selectedUnitIDs.count }
    var totalUnitCount: Int { unitEntities.count }

    func isSelected(_ e: ModelEntity) -> Bool { selectedUnitIDs.contains(ObjectIdentifier(e)) }

    // MARK: - Mouse State

    /// Accumulated yaw/pitch from mouse deltas (radians, world-space).
    var accumulatedYaw: Float = 0
    var accumulatedPitch: Float = -0.785  // ~45° down — aims at table center from ~1.5m height

    let mouseSensitivity: Float = 0.001

    var isMouseDown = false
    var dragStartFloorPos: SIMD3<Float>?
    var currentCursorPos: SIMD3<Float> = .zero

    /// Whether GCMouse was detected (shown in HUD for debugging).
    var mouseConnected = false

    // MARK: - Tracking

    private var arSession: ARKitSession?
    private var worldTracking: WorldTrackingProvider?
    private var gameLoopTask: Task<Void, Never>?
    private var mouseObservers: [Any] = []

    // MARK: - Lifecycle

    func startSession() {
        setupMouseInput()
        startGameLoop()
    }

    func stopSession() {
        gameLoopTask?.cancel()
        gameLoopTask = nil
        arSession?.stop()
        arSession = nil
        worldTracking = nil
        mouseObservers.removeAll()
        resetState()
    }

    private func resetState() {
        unitEntities.removeAll()
        selectedUnitIDs.removeAll()
        highlightedUnit = nil
        accumulatedYaw = 0
        accumulatedPitch = -0.45
        isMouseDown = false
        dragStartFloorPos = nil
        mouseConnected = false
    }

    // MARK: - Mouse Input (GCMouse)

    private func setupMouseInput() {
        let connectObs = NotificationCenter.default.addObserver(
            forName: .GCMouseDidConnect, object: nil, queue: .main
        ) { [weak self] note in
            if let mouse = note.object as? GCMouse {
                Task { @MainActor in self?.configureMouse(mouse) }
            }
        }
        mouseObservers.append(connectObs)

        let disconnectObs = NotificationCenter.default.addObserver(
            forName: .GCMouseDidDisconnect, object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.mouseConnected = false }
        }
        mouseObservers.append(disconnectObs)

        if let mouse = GCMouse.current {
            configureMouse(mouse)
        }
    }

    private func configureMouse(_ mouse: GCMouse) {
        mouseConnected = true

        mouse.mouseInput?.mouseMovedHandler = { [weak self] _, deltaX, deltaY in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.accumulatedYaw -= deltaX * self.mouseSensitivity
                self.accumulatedPitch = max(-1.4, min(0.1,
                    self.accumulatedPitch + deltaY * self.mouseSensitivity
                ))
            }
        }

        mouse.mouseInput?.leftButton.pressedChangedHandler = { [weak self] _, _, pressed in
            Task { @MainActor [weak self] in
                guard let self else { return }
                if pressed { self.handleMouseDown() } else { self.handleMouseUp() }
            }
        }
    }

    // MARK: - Click / Drag

    private func handleMouseDown() {
        isMouseDown = true
        dragStartFloorPos = currentCursorPos
    }

    private func handleMouseUp() {
        guard isMouseDown else { return }
        isMouseDown = false

        let dragDist: Float
        if let start = dragStartFloorPos {
            dragDist = length(currentCursorPos - start)
        } else {
            dragDist = 0
        }

        if dragDist < 0.03 {
            if let unit = highlightedUnit {
                toggleSelection(unit)
            } else {
                clearSelection()
            }
        } else if let start = dragStartFloorPos {
            clearSelection()
            let minX = min(start.x, currentCursorPos.x)
            let maxX = max(start.x, currentCursorPos.x)
            let minZ = min(start.z, currentCursorPos.z)
            let maxZ = max(start.z, currentCursorPos.z)
            for unit in unitEntities {
                let pos = unit.position(relativeTo: nil)
                if pos.x >= minX && pos.x <= maxX && pos.z >= minZ && pos.z <= maxZ {
                    selectUnit(unit)
                }
            }
        }

        selectionRectEntity?.isEnabled = false
        dragStartFloorPos = nil
    }

    // MARK: - Game Loop

    private func startGameLoop() {
        gameLoopTask = Task { [weak self] in
            guard let self else { return }

            let session = ARKitSession()
            let tracking = WorldTrackingProvider()
            do {
                try await session.run([tracking])
            } catch {
                print("[WarTable] World tracking failed: \(error)")
                return
            }
            self.arSession = session
            self.worldTracking = tracking

            while !Task.isCancelled {
                self.updateFrame()
                try? await Task.sleep(for: .milliseconds(16))
            }
        }
    }

    private func updateFrame() {
        guard let ray = computeRay() else { return }
        performRaycast(origin: ray.origin, direction: ray.direction)

        if isMouseDown, let start = dragStartFloorPos {
            updateSelectionRect(from: start, to: currentCursorPos)
        }
    }

    // MARK: - Ray Computation

    private func computeRay() -> (origin: SIMD3<Float>, direction: SIMD3<Float>)? {
        guard let anchor = worldTracking?.queryDeviceAnchor(atTimestamp: CACurrentMediaTime()) else {
            return nil
        }

        let t = anchor.originFromAnchorTransform
        let origin = SIMD3<Float>(t.columns.3.x, t.columns.3.y, t.columns.3.z)

        // World-space direction from accumulated mouse deltas
        let baseForward = SIMD3<Float>(0, 0, -1)
        let yawQ = simd_quatf(angle: accumulatedYaw, axis: SIMD3<Float>(0, 1, 0))
        let pitchQ = simd_quatf(angle: accumulatedPitch, axis: SIMD3<Float>(1, 0, 0))
        let direction = normalize(yawQ.act(pitchQ.act(baseForward)))

        return (origin: origin, direction: direction)
    }

    // MARK: - Raycasting

    private func performRaycast(origin: SIMD3<Float>, direction: SIMD3<Float>) {
        guard let scene = sceneRoot?.scene else { return }

        let results = scene.raycast(
            origin: origin,
            direction: direction,
            length: 50,
            query: .nearest,
            mask: .default,
            relativeTo: nil
        )

        var hitPos: SIMD3<Float>?

        if let hit = results.first {
            hitPos = hit.position

            if let hitModel = hit.entity as? ModelEntity, hitModel.name.hasPrefix("unit_") {
                setHighlight(hitModel)
            } else {
                clearHighlight()
            }
        } else {
            // Fallback: intersect Y=0 plane
            if direction.y < -0.001 {
                let param = -origin.y / direction.y
                if param > 0 {
                    hitPos = origin + direction * param
                }
            }
            clearHighlight()
        }

        if var pos = hitPos {
            // Clamp cursor to table bounds
            pos.x = max(Self.tableMinX, min(Self.tableMaxX, pos.x))
            pos.z = max(Self.tableMinZ, min(Self.tableMaxZ, pos.z))
            pos.y = max(pos.y, Self.tableThickness / 2 + 0.003)

            currentCursorPos = pos
            cursorEntity?.position = pos
            cursorEntity?.isEnabled = true
        }
    }

    // MARK: - Highlight

    private func setHighlight(_ entity: ModelEntity) {
        if highlightedUnit === entity { return }
        clearHighlight()
        highlightedUnit = entity
        entity.transform.scale = SIMD3<Float>(repeating: 1.25)

        var mat = SimpleMaterial()
        mat.color = .init(tint: isSelected(entity) ? .systemGreen : .systemYellow)
        mat.metallic = .init(floatLiteral: 0.9)
        mat.roughness = .init(floatLiteral: 0.2)
        entity.model?.materials = [mat]
    }

    private func clearHighlight() {
        guard let unit = highlightedUnit else { return }
        highlightedUnit = nil
        unit.transform.scale = SIMD3<Float>(repeating: 1.0)
        applyUnitMaterial(unit)
    }

    // MARK: - Selection

    func selectUnit(_ entity: ModelEntity) {
        guard !isSelected(entity) else { return }
        selectedUnitIDs.insert(ObjectIdentifier(entity))
        applyUnitMaterial(entity)
    }

    func deselectUnit(_ entity: ModelEntity) {
        selectedUnitIDs.remove(ObjectIdentifier(entity))
        applyUnitMaterial(entity)
    }

    func toggleSelection(_ entity: ModelEntity) {
        if isSelected(entity) { deselectUnit(entity) } else { selectUnit(entity) }
    }

    func clearSelection() {
        for unit in unitEntities where isSelected(unit) { deselectUnit(unit) }
    }

    // MARK: - Selection Rectangle

    private func updateSelectionRect(from start: SIMD3<Float>, to end: SIMD3<Float>) {
        guard let rect = selectionRectEntity else { return }
        let w = max(abs(end.x - start.x), 0.001)
        let d = max(abs(end.z - start.z), 0.001)
        let cx = (start.x + end.x) / 2
        let cz = (start.z + end.z) / 2

        var mat = UnlitMaterial()
        mat.color = .init(tint: .systemGreen.withAlphaComponent(0.2))
        rect.model = ModelComponent(
            mesh: .generateBox(width: w, height: 0.003, depth: d),
            materials: [mat]
        )
        rect.position = SIMD3<Float>(cx, Self.tableThickness / 2 + 0.002, cz)
        rect.isEnabled = true
    }

    // MARK: - Materials

    private func applyUnitMaterial(_ entity: ModelEntity) {
        var mat = SimpleMaterial()
        mat.color = .init(tint: isSelected(entity) ? .systemGreen : .systemBlue)
        mat.metallic = .init(floatLiteral: 0.8)
        mat.roughness = .init(floatLiteral: 0.3)
        entity.model?.materials = [mat]
    }
}
