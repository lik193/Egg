import AppKit
import SwiftUI

@MainActor
final class StatusItemController: NSObject {
    private var item: NSStatusItem?
    private let model: AppModel
    private var popover = NSPopover()
    private let idleImage = NSImage(systemSymbolName: "airpods.pro", accessibilityDescription: "AirPoise")
    private let microphoneImage = NSImage(systemSymbolName: "mic.fill", accessibilityDescription: "AirPoise microphone active")
    private let indicators = StatusIndicators()
    private var dictationTarget: ActionRunner.DictationTarget?

    init(model: AppModel) {
        self.model = model
        super.init()
        let item = NSStatusBar.system.statusItem(withLength: 42)
        if let button = item.button {
            button.imagePosition = .imageLeft
            button.target = self
            button.action = #selector(toggle)
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
            indicators.translatesAutoresizingMaskIntoConstraints = false
            button.addSubview(indicators)
            NSLayoutConstraint.activate([
                indicators.trailingAnchor.constraint(equalTo: button.trailingAnchor, constant: -4),
                indicators.centerYAnchor.constraint(equalTo: button.centerYAnchor),
                indicators.widthAnchor.constraint(equalToConstant: 6),
                indicators.heightAnchor.constraint(equalToConstant: 14)
            ])
        }
        self.item = item
        refresh()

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
        let image = listening ? microphoneImage : idleImage
        if button.image !== image { button.image = image }
        let gesturesOn = model.settings.gesture.enabled
        indicators.update(motion: model.paused ? .off : model.live == nil ? .waiting : .on,
                          gesturesOn: gesturesOn)
        let details = [model.motionStatus, gesturesOn ? "Gestures on" : "Gestures off"]
        let announcement = (listening ? ["AirPoise microphone active"] : ["AirPoise"]) + details
        let label = announcement.joined(separator: " · ")
        if button.toolTip != label {
            button.toolTip = label
            button.setAccessibilityLabel(label)
        }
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

private final class StatusIndicators: NSView {
    enum Motion { case on, off, waiting }
    private var motion = Motion.waiting
    private var gesturesOn = false

    func update(motion: Motion, gesturesOn: Bool) {
        guard self.motion != motion || self.gesturesOn != gesturesOn else { return }
        self.motion = motion
        self.gesturesOn = gesturesOn
        needsDisplay = true
    }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func draw(_ dirtyRect: NSRect) {
        let motionColor: NSColor? = switch motion {
        case .on: .systemGreen
        case .waiting: .systemOrange
        case .off: nil
        }
        drawDot(y: 8, fill: motionColor)
        drawDot(y: 1, fill: gesturesOn ? .systemGreen : nil)
    }

    private func drawDot(y: CGFloat, fill: NSColor?) {
        let path = NSBezierPath(ovalIn: NSRect(x: 0.5, y: y, width: 5, height: 5))
        if let fill {
            fill.setFill()
            path.fill()
        } else {
            NSColor.systemGray.setStroke()
            path.lineWidth = 1
            path.stroke()
        }
    }
}
