import LightDeskCore
import SwiftUI

struct PatchView: View {
    @Environment(AppModel.self) private var model
    @State private var adding = false
    @State private var editing: Fixture?
    @State private var showingProfiles = false
    @State private var confirmingMyLights = false

    private var sorted: [Fixture] {
        model.show.fixtures.sorted { ($0.universe, $0.address) < ($1.universe, $1.address) }
    }

    var body: some View {
        NavigationStack {
            List {
                ForEach(sorted) { fixture in
                    Button { editing = fixture } label: { row(fixture) }.buttonStyle(.plain)
                }
                .onDelete { offsets in
                    let list = sorted
                    model.removeFixtures(Set(offsets.map { list[$0].id }))
                }
            }
            .overlay {
                if model.show.fixtures.isEmpty {
                    ContentUnavailableView("No fixtures", systemImage: "lightbulb",
                                           description: Text("Tap Add fixtures, then choose a type that matches the light's DMX mode."))
                }
            }
            .navigationTitle("Patch")
            .toolbar {
                ToolbarItemGroup(placement: .primaryAction) {
                    Button("Set up my lights") { confirmingMyLights = true }
                    Button("Fixture types") { showingProfiles = true }
                    Button { adding = true } label: { Label("Add fixtures", systemImage: "plus") }
                }
            }
        }
        .alert("Set up my lights?", isPresented: $confirmingMyLights) {
            Button("Replace", role: .destructive) { model.loadMyLights() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This replaces all lights and scenes with your Mini Kinta (address 1) and two U'King pars (addresses 17 and 33).")
        }
        .sheet(isPresented: $adding) { AddFixturesSheet() }
        .sheet(item: $editing) { EditFixtureSheet(fixture: $0) }
        .sheet(isPresented: $showingProfiles) { ProfilesSheet() }
    }

    private func row(_ f: Fixture) -> some View {
        let conflicts = model.show.conflicts(for: f)
        return HStack {
            VStack(alignment: .leading, spacing: 3) {
                Text(f.name).font(.headline)
                Text(f.profile.name).font(.subheadline).foregroundStyle(.secondary)
                if !conflicts.isEmpty {
                    Label("Overlaps \(conflicts.map(\.name).joined(separator: ", "))", systemImage: "exclamationmark.triangle.fill")
                        .font(.caption).foregroundStyle(.yellow)
                }
            }
            Spacer()
            Text("Universe \(f.universe) · \(f.address)–\(f.lastAddress)").monospacedDigit().foregroundStyle(.secondary)
        }
        .contentShape(Rectangle())
    }
}

struct AddressFields: View {
    @Binding var universe: Int
    @Binding var address: Int

    var body: some View {
        LabeledContent("Universe (starts at 0)") {
            TextField("0", value: $universe, format: .number.grouping(.never))
                .keyboardType(.numberPad).multilineTextAlignment(.trailing)
        }
        LabeledContent("First DMX address") {
            TextField("1", value: $address, format: .number.grouping(.never))
                .keyboardType(.numberPad).multilineTextAlignment(.trailing)
        }
    }
}

struct AddFixturesSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var profile = FixtureProfile.builtIns[0]
    @State private var name = ""
    @State private var count = 1
    @State private var universe = 0
    @State private var address = 1

    private var isValid: Bool {
        (0...ArtNet.maxUniverse).contains(universe) && address >= 1 && address + profile.channels.count - 1 <= 512
    }

    var body: some View {
        let run = isValid ? Show.run(of: profile, count: count, name: name.isEmpty ? profile.name : name,
                                     universe: universe, address: address) : []
        let clashes = run.contains { !model.show.conflicts(for: $0).isEmpty }
        NavigationStack {
            Form {
                Picker("Type", selection: $profile) {
                    ForEach(FixtureProfile.builtIns + model.show.customProfiles) {
                        Text("\($0.name) (\($0.channels.count) ch)").tag($0)
                    }
                }
                TextField("Name", text: $name)
                Stepper("Quantity: \(count)", value: $count, in: 1...128)
                AddressFields(universe: $universe, address: $address)
                Section {
                    if let last = run.last {
                        Text("Uses universe \(run[0].universe), address \(run[0].address) to universe \(last.universe), address \(last.lastAddress).")
                    } else {
                        Text("This doesn't fit. Addresses run from 1 to 512.").foregroundStyle(.red)
                    }
                    if clashes {
                        Label("Overlaps fixtures that are already patched.", systemImage: "exclamationmark.triangle.fill")
                            .foregroundStyle(.yellow)
                    }
                }
            }
            .navigationTitle("Add fixtures")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Add") { model.edit { $0.show.fixtures += run }; dismiss() }.disabled(run.isEmpty)
                }
            }
        }
        .onAppear(perform: suggestAddress)
        .onChange(of: profile) { suggestAddress() }
        .onChange(of: universe) { suggestAddress() }
    }

    private func suggestAddress() {
        address = model.show.nextFreeAddress(universe: universe, count: profile.channels.count) ?? 1
    }
}

struct EditFixtureSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var draft: Fixture

    init(fixture: Fixture) { _draft = State(initialValue: fixture) }

    private var isValid: Bool {
        !draft.name.isEmpty && (0...ArtNet.maxUniverse).contains(draft.universe) && draft.address >= 1 && draft.lastAddress <= 512
    }

    var body: some View {
        NavigationStack {
            Form {
                TextField("Name", text: $draft.name)
                AddressFields(universe: $draft.universe, address: $draft.address)
                if !isValid { Text("The fixture must have a name and fit in addresses 1 to 512.").foregroundStyle(.red) }
                Section("Channels") {
                    ForEach(Array(draft.profile.channels.enumerated()), id: \.offset) { i, c in
                        LabeledContent("\(draft.address + i)", value: c.name + (c.isFine ? " (fine)" : ""))
                    }
                }
                Button("Delete fixture", role: .destructive) {
                    model.removeFixtures([draft.id])
                    dismiss()
                }
            }
            .navigationTitle("Edit fixture")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        model.edit { state in
                            if let i = state.show.fixtures.firstIndex(where: { $0.id == draft.id }) { state.show.fixtures[i] = draft }
                        }
                        dismiss()
                    }
                    .disabled(!isValid)
                }
            }
        }
    }
}

/// Lists the user's own fixture types.
struct ProfilesSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(model.show.customProfiles) { profile in
                        NavigationLink("\(profile.name) (\(profile.channels.count) ch)") { ProfileEditor(profile: profile) }
                    }
                    .onDelete { offsets in model.edit { $0.show.customProfiles.remove(atOffsets: offsets) } }
                    NavigationLink("New fixture type") {
                        ProfileEditor(profile: FixtureProfile(name: "", channels: [ProfileChannel(.dimmer)]))
                    }
                } header: {
                    Text("Your types")
                } footer: {
                    Text("List the channels in the same order as the DMX chart in the light's manual. Changing a type also updates fixtures that use it.")
                }
            }
            .navigationTitle("Fixture types")
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
    }
}

struct ProfileEditor: View {
    private struct Row: Identifiable {
        let id = UUID()
        var channel: ProfileChannel
    }

    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var name: String
    @State private var rows: [Row]
    private let id: UUID

    init(profile: FixtureProfile) {
        id = profile.id
        _name = State(initialValue: profile.name)
        _rows = State(initialValue: profile.channels.map { Row(channel: $0) })
    }

    var body: some View {
        Form {
            TextField("Name, e.g. LED Par 7ch", text: $name)
            Section("Channels") {
                ForEach($rows) { $row in
                    VStack(alignment: .leading) {
                        HStack {
                            Text("\((rows.firstIndex { $0.id == row.id } ?? 0) + 1)").monospacedDigit().frame(width: 32)
                            Picker("Function", selection: $row.channel.attribute) {
                                ForEach(Attribute.allCases) { Text($0.label).tag($0) }
                            }
                            .labelsHidden()
                            Spacer()
                            Toggle("Fine", isOn: $row.channel.isFine).fixedSize()
                        }
                        if row.channel.attribute == .other { TextField("Channel name", text: $row.channel.name) }
                        if !row.channel.isFine {
                            Stepper("Resting value: \(Int((row.channel.defaultValue * 255).rounded()))",
                                    value: Binding(
                                        get: { Int((row.channel.defaultValue * 255).rounded()) },
                                        set: { row.channel.defaultValue = Double($0) / 255 }
                                    ), in: 0...255)
                        }
                    }
                    .onChange(of: row.channel.attribute) { _, attribute in
                        row.channel.name = attribute.label
                        row.channel.defaultValue = Self.restingValue(attribute)
                    }
                }
                .onDelete { rows.remove(atOffsets: $0) }
                .onMove { rows.move(fromOffsets: $0, toOffset: $1) }
                Button("Add channel") { rows.append(Row(channel: ProfileChannel(.other, name: "Channel \(rows.count + 1)"))) }
                    .disabled(rows.count >= 512)
            }
        }
        .navigationTitle(name.isEmpty ? "New type" : name)
        .toolbar {
            EditButton()
            Button("Save", action: save).disabled(name.isEmpty || rows.isEmpty)
        }
    }

    /// Color mixes start at full so raising the dimmer gives light straight away.
    private static func restingValue(_ attribute: Attribute) -> Double {
        switch attribute {
        case .red, .green, .blue, .warmWhite, .coolWhite: 1
        case .pan, .tilt: 0.5
        default: 0
        }
    }

    private func save() {
        let profile = FixtureProfile(id: id, name: name, channels: rows.map(\.channel))
        model.edit { state in
            if let i = state.show.customProfiles.firstIndex(where: { $0.id == id }) {
                state.show.customProfiles[i] = profile
            } else {
                state.show.customProfiles.append(profile)
            }
            for i in state.show.fixtures.indices where state.show.fixtures[i].profile.id == id {
                state.show.fixtures[i].profile = profile
            }
        }
        dismiss()
    }
}
