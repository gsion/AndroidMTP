import SwiftUI

final class AppDelegate: NSObject, NSApplicationDelegate {
    weak var model: MTPViewModel?
    private var isHandlingTermination = false

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        true
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let model else { return .terminateNow }
        if isHandlingTermination { return .terminateLater }

        isHandlingTermination = true
        model.shutdownMTPAndExit {
            NSApplication.shared.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }
}

@main
struct AndroidMTPManagerApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var model = MTPViewModel()

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(model)
                .frame(minWidth: 980, minHeight: 620)
                .onAppear { model.refreshDevices() }
                .onAppear { appDelegate.model = model }
        }
    }
}
