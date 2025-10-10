import SwiftUI

struct ContentView: View {
    @EnvironmentObject private var cameraManager: CameraManager

    var body: some View {
        ZStack {
            CameraPreview()
                .environmentObject(cameraManager)
                .ignoresSafeArea()

            VStack {
                Spacer()

                ControlPanel()
                    .environmentObject(cameraManager)
                    .padding()
                    .background(.ultraThinMaterial)
                    .cornerRadius(18)
                    .padding()
            }
        }
        .overlay(alignment: .top) {
            if let message = cameraManager.errorMessage {
                Text(message)
                    .font(.footnote)
                    .padding(.horizontal)
                    .padding(.vertical, 8)
                    .background(.ultraThinMaterial)
                    .cornerRadius(12)
                    .padding()
                    .transition(.opacity)
            }
        }
        .task {
            await cameraManager.startSession()
        }
    }
}

struct ControlPanel: View {
    @EnvironmentObject private var cameraManager: CameraManager

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            LensSelector()

            ISOControl()
            ShutterControl()
            FocalLengthControl()
        }
        .tint(.orange)
        .animation(.easeInOut(duration: 0.2), value: cameraManager.selectedLens?.id)
    }
}

struct LensSelector: View {
    @EnvironmentObject private var cameraManager: CameraManager

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("絞り (f値)")
                .font(.headline)

            if cameraManager.availableLenses.isEmpty {
                Text("利用可能なレンズが見つかりません。シミュレータではカメラを利用できません。")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            } else {
                Picker("Lens", selection: $cameraManager.selectedLensID) {
                    ForEach(cameraManager.availableLenses) { lens in
                        Text("f/\(String(format: "%.1f", lens.aperture)) · \(lens.name)")
                            .tag(lens.id)
                    }
                }
                .pickerStyle(.segmented)
                .onChange(of: cameraManager.selectedLensID) { _, newValue in
                    Task { await cameraManager.switchLens(to: newValue) }
                }
            }
        }
    }
}

struct ISOControl: View {
    @EnvironmentObject private var cameraManager: CameraManager

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("ISO")
                    .font(.headline)
                Spacer()
                Text("\(Int(cameraManager.iso))")
                    .monospacedDigit()
            }

            Slider(value: Binding(
                get: { cameraManager.iso },
                set: { newValue in Task { await cameraManager.updateISO(newValue) } }
            ), in: cameraManager.isoRange)
        }
    }
}

struct ShutterControl: View {
    @EnvironmentObject private var cameraManager: CameraManager

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("シャッタースピード")
                    .font(.headline)
                Spacer()
                Text(cameraManager.formattedShutterSpeed)
                    .monospacedDigit()
            }

            Slider(value: Binding(
                get: { cameraManager.shutterSpeed },
                set: { newValue in Task { await cameraManager.updateShutterSpeed(newValue) } }
            ), in: cameraManager.shutterRange)
        }
    }
}

struct FocalLengthControl: View {
    @EnvironmentObject private var cameraManager: CameraManager

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("焦点距離")
                    .font(.headline)
                Spacer()
                Text(String(format: "%.1fx", cameraManager.zoomFactor))
                    .monospacedDigit()
            }

            Slider(value: Binding(
                get: { Double(cameraManager.zoomFactor) },
                set: { newValue in Task { await cameraManager.updateZoomFactor(CGFloat(newValue)) } }
            ), in: Double(cameraManager.zoomRange.lowerBound)...Double(cameraManager.zoomRange.upperBound))
        }
    }
}

#Preview {
    ContentView()
        .environmentObject(CameraManager(previewOnly: true))
}
