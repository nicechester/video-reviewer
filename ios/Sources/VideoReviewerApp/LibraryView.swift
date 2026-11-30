import SwiftUI
import PhotosUI

struct LibraryView: View {
    @StateObject private var viewModel = LibraryViewModel()
    
    var body: some View {
        NavigationStack {
            Group {
                if viewModel.sessions.isEmpty {
                    ContentUnavailableView("No Videos", systemImage: "video.slash", description: Text("Record or import videos to get started"))
                } else {
                    List {
                        ForEach(viewModel.sessions) { session in
                            NavigationLink(value: session) {
                                SessionRow(session: session, onRename: { viewModel.beginRename(session) })
                            }
                        }
                        .onDelete(perform: viewModel.delete)
                    }
                }
            }
            .navigationTitle("Library")
            .navigationDestination(for: VideoSession.self) { session in
                ReviewView(session: session)
            }
            .toolbar {
                PhotosPicker(selection: $viewModel.selectedItem, matching: .videos) {
                    Image(systemName: "plus")
                }
            }
            .onAppear { viewModel.load() }
            .onChange(of: viewModel.selectedItem) { viewModel.importVideo() }
            .alert("Rename Clip", isPresented: Binding(
                get: { viewModel.isRenaming },
                set: { viewModel.isRenaming = $0 }
            )) {
                TextField("Name", text: $viewModel.renameText)
                Button("Cancel", role: .cancel) {}
                Button("Save") { viewModel.commitRename() }
            }
        }
    }
}

struct SessionRow: View {
    let session: VideoSession
    var onRename: (() -> Void)? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(session.name)
                .font(.headline)
                .lineLimit(1)
                .contextMenu {
                    if let onRename {
                        Button("Rename", systemImage: "pencil") { onRename() }
                    }
                }
            HStack {
                Text(session.sport).font(.caption).foregroundStyle(.secondary)
                Spacer()
                Text(session.createdAt.formatted(date: .abbreviated, time: .shortened))
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 4)
    }
}

@MainActor
final class LibraryViewModel: ObservableObject {
    @Published var sessions: [VideoSession] = []
    @Published var selectedItem: PhotosPickerItem?
    @Published var renameTarget: VideoSession?
    @Published var renameText = ""
    /// Whether the rename dialog is showing, kept apart from `renameTarget` so that
    /// dismissing the dialog cannot clear the clip before Save reads it.
    @Published var isRenaming = false

    func load() { sessions = VideoStorageManager.shared.loadSessions() }

    func beginRename(_ session: VideoSession) {
        renameTarget = session
        renameText = session.name
        isRenaming = true
    }

    func commitRename() {
        if let target = renameTarget, VideoStorageManager.SessionName.validated(renameText) != nil {
            try? VideoStorageManager.shared.updateName(sessionID: target.id, name: renameText)
        }
        renameTarget = nil
        load()
    }
    
    func delete(at offsets: IndexSet) {
        for index in offsets {
            try? VideoStorageManager.shared.deleteSession(sessions[index])
        }
        load()
    }
    
    func importVideo() {
        guard let item = selectedItem else { return }
        Task {
            guard let data = try? await item.loadTransferable(type: Data.self) else { return }
            let tempURL = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).mov")
            try? data.write(to: tempURL)
            _ = try? VideoStorageManager.shared.importVideo(from: tempURL, name: "Imported \(Date().formatted(date: .abbreviated, time: .shortened))", sport: "General")
            try? FileManager.default.removeItem(at: tempURL)
            load()
            selectedItem = nil
        }
    }
}
