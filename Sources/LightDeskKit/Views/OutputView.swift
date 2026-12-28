import SwiftUI

struct OutputView: View {
    @Environment(AppModel.self) private var model
    @AppStorage("allowStrobe") private var allowStrobe = false
    @State private var host = ""

    private var trimmed: String { host.trimmingCharacters(in: .whitespaces) }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    ForEach(model.show.outputs) { output in
                        VStack(alignment: .leading, spacing: 4) {
                            Toggle(isOn: Binding(
                                get: { output.enabled },
                                set: { on in setEnabled(output.id, on) }
                            )) {
                                VStack(alignment: .leading) {
                                    Text(output.name).font(.headline)
                                    Text(output.host).font(.subheadline).monospacedDigit().foregroundStyle(.secondary)
                                }
                            }
                            if let error = model.status.errors[output.host] {
                                Label("\(error.message). Check the Wi-Fi network, and that LightDesk is allowed in Settings > Privacy & Security > Local Network.",
                                      systemImage: "exclamationmark.triangle.fill")
                                    .font(.caption).foregroundStyle(.red)
                            }
                        }
                    }
                    .onDelete { offsets in model.edit { $0.show.outputs.remove(atOffsets: offsets) } }
                    HStack {
                        TextField("IP address, e.g. 192.168.1.50", text: $host)
                            .keyboardType(.decimalPad)
                            .autocorrectionDisabled()
                        Button("Add") { add(name: "Art-Net node", host: trimmed); host = "" }
                            .disabled(!LocalNetwork.isValidIPv4(trimmed) || isAdded(trimmed))
                    }
                } header: {
                    Text("Sending to")
                } footer: {
                    Text("\(model.status.packetsPerSecond) packets per second. A still picture needs only one or two. Art-Net gives no confirmation, so check the lights themselves.")
                }

                Section {
                    ForEach(model.nodes) { node in
                        HStack {
                            VStack(alignment: .leading) {
                                Text(node.name).font(.headline)
                                Text(details(node)).font(.subheadline).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Button(isAdded(node.host) ? "Added" : "Use") { add(name: node.name, host: node.host) }
                                .disabled(isAdded(node.host))
                        }
                    }
                    Button { model.scan() } label: {
                        HStack {
                            Text(model.isScanning ? "Searching…" : "Search for nodes")
                            if model.isScanning { ProgressView() }
                        }
                    }
                    .disabled(model.isScanning)
                } header: {
                    Text("Found on this network")
                } footer: {
                    Text("Some nodes don't answer a search. If yours is missing, type its IP address above.")
                }

                Section {
                    Toggle("Show strobe controls", isOn: $allowStrobe)
                } header: {
                    Text("Safety")
                } footer: {
                    Text("Flashing light can trigger seizures in some people. The All channels layout on the Faders page can still reach a light's strobe channel.")
                }
            }
            .navigationTitle("Output")
        }
    }

    private func details(_ node: ArtNetNode) -> String {
        node.universes.isEmpty ? node.host
            : "\(node.host) · universe \(node.universes.map(String.init).joined(separator: ", "))"
    }

    private func isAdded(_ host: String) -> Bool { model.show.outputs.contains { $0.host == host } }

    private func add(name: String, host: String) {
        model.edit { $0.show.outputs.append(OutputTarget(name: name, host: host)) }
    }

    private func setEnabled(_ id: UUID, _ on: Bool) {
        model.edit { state in
            if let i = state.show.outputs.firstIndex(where: { $0.id == id }) { state.show.outputs[i].enabled = on }
        }
    }
}
