import SwiftUI

@main
struct VideoReviewerApp: App {
    var body: some Scene {
        WindowGroup {
            ContentView()
        }
    }
}

struct ContentView: View {
    @State private var selectedTab = 0
    
    var body: some View {
        TabView(selection: $selectedTab) {
            RecordView()
                .tabItem { Label("Record", systemImage: "video.fill") }
                .tag(0)
            
            LibraryView()
                .tabItem { Label("Library", systemImage: "folder.fill") }
                .tag(1)
            
            CompareView()
                .tabItem { Label("Compare", systemImage: "rectangle.split.2x1.fill") }
                .tag(2)
        }
    }
}
