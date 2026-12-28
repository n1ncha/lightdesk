import LightDeskCore
import SwiftUI

struct ScenesView: View {
    @Environment(AppModel.self) private var model
    @State private var storing = false
    @State private var editing: LightScene?

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text("Scenes").font(.largeTitle.bold())
                Spacer()
                Button { storing = true } label: { Label("Store", systemImage: "plus") }
                    .disabled(model.show.fixtures.isEmpty)
                Button { model.edit { $0.step(by: -1) } } label: { Label("Back", systemImage: "backward.fill") }
                    .disabled(model.show.scenes.isEmpty)
                Button { model.edit { $0.step(by: 1) } } label: {
                    Label("Go", systemImage: "play.fill").frame(minWidth: 90)
                }
                .buttonStyle(.borderedProminent)
                .disabled(model.show.scenes.isEmpty)
            }
            .buttonStyle(.bordered)
            .controlSize(.large)

            if model.show.scenes.isEmpty {
                ContentUnavailableView("No scenes yet", systemImage: "square.grid.2x2",
                                       description: Text("Set a look on the Control page, then store it here."))
            } else {
                ScrollView {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 170), spacing: 12)], spacing: 12) {
                        ForEach(Array(model.show.scenes.enumerated()), id: \.element.id) { index, scene in
                            tile(scene, index)
                        }
                    }
                }
                Text("Touch and hold a scene to edit, update or move it. Go steps through them in order.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            BackupButtons()
        }
        .padding(20)
        .sheet(isPresented: $storing) {
            SceneSheet(name: "Scene \(model.show.scenes.count + 1)", fade: 2, isNew: true) { name, fade, selectedOnly in
                let ids = selectedOnly ? model.selection : model.show.fixtures.map(\.id)
                model.edit { $0.show.scenes.append($0.capture(name: name, fadeSeconds: fade, fixtureIDs: ids)) }
            }
        }
        .sheet(item: $editing) { scene in
            SceneSheet(name: scene.name, fade: scene.fadeSeconds, isNew: false) { name, fade, _ in
                change(scene) { $0.name = name; $0.fadeSeconds = fade }
            }
        }
    }

    private func tile(_ scene: LightScene, _ index: Int) -> some View {
        let isActive = model.activeSceneID == scene.id
        return Button { model.edit { $0.recall(scene) } } label: {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 2) {
                    ForEach(model.show.fixtures.filter { scene.look[$0.id] != nil }.prefix(12)) { f in
                        Rectangle().fill(displayColor(f, scene.look[f.id] ?? [:]))
                    }
                }
                .frame(height: 34)
                .background(Color.black)
                .clipShape(RoundedRectangle(cornerRadius: 6))
                Text(scene.name).font(.headline).lineLimit(1)
                Text("\(index + 1) · \(scene.fadeSeconds, specifier: "%.1f") s fade")
                    .font(.caption).foregroundStyle(.secondary)
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.panel, in: RoundedRectangle(cornerRadius: 14))
            .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(isActive ? Color.orange : Color.clear, lineWidth: 3))
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button { editing = scene } label: { Label("Edit name and fade", systemImage: "pencil") }
            Button { update(scene) } label: { Label("Update from current look", systemImage: "arrow.triangle.2.circlepath") }
            Button { move(index, by: -1) } label: { Label("Move earlier", systemImage: "arrow.left") }
                .disabled(index == 0)
            Button { move(index, by: 1) } label: { Label("Move later", systemImage: "arrow.right") }
                .disabled(index == model.show.scenes.count - 1)
            Button(role: .destructive) {
                model.edit { $0.show.scenes.removeAll { $0.id == scene.id } }
            } label: { Label("Delete", systemImage: "trash") }
        }
    }

    private func change(_ scene: LightScene, _ body: (inout LightScene) -> Void) {
        model.edit { state in
            guard let i = state.show.scenes.firstIndex(where: { $0.id == scene.id }) else { return }
            body(&state.show.scenes[i])
        }
    }

    private func update(_ scene: LightScene) {
        let fresh = model.state.capture(name: scene.name, fadeSeconds: scene.fadeSeconds, fixtureIDs: Array(scene.look.keys))
        change(scene) { $0.look = fresh.look; $0.effects = fresh.effects }
    }

    private func move(_ index: Int, by offset: Int) {
        model.edit { state in
            guard state.show.scenes.indices.contains(index), state.show.scenes.indices.contains(index + offset) else { return }
            state.show.scenes.swapAt(index, index + offset)
        }
    }
}

struct SceneSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State var name: String
    @State var fade: Double
    @State private var selectedOnly = false
    let isNew: Bool
    let onSave: (String, Double, Bool) -> Void

    init(name: String, fade: Double, isNew: Bool, onSave: @escaping (String, Double, Bool) -> Void) {
        _name = State(initialValue: name)
        _fade = State(initialValue: fade)
        self.isNew = isNew
        self.onSave = onSave
    }

    var body: some View {
        NavigationStack {
            Form {
                TextField("Name", text: $name)
                Stepper("Fade: \(fade, specifier: "%.1f") seconds", value: $fade, in: 0...60, step: 0.5)
                if isNew && !model.selection.isEmpty {
                    Toggle("Only the \(model.selection.count) selected lights", isOn: $selectedOnly)
                }
            }
            .navigationTitle(isNew ? "Store scene" : "Edit scene")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { onSave(name, fade, selectedOnly); dismiss() }.disabled(name.isEmpty)
                }
            }
        }
        .presentationDetents([.medium])
    }
}
