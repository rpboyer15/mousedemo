//
//  ImmersiveView.swift
//  mousedemo
//

import SwiftUI
import RealityKit

struct ImmersiveView: View {

    @Environment(AppModel.self) private var appModel

    private static let unitSize: Float = 0.15
    private static let unitCount: Int = 10

    var body: some View {
        RealityView { content in
            let root = Entity()

            // ── Table / Floor ──
            let floor = makeFloor()
            root.addChild(floor)
            appModel.floorEntity = floor

            // ── Units ──
            makeUnits(parent: root)

            // ── Cursor (disc, no collision so raycasts pass through it) ──
            let cursor = makeCursor()
            cursor.isEnabled = false
            root.addChild(cursor)
            appModel.cursorEntity = cursor

            // ── Selection rectangle ──
            let selRect = makeSelectionRect()
            selRect.isEnabled = false
            root.addChild(selRect)
            appModel.selectionRectEntity = selRect

            content.add(root)
            appModel.sceneRoot = root
        }
        .onAppear { appModel.startSession() }
        .onDisappear { appModel.stopSession() }
    }

    // MARK: - Entity Factories

    private func makeFloor() -> ModelEntity {
        var mat = SimpleMaterial()
        mat.color = .init(tint: .init(white: 0.2, alpha: 1.0))
        mat.roughness = .init(floatLiteral: 0.9)
        mat.metallic = .init(floatLiteral: 0.05)

        let floor = ModelEntity(
            mesh: .generateBox(
                width: AppModel.tableWidth,
                height: AppModel.tableThickness,
                depth: AppModel.tableDepth,
                cornerRadius: 0.005
            ),
            materials: [mat]
        )
        floor.name = "floor"
        floor.position = SIMD3<Float>(
            AppModel.tableCenterX,
            -(AppModel.tableThickness / 2),
            AppModel.tableCenterZ
        )
        floor.components.set(CollisionComponent(
            shapes: [.generateBox(
                width: AppModel.tableWidth,
                height: AppModel.tableThickness,
                depth: AppModel.tableDepth
            )]
        ))
        return floor
    }

    private func makeUnits(parent: Entity) {
        let halfW = AppModel.tableWidth / 2 - Self.unitSize
        let halfD = AppModel.tableDepth / 2 - Self.unitSize
        let halfSize = Self.unitSize / 2

        // Spread units across the table using golden-angle spiral
        for i in 0..<Self.unitCount {
            let angle = Float(i) * 2.39996323
            let r = sqrt(Float(i + 1) / Float(Self.unitCount))
            let x = AppModel.tableCenterX + cos(angle) * r * halfW
            let z = AppModel.tableCenterZ + sin(angle) * r * halfD

            var mat = SimpleMaterial()
            mat.color = .init(tint: .systemBlue)
            mat.metallic = .init(floatLiteral: 0.8)
            mat.roughness = .init(floatLiteral: 0.3)

            let unit = ModelEntity(
                mesh: .generateBox(size: Self.unitSize, cornerRadius: 0.005),
                materials: [mat]
            )
            unit.name = "unit_\(i)"
            unit.position = SIMD3<Float>(x, halfSize, z)
            unit.components.set(CollisionComponent(
                shapes: [.generateBox(
                    width: Self.unitSize,
                    height: Self.unitSize,
                    depth: Self.unitSize
                )]
            ))

            parent.addChild(unit)
            appModel.unitEntities.append(unit)
        }
    }

    private func makeCursor() -> ModelEntity {
        var mat = UnlitMaterial()
        mat.color = .init(tint: .systemGreen.withAlphaComponent(0.8))
        let cursor = ModelEntity(
            mesh: .generateCylinder(height: 0.005, radius: 0.04),
            materials: [mat]
        )
        cursor.name = "cursor"
        return cursor
    }

    private func makeSelectionRect() -> ModelEntity {
        var mat = UnlitMaterial()
        mat.color = .init(tint: .systemGreen.withAlphaComponent(0.2))
        let rect = ModelEntity(
            mesh: .generateBox(width: 0.001, height: 0.003, depth: 0.001),
            materials: [mat]
        )
        rect.name = "selectionRect"
        return rect
    }
}

#Preview(immersionStyle: .mixed) {
    ImmersiveView()
        .environment(AppModel())
}
