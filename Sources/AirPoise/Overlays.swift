import AppKit
import SwiftUI

@MainActor
final class OverlayController {
    private var toast: OverlayWindow?
    private var voice: OverlayWindow?
    private var hideToastWork: DispatchWorkItem?

    func showVoice(_ capture: VoiceCapture) {
        let size = NSSize(width: 380, height: 166)
        let window = voice ?? OverlayWindow(size: size)
        window.ignoresMouseEvents = false
        voice = present(VoiceCard(capture: capture), existing: window, size: size, yOffset: 36)
    }

    func hideVoice() {
        voice?.orderOut(nil)
        voice = nil
    }

    func flashGesture(_ name: String) {
        toast = present(GestureToast(name: name), existing: toast, size: NSSize(width: 200, height: 42), yOffset: 52)
        hideToastWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            self?.toast?.orderOut(nil)
            self?.toast = nil
        }
        hideToastWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2, execute: work)
    }

    private func present<V: View>(_ view: V, existing: OverlayWindow?, size: NSSize, yOffset: CGFloat) -> OverlayWindow {
        let win = existing ?? OverlayWindow(size: size)
        win.setContent(view, size: size)
        if let screen = NSScreen.main {
            let f = screen.visibleFrame
            let x = f.midX - size.width / 2
            let y = f.minY + yOffset
            win.setFrame(NSRect(x: x, y: y, width: size.width, height: size.height), display: true)
        }
        win.orderFrontRegardless()
        return win
    }
}

final class OverlayWindow: NSPanel {
    private var host: NSHostingView<AnyView>?

    init(size: NSSize) {
        super.init(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        level = .statusBar
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
        becomesKeyOnlyIfNeeded = true
        ignoresMouseEvents = true
        animationBehavior = .utilityWindow
    }

    func setContent<V: View>(_ view: V, size: NSSize) {
        let wrapped = AnyView(view.frame(width: size.width, height: size.height))
        if let host {
            host.rootView = wrapped
        } else {
            let h = OverlayHost(rootView: wrapped)
            h.frame = NSRect(origin: .zero, size: size)
            contentView = h
            host = h
        }
        setContentSize(size)
    }
}

private final class OverlayHost: NSHostingView<AnyView> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

// MARK: - Gesture toast

struct GestureToast: View {
    let name: String

    var body: some View {
        Label(name, systemImage: "bolt.fill")
            .font(.system(size: 12, weight: .semibold))
            .padding(.horizontal, 14)
            .padding(.vertical, 9)
            .apGlassCapsule()
            .shadow(color: .black.opacity(0.15), radius: 12, y: 4)
    }
}
