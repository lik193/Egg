import AppKit
import SwiftUI

@MainActor
final class StatusItemController: NSObject {
    private var item: NSStatusItem?
    private let model: AppModel
    private var popover = NSPopover()
    private let idleImage = NSImage(systemSymbolName: "airpods.pro", accessibilityDescription: "AirPoise")
    private let microphoneImage = NSImage(systemSymbolName: "mic.fill", accessibilityDescription: "AirPoise microphone active")
    private var dictationTarget: ActionRunner.DictationTarget?

    init(model: AppModel) {
        self.model = model
        super.init()
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.button?.image = idleImage
        item.button?.target = self
        item.button?.action = #selector(toggle)
        item.button?.sendAction(on: [.leftMouseUp, .rightMouseUp])
        self.item = item

        popover.behavior = .transient
        popover.animates = true
        let view = MenuBarView(
            voice: model.voice,
            startVoice: { [weak self] in
                guard let self else { return }
                popover.performClose(nil)
                model.startVoice()
            },
            startDictation: { [weak self] in
                guard let self else { return }
                popover.performClose(nil)
                model.startDictation(target: dictationTarget)
                dictationTarget = nil
            }
        ).environmentObject(model)
        popover.contentViewController = NSHostingController(rootView: view)

        Timer.scheduledTimer(withTimeInterval: 0.35, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.refresh() }
        }
    }

    @objc func toggle(_ sender: Any?) {
        guard let button = item?.button else { return }
        if NSApp.currentEvent?.type == .rightMouseUp {
            showMenu()
            return
        }
        if popover.isShown {
            popover.performClose(nil)
        } else {
            model.refreshPermissions()
            dictationTarget = ActionRunner.captureDictationTarget(NSWorkspace.shared.frontmostApplication)
            popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
            popover.contentViewController?.view.window?.makeKey()
        }
    }

    @objc func refresh() {
        guard let button = item?.button else { return }
        let listening = model.voice.phase == .listening
        button.image = listening ? microphoneImage : idleImage
        button.toolTip = listening ? "AirPoise microphone active" : "AirPoise · " + model.motionStatus
    }

    private func showMenu() {
        let m = NSMenu()
        m.addItem(withTitle: model.paused ? "Resume motion" : "Pause motion", action: #selector(pause), keyEquivalent: "p")
        m.addItem(withTitle: "Settings…", action: #selector(settings), keyEquivalent: ",")
        m.addItem(withTitle: "Calibrate upright…", action: #selector(calibrate), keyEquivalent: "")
        m.addItem(.separator())
        m.addItem(withTitle: "Quit AirPoise", action: #selector(quit), keyEquivalent: "q")
        m.items.forEach { $0.target = self }
        item?.menu = m
        item?.button?.performClick(nil)
        item?.menu = nil
    }

    @objc func pause() { model.togglePause() }
    @objc func settings() { model.openSettings() }
    @objc func calibrate() { model.openSettings(page: .gestures) }
    @objc func quit() { NSApp.terminate(nil) }
}
