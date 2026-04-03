//
//  ContentView.swift
//  mousedemo
//

import SwiftUI

struct ContentView: View {

    @Environment(AppModel.self) private var appModel
    @Environment(\.openImmersiveSpace) private var openImmersiveSpace
    @Environment(\.dismissImmersiveSpace) private var dismissImmersiveSpace

    var body: some View {
        VStack(spacing: 16) {
            if appModel.immersiveSpaceOpen {
                // Active HUD
                HStack(spacing: 12) {
                    Circle()
                        .fill(appModel.controllerConnected ? Color.green : Color.red)
                        .frame(width: 8, height: 8)
                    Text(appModel.controllerConnected ? "Controller OK" : "No Controller")
                        .font(.caption.monospaced())
                }

                VStack(alignment: .leading, spacing: 4) {
                    Text("Ray: az \(String(format: "%+.1f°", appModel.rayAzimuth * 180 / .pi))  el \(String(format: "%+.1f°", appModel.rayElevation * 180 / .pi))")
                        .font(.caption.monospaced())
                    Text("Hit: \(appModel.lastHitSurface)")
                        .font(.caption.monospaced())
                }

                Button("Leave") {
                    Task {
                        await dismissImmersiveSpace()
                        appModel.immersiveSpaceOpen = false
                    }
                }
                .buttonStyle(.borderless)
            } else {
                Text("Perspective Cursor")
                    .font(.title2.bold())

                VStack(alignment: .leading, spacing: 4) {
                    Label("Left stick aims the cursor ray", systemImage: "gamecontroller")
                    Label("Ray casts from your head position", systemImage: "eye")
                    Label("A button to select", systemImage: "a.circle")
                }
                .font(.callout)
                .foregroundStyle(.secondary)

                Button("Enter") {
                    Task {
                        switch await openImmersiveSpace(id: "ImmersiveSpace") {
                        case .opened:
                            appModel.immersiveSpaceOpen = true
                        default:
                            appModel.immersiveSpaceOpen = false
                        }
                    }
                }
            }
        }
        .padding(20)
    }
}
