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
            Text("War Table")
                .font(.largeTitle.bold())

            if appModel.immersiveSpaceState == .open {
                VStack(spacing: 10) {
                    HStack(spacing: 12) {
                        Text("\(appModel.selectedCount) / \(appModel.totalUnitCount) selected")
                            .font(.title3)
                            .monospacedDigit()

                        Circle()
                            .fill(appModel.mouseConnected ? Color.green : Color.red)
                            .frame(width: 8, height: 8)
                        Text(appModel.mouseConnected ? "Mouse connected" : "No mouse detected")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }

                    Divider()

                    VStack(alignment: .leading, spacing: 4) {
                        Label("Move mouse to aim 3D cursor", systemImage: "computermouse")
                        Label("Click to select / deselect", systemImage: "cursorarrow.click")
                        Label("Click + drag for box selection", systemImage: "rectangle.dashed")
                        Label("Click floor to clear selection", systemImage: "xmark.circle")
                    }
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal)
                }
            }

            Button {
                Task { @MainActor in
                    switch appModel.immersiveSpaceState {
                    case .open:
                        appModel.immersiveSpaceState = .inTransition
                        await dismissImmersiveSpace()
                    case .closed:
                        appModel.immersiveSpaceState = .inTransition
                        switch await openImmersiveSpace(id: appModel.immersiveSpaceID) {
                        case .opened: break
                        case .userCancelled, .error: fallthrough
                        @unknown default:
                            appModel.immersiveSpaceState = .closed
                        }
                    case .inTransition:
                        break
                    }
                }
            } label: {
                Text(appModel.immersiveSpaceState == .open ? "Leave War Table" : "Enter War Table")
                    .font(.title3.weight(.semibold))
                    .padding(.horizontal, 20)
                    .padding(.vertical, 8)
            }
            .disabled(appModel.immersiveSpaceState == .inTransition)
        }
        .padding(24)
    }
}

#Preview(windowStyle: .automatic) {
    ContentView()
        .environment(AppModel())
}
