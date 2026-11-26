import SwiftUI
import AppKit
import AirPoiseCore

struct MenuBarView: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject var voice: VoiceCapture
    var startVoice: () -> Void
    var startDictation: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label {
                VStack(alignment: .leading, spacing: 3) {
                    Text(model.motionStatus)
                        .font(.system(size: 13, weight: .semibold))
                    if let detail {
                        Text(detail)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            } icon: {
                Image(systemName: "airpods.pro")
                    .font(.system(size: 20))
                    .foregroundStyle(model.live != nil && !model.paused ? Color.accentColor : .secondary)
            }

            HStack {
                Button(action: startVoice) {
                    Label("Voice commands", systemImage: "mic.fill")
                }
                .buttonStyle(.borderedProminent)
                .disabled(voice.isBusy)

                Button(action: startDictation) {
                    Label("Dictate", systemImage: "text.bubble")
                }
                .buttonStyle(.bordered)
                .disabled(voice.isBusy)

                Button {
                    model.toggleGestures()
                } label: {
                    Label(model.settings.gesture.enabled ? "Gestures on" : "Gestures off",
                          systemImage: model.settings.gesture.enabled ? "move.3d" : "pause.circle")
                }
                .buttonStyle(.bordered)
                .help("Start voice, Dictate, and Activate Siri gestures stay available when this is off.")

                Spacer()
                Menu {
                    Button("Settings…") { model.openSettings() }
                    Button("Calibrate upright…") { model.openSettings(page: .gestures) }
                    Button(model.paused ? "Resume motion" : "Pause motion") { model.togglePause() }
                    Divider()
                    Button("Quit AirPoise") { NSApp.terminate(nil) }
                } label: {
                    Image(systemName: "gearshape")
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .accessibilityLabel("AirPoise menu")
            }
            .controlSize(.small)

            Button {
                model.useAirPodsOnMac()
            } label: {
                Label("Use AirPods on Mac", systemImage: "airpods")
            }
            .controlSize(.small)
            .disabled(model.switchingAirPods || voice.isBusy)
            .help("Play a short chime to prompt your AirPods to switch to this Mac.")

            if !model.lastActionNote.isEmpty {
                Text(model.lastActionNote)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
        }
        .padding(14)
        .frame(width: 366)
    }

    private var detail: String? {
        guard let pose = model.live else { return nil }
        let bud = pose.ear == .left ? "Left bud" : pose.ear == .right ? "Right bud" : "Automatic bud"
        return String(format: "%@ · %.0f Hz", bud, pose.hz)
    }
}
