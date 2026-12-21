import SwiftUI

@main
struct AndroidQuickTransferApp: App {
    @StateObject private var model = TransferViewModel()

    var body: some Scene {
        WindowGroup("安卓快传") {
            ContentView(model: model)
                .frame(minWidth: 1080, minHeight: 680)
        }
        .commands {
            CommandGroup(replacing: .newItem) {}
        }
    }
}
