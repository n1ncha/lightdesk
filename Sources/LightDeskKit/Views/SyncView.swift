import LightDeskCore
import SwiftUI

/// Lines the lights up with a speaker that plays late.
struct SyncSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Label(model.speaker.name, systemImage: model.speaker.isWireless ? "hifispeaker.fill" : "speaker.wave.2.fill")
                        .font(.title3.bold())
                    Text("Bluetooth speakers play a little late. This makes the lights wait, and it's remembered for each speaker.")
                        .foregroundStyle(.secondary)
                    Panel(title: "Measure it") { measuring }
                    Panel(title: "Check it by eye") { checking }
                    if model.showError != nil {
                        Panel(title: "This song's show") {
                            Text("It was made by listening, before the speaker was synced. Moving it keeps everything he drew.")
                            Button("Move the show into time") { model.correctShow() }.buttonStyle(.borderedProminent)
                        }
                    }
                }
                .padding(20)
            }
            .navigationTitle("Sync speaker")
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
    }

    @ViewBuilder
    private var measuring: some View {
        switch model.syncStep {
        case .idle:
            Text("Turn the speaker up to its usual level and keep the iPad near it. You'll hear clicks for about 10 seconds.")
            Button { model.measureDelay() } label: {
                Label("Measure the delay", systemImage: "waveform").frame(maxWidth: .infinity, minHeight: 44)
            }
            .buttonStyle(.borderedProminent)
            .disabled(model.showStep != .idle)
            if let message = model.syncMessage { Text(message).font(.callout) }
        case .starting, .listening:
            HStack {
                ProgressView()
                Text("Listening for the clicks. Keep the room quiet.")
                Spacer()
                Button("Stop") { model.stopMeasuring() }.buttonStyle(.bordered)
            }
        case .thinking:
            HStack { ProgressView(); Text("Working it out") }
        }
    }

    @ViewBuilder
    private var checking: some View {
        HStack(spacing: 16) {
            Circle().fill(model.isSyncFlash ? Color.white : Color.well).frame(width: 70, height: 70)
            VStack(alignment: .leading, spacing: 8) {
                Text("The circle and the lights should flash exactly when you hear each click.")
                Button(model.isTestingSync ? "Stop clicks" : "Play clicks") {
                    if model.isTestingSync { model.stopSyncTest() } else { model.startSyncTest() }
                }
                .buttonStyle(.bordered)
                .disabled(model.syncStep != .idle || model.showStep != .idle)
            }
        }
        Text("Delay: \(model.speakerDelay, specifier: "%.2f") seconds").font(.headline).monospacedDigit()
        HStack {
            Button { model.speakerDelay += 0.02 } label: { Text("Flash is too early").frame(maxWidth: .infinity, minHeight: 36) }
                .disabled(model.speakerDelay >= 3)
            Button { model.speakerDelay -= 0.02 } label: { Text("Flash is too late").frame(maxWidth: .infinity, minHeight: 36) }
                .disabled(model.speakerDelay <= 0)
        }
        .buttonStyle(.bordered)
    }
}
