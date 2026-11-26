import SwiftUI
import AirPoiseCore

struct CustomGestureSettings: View {
    @EnvironmentObject private var model: AppModel
    @State private var selected: UUID?

    private var index: Int? {
        model.settings.customGestures.firstIndex { $0.id == selected }
            ?? model.settings.customGestures.indices.first
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 10) {
                Text("Record the same short head movement three times. Hold still before and after each example.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                HStack {
                    if let index {
                        let id = model.settings.customGestures[index].id
                        Picker("Gesture", selection: Binding(get: { id }, set: select)) {
                            ForEach(model.settings.customGestures) { gesture in
                                Text(gesture.title).tag(gesture.id)
                            }
                        }
                        .frame(maxWidth: 225)
                    }
                    Button("Add gesture", systemImage: "plus") {
                        let gesture = CustomGesture()
                        model.settings.customGestures.append(gesture)
                        select(gesture.id)
                    }
                    if let index {
                        let id = model.settings.customGestures[index].id
                        Button(role: .destructive) {
                            model.cancelGestureTraining()
                            model.settings.customGestures.removeAll { $0.id == id }
                            select(nil)
                        } label: {
                            Image(systemName: "trash")
                        }
                        .accessibilityLabel("Delete custom gesture")
                    }
                }

                if let index {
                    let gesture = $model.settings.customGestures[index]
                    let value = gesture.wrappedValue
                    TextField("Name", text: gesture.name, prompt: Text("Custom gesture name"))
                    HStack {
                        if model.trainingID == value.id {
                            Button("Cancel recording") { model.cancelGestureTraining() }
                        } else {
                            Button(value.examples.isEmpty ? "Record examples" : "Record again") {
                                selected = value.id
                                model.trainGesture(value.id)
                            }
                            .buttonStyle(.borderedProminent)
                        }
                        if value.examples.count >= 3 {
                            Label("3 examples saved", systemImage: "checkmark.circle")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    if let selected, selected == value.id, !model.trainingMessage.isEmpty {
                        Text(model.trainingMessage)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .padding(16)

            Divider()

            if let index {
                let gesture = $model.settings.customGestures[index]
                ActionEditor(action: gesture.action, enabled: gesture.action.enabled)
                    .id(gesture.wrappedValue.id)
            } else {
                ContentUnavailableView(
                    "No custom gestures",
                    systemImage: "waveform.path",
                    description: Text("Add a gesture to record examples and bind an action.")
                )
            }
        }
        .onDisappear { model.cancelGestureTraining() }
    }

    private func select(_ id: UUID?) {
        model.clearGestureTrainingStatus()
        selected = id
    }
}
