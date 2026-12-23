import SwiftUI

enum Route: Hashable {
    case document(UUID)
    case library
    case settings
}

struct RootView: View {
    @EnvironmentObject private var store: DocumentStore
    @State private var path: [Route] = []

    var body: some View {
        NavigationStack(path: $path) {
            HomeView(path: $path)
                .navigationDestination(for: Route.self) { route in
                    switch route {
                    case .document(let id): DocumentDetailView(documentID: id)
                    case .library: LibraryView()
                    case .settings: SettingsView()
                    }
                }
        }
        .alert("Có lỗi xảy ra", isPresented: Binding(
            get: { store.lastError != nil },
            set: { if !$0 { store.lastError = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(store.lastError ?? "")
        }
    }
}
