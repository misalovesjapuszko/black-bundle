import SwiftUI

@main
struct BlackBundleApp: App {
    @State private var model = AppModel()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(model)
        }
    }
}

struct RootView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        @Bindable var model = model

        TabView(selection: $model.tab) {
            LibraryView()
                .tabItem { Label("Apps", systemImage: "square.grid.2x2") }
                .tag(AppModel.Tab.library)

            CredentialsView()
                .tabItem { Label("Signing", systemImage: "key.fill") }
                .tag(AppModel.Tab.credentials)

            SettingsView()
                .tabItem { Label("Settings", systemImage: "gearshape") }
                .tag(AppModel.Tab.settings)
        }
        .tint(.indigo)
        .preferredColorScheme(model.darkMode ? .dark : .light)
        .task { await model.bootstrap() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                Task { await model.prepareRefreshFeatures() }
            }
        }
        .onOpenURL { url in model.handleOpenURL(url) }
        .alert(item: Binding(
            get: { model.alert },
            set: { model.alert = $0 }
        )) { alert in
            Alert(
                title: Text(alert.title),
                message: Text(alert.message),
                dismissButton: .default(Text("OK"))
            )
        }
    }
}
