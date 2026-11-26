import SwiftUI
import AppKit

@main
struct AirPoiseApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var delegate

    var body: some Scene {
        Settings {
            SettingsHost()
        }
    }
}

private struct SettingsHost: View {
    @ObservedObject private var model = AppModel.shared
    var body: some View {
        SettingsView().environmentObject(model)
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    var status: StatusItemController?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        NSApp.servicesProvider = self

        let model = AppModel.shared
        model.start()
        status = StatusItemController(model: model)

        NSWorkspace.shared.notificationCenter.addObserver(
            self,
            selector: #selector(wake),
            name: NSWorkspace.didWakeNotification,
            object: nil
        )
        NSWorkspace.shared.notificationCenter.addObserver(
            self,
            selector: #selector(sleep),
            name: NSWorkspace.willSleepNotification,
            object: nil
        )
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    func applicationWillTerminate(_ notification: Notification) {
        AppModel.shared.stop()
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        AppModel.shared.refreshPermissions()
    }

    @objc private func wake() {
        Task { @MainActor in
            let model = AppModel.shared
            model.voice.close()
            model.motion.resubscribe()
        }
    }

    @objc private func sleep() {
        Task { @MainActor in
            if AppModel.shared.voice.isBusy { AppModel.shared.voice.close() }
        }
    }
}
