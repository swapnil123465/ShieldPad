import SwiftUI

@main
struct ShieldPadApp: App {
    @StateObject private var viewModel = ShieldViewModel()
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            ContentView(viewModel: viewModel)
                .task {
                    await viewModel.bootstrap()
                }
                .onChange(of: scenePhase) { newPhase in
                    if newPhase == .active {
                        Task {
                            await viewModel.refreshExtensionState()
                        }
                    }
                }
        }
    }
}
