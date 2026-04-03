//
//  ImmersiveView.swift
//  mousedemo
//
//  Sets up test surfaces for the perspective cursor to raycast against.
//  Surfaces are placed at varying angles, distances, and orientations
//  to exercise the perspective-based approach.

import SwiftUI
import RealityKit

struct ImmersiveView: View {

    @Environment(AppModel.self) private var appModel

    var body: some View {
        RealityView { content in
            let root = Entity()

            // ── Test Surfaces ──

            // 1. Flat table in front of user (1.2m away, waist height)
            let table = makeSurface(
                name: "table",
                width: 1.0, height: 0.01, depth: 0.6,
                color: .init(white: 0.25, alpha: 1),
                position: SIMD3<Float>(0, 0.75, -1.2)
            )
            root.addChild(table)

            // 2. Wall panel directly ahead (2m away, eye height)
            let wallCenter = makeSurface(
                name: "wall_center",
                width: 1.2, height: 0.8, depth: 0.02,
                color: .init(red: 0.15, green: 0.2, blue: 0.3, alpha: 1),
                position: SIMD3<Float>(0, 1.5, -2.0)
            )
            root.addChild(wallCenter)

            // 3. Wall panel to the left (angled 45°)
            let wallLeft = makeSurface(
                name: "wall_left",
                width: 0.8, height: 0.8, depth: 0.02,
                color: .init(red: 0.2, green: 0.15, blue: 0.25, alpha: 1),
                position: SIMD3<Float>(-1.3, 1.5, -1.5),
                rotationY: Float.pi / 4
            )
            root.addChild(wallLeft)

            // 4. Wall panel to the right (angled -45°)
            let wallRight = makeSurface(
                name: "wall_right",
                width: 0.8, height: 0.8, depth: 0.02,
                color: .init(red: 0.25, green: 0.15, blue: 0.15, alpha: 1),
                position: SIMD3<Float>(1.3, 1.5, -1.5),
                rotationY: -Float.pi / 4
            )
            root.addChild(wallRight)

            // 5. Angled ramp on the table (oblique surface, 30° tilt)
            let ramp = makeSurface(
                name: "ramp",
                width: 0.4, height: 0.01, depth: 0.4,
                color: .init(red: 0.1, green: 0.3, blue: 0.15, alpha: 1),
                position: SIMD3<Float>(0.3, 0.85, -1.1),
                rotationX: -Float.pi / 6
            )
            root.addChild(ramp)

            // 6. Floor area
            let floor = makeSurface(
                name: "floor",
                width: 3.0, height: 0.01, depth: 3.0,
                color: .init(white: 0.15, alpha: 1),
                position: SIMD3<Float>(0, 0, -1.5)
            )
            root.addChild(floor)

            // 7. Some target cubes on the table
            for i in 0..<5 {
                let angle = Float(i) * (2 * .pi / 5)
                let radius: Float = 0.3
                let x = cos(angle) * radius
                let z = sin(angle) * radius - 1.2

                let cube = makeTarget(
                    name: "target_\(i)",
                    size: 0.06,
                    color: .systemBlue,
                    position: SIMD3<Float>(x, 0.78, z)
                )
                root.addChild(cube)
            }

            // 8. Targets on the center wall
            for i in 0..<3 {
                let x = Float(i - 1) * 0.35
                let target = makeTarget(
                    name: "wall_target_\(i)",
                    size: 0.08,
                    color: .systemOrange,
                    position: SIMD3<Float>(x, 1.5, -1.98)
                )
                root.addChild(target)
            }

            // ── Cursor ──
            let cursor = makeCursor()
            cursor.isEnabled = false
            root.addChild(cursor)
            appModel.cursorEntity = cursor

            // ── Ray Visualizer (thin line from head showing ray direction) ──
            let rayVis = makeRayVisualizer()
            root.addChild(rayVis)
            appModel.rayVisualizerEntity = rayVis

            content.add(root)
            appModel.sceneRoot = root
        }
        .onAppear { appModel.startSession() }
        .onDisappear { appModel.stopSession() }
    }

    // MARK: - Surface Factory

    private func makeSurface(
        name: String,
        width: Float, height: Float, depth: Float,
        color: UIColor,
        position: SIMD3<Float>,
        rotationX: Float = 0,
        rotationY: Float = 0
    ) -> ModelEntity {
        var mat = SimpleMaterial()
        mat.color = .init(tint: color)
        mat.roughness = .init(floatLiteral: 0.8)
        mat.metallic = .init(floatLiteral: 0.1)

        let entity = ModelEntity(
            mesh: .generateBox(width: width, height: height, depth: depth, cornerRadius: 0.002),
            materials: [mat]
        )
        entity.name = name
        entity.position = position
        entity.components.set(CollisionComponent(
            shapes: [.generateBox(width: width, height: height, depth: depth)]
        ))

        if rotationY != 0 {
            entity.orientation = simd_quatf(angle: rotationY, axis: SIMD3<Float>(0, 1, 0))
        }
        if rotationX != 0 {
            entity.orientation = simd_quatf(angle: rotationX, axis: SIMD3<Float>(1, 0, 0)) * entity.orientation
        }

        return entity
    }

    private func makeTarget(
        name: String,
        size: Float,
        color: UIColor,
        position: SIMD3<Float>
    ) -> ModelEntity {
        var mat = SimpleMaterial()
        mat.color = .init(tint: color)
        mat.metallic = .init(floatLiteral: 0.7)
        mat.roughness = .init(floatLiteral: 0.3)

        let entity = ModelEntity(
            mesh: .generateBox(size: size, cornerRadius: 0.005),
            materials: [mat]
        )
        entity.name = name
        entity.position = position
        entity.components.set(CollisionComponent(
            shapes: [.generateBox(width: size, height: size, depth: size)]
        ))
        return entity
    }

    // MARK: - Cursor

    private func makeCursor() -> ModelEntity {
        var mat = UnlitMaterial()
        mat.color = .init(tint: .systemGreen.withAlphaComponent(0.9))
        let cursor = ModelEntity(
            mesh: .generateCylinder(height: 0.004, radius: 0.025),
            materials: [mat]
        )
        cursor.name = "cursor"
        return cursor
    }

    // MARK: - Ray Visualizer

    private func makeRayVisualizer() -> ModelEntity {
        var mat = UnlitMaterial()
        mat.color = .init(tint: .systemRed.withAlphaComponent(0.3))
        // Thin cylinder along Y axis — we'll orient it each frame
        let ray = ModelEntity(
            mesh: .generateCylinder(height: 1.0, radius: 0.001),
            materials: [mat]
        )
        ray.name = "rayVisualizer"
        ray.isEnabled = false
        return ray
    }
}
