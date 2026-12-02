import SwiftUI

@main
struct FoldLinkApp: App {
    var body: some Scene {
        WindowGroup { ContentView() }
            .defaultSize(width: 940, height: 620)
            .commands { CommandGroup(replacing: .newItem) {} }
    }
}
