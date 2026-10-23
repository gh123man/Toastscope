import SwiftUI

@main struct ThermalProbeApp: App {
    @StateObject private var model = CameraModel()
    @Environment(\.scenePhase) private var scenePhase
    var body: some Scene {
        WindowGroup {
            CameraScreen(model: model)
                .preferredColorScheme(.dark)
                .tint(Color(red: 1, green: 0.73, blue: 0.39))
                .onAppear { model.start() }
                .onOpenURL { url in
                    model.showGallery = true
                    Task { await model.gallery.importFile(url) }
                }
                .onChange(of: scenePhase) { _, phase in
                    if phase == .active { model.start() }
                    else if phase == .background { model.stop() }
                }
        }
    }
}
