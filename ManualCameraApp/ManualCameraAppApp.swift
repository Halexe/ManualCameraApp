import SwiftUI

@main
struct ManualCameraAppApp: App {
    @StateObject private var cameraManager = CameraManager()

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(cameraManager)
        }
    }
}
