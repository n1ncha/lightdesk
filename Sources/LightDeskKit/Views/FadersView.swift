import SwiftUI

struct FadersView: View {
    @AppStorage("showsAllChannels") private var showsAllChannels = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Faders").font(.largeTitle.bold())
                Spacer()
                Picker("Layout", selection: $showsAllChannels) {
                    Text("Controller").tag(false)
                    Text("All channels").tag(true)
                }
                .pickerStyle(.segmented)
                .frame(width: 260)
            }
            if showsAllChannels { AllChannelsView() } else { ScannerDeskView() }
        }
        .padding(16)
    }
}

/// Raw DMX channels, for testing and for anything that isn't patched.
private struct AllChannelsView: View {
    @Environment(AppModel.self) private var model
    @State private var universe = 0
    @State private var page = 0
    private let perPage = 32

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 20) {
                Spacer()
                Stepper("Universe \(universe)", value: $universe, in: 0...ArtNet.maxUniverse).fixedSize()
                Stepper("Channels \(page * perPage + 1)–\((page + 1) * perPage)", value: $page, in: 0...(512 / perPage - 1))
                    .fixedSize()
                Button("Release all") { model.edit { $0.clearOverrides() } }
                    .buttonStyle(.bordered)
                    .disabled(model.state.overrides.isEmpty)
            }
            ForEach(0..<2, id: \.self) { row in
                HStack(spacing: 6) {
                    ForEach(0..<(perPage / 2), id: \.self) { column in
                        channel(page * perPage + row * perPage / 2 + column + 1)
                    }
                }
            }
            Text("Moving a fader takes over that channel (orange) until you release it. Tap its number to release one.")
                .font(.footnote).foregroundStyle(.secondary)
        }
    }

    private func channel(_ number: Int) -> some View {
        let held = model.state.overrides[universe]?[number]
        let level = held ?? model.frames[universe]?[number - 1] ?? 0
        return VStack(spacing: 4) {
            Text("\(level)").font(.caption2).monospacedDigit()
            VerticalFader(label: "Channel \(number)", value: Double(level) / 255, tint: held == nil ? .gray : .orange) { value in
                model.edit { $0.setOverride(universe: universe, channel: number, value: UInt8((value * 255).rounded())) }
            }
            Button { model.edit { $0.setOverride(universe: universe, channel: number, value: nil) } } label: {
                Text("\(number)")
                    .font(.caption.bold()).monospacedDigit()
                    .foregroundStyle(held == nil ? Color.secondary : Color.orange)
                    .frame(maxWidth: .infinity, minHeight: 36)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Release channel \(number)")
        }
    }
}
