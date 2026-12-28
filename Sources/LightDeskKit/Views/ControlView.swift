import LightDeskCore
import SwiftUI

struct ControlView: View {
    @Environment(AppModel.self) private var model
    let openPatch: () -> Void
    @State private var namingGroup = false
    @State private var groupName = ""

    var body: some View {
        if model.show.fixtures.isEmpty {
            ContentUnavailableView {
                Label("No lights yet", systemImage: "lightbulb")
            } description: {
                Text("Add your fixtures and their DMX addresses to start.")
            } actions: {
                Button("Open Patch", action: openPatch).buttonStyle(.borderedProminent)
            }
        } else {
            HStack(spacing: 0) {
                fixtures.frame(maxWidth: .infinity)
                ProgrammerView().frame(width: 400)
            }
        }
    }

    private var fixtures: some View {
        VStack(alignment: .leading, spacing: 12) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack {
                    Button("All") { model.selection = model.show.fixtures.map(\.id) }
                    Button("None") { model.selection = [] }.disabled(model.selection.isEmpty)
                    ForEach(model.show.groups) { group in
                        Button(group.name) { model.selection = group.fixtureIDs }
                            .contextMenu {
                                Button("Delete group", role: .destructive) {
                                    model.edit { $0.show.groups.removeAll { $0.id == group.id } }
                                }
                            }
                    }
                    Button { groupName = ""; namingGroup = true } label: {
                        Label("Group", systemImage: "plus")
                    }
                    .disabled(model.selection.isEmpty)
                }
                .buttonStyle(.bordered)
                .controlSize(.large)
            }
            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 104), spacing: 10)], spacing: 10) {
                    ForEach(model.show.fixtures) { FixtureTile(fixture: $0) }
                }
            }
        }
        .padding(16)
        .alert("New group", isPresented: $namingGroup) {
            TextField("Name", text: $groupName)
            Button("Save") {
                let name = groupName.isEmpty ? "Group \(model.show.groups.count + 1)" : groupName
                let ids = model.selection
                model.edit { $0.show.groups.append(FixtureGroup(name: name, fixtureIDs: ids)) }
            }
            Button("Cancel", role: .cancel) {}
        }
    }
}

struct FixtureTile: View {
    @Environment(AppModel.self) private var model
    let fixture: Fixture

    var body: some View {
        let values = model.state.resolved(fixture)
        let position = model.selection.firstIndex(of: fixture.id)
        Button { model.toggle(fixture.id) } label: {
            VStack(spacing: 8) {
                Circle()
                    .fill(displayColor(fixture, values))
                    .overlay(Circle().strokeBorder(.white.opacity(0.25)))
                    .frame(width: 44, height: 44)
                Text(fixture.name).font(.caption).lineLimit(1)
                Text(fixture.profile.hasIntensity ? percent(values["dimmer"] ?? 0) : "–")
                    .font(.caption2).monospacedDigit().foregroundStyle(.secondary)
            }
            .padding(10)
            .frame(maxWidth: .infinity)
            .background(Color.panel, in: RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12)
                .strokeBorder(position == nil ? Color.clear : Color.orange, lineWidth: 3))
            .overlay(alignment: .topTrailing) {
                if let position {
                    Text("\(position + 1)").font(.caption2.bold()).padding(8).foregroundStyle(.orange)
                }
            }
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(position == nil ? [] : .isSelected)
    }
}

/// Controls for whatever is selected.
struct ProgrammerView: View {
    @Environment(AppModel.self) private var model
    @AppStorage("allowStrobe") private var allowStrobe = false

    private struct Parameter: Identifiable {
        let key: String, label: String
        let attribute: Attribute
        var id: String { key }
    }

    var body: some View {
        let fixtures = model.selectedFixtures
        ScrollView {
            VStack(spacing: 14) {
                if fixtures.isEmpty {
                    ContentUnavailableView("Nothing selected", systemImage: "hand.tap",
                                           description: Text("Tap lights to control them."))
                        .padding(.top, 80)
                } else {
                    controls(fixtures)
                }
                if !model.effects.isEmpty { RunningEffects() }
            }
            .padding(16)
        }
        .background(Color.black.opacity(0.25))
    }

    @ViewBuilder
    private func controls(_ fixtures: [Fixture]) -> some View {
        let ids = fixtures.map(\.id)
        HStack {
            Text(fixtures.count == 1 ? fixtures[0].name : "\(fixtures.count) lights").font(.title3.bold())
            Spacer()
            Button("Reset") { model.edit { $0.reset(ids) } }.buttonStyle(.bordered)
        }
        if fixtures.contains(where: { $0.profile.hasIntensity }) {
            Panel(title: "Intensity") {
                Fader(label: "Level", value: value(fixtures, "dimmer")) { set(ids, "dimmer", $0) }
                HStack {
                    ForEach([0.0, 0.25, 0.5, 0.75, 1.0], id: \.self) { level in
                        Button(percent(level)) { set(ids, "dimmer", level) }.frame(maxWidth: .infinity)
                    }
                }
                .buttonStyle(.bordered)
            }
        }
        let colored = fixtures.filter { $0.profile.hasColor }
        if !colored.isEmpty { ColorPanel(fixtures: colored) }

        OptionPanels(fixtures: fixtures)

        let others = parameters(fixtures)
        let emitters = others.filter { $0.attribute.isEmitter }
        if !emitters.isEmpty {
            Panel(title: "Emitters") { faders(emitters, fixtures) }
        }
        let movers = fixtures.filter { $0.profile.hasPosition }
        if !movers.isEmpty {
            let moverIDs = movers.map(\.id)
            Panel(title: "Position") {
                TouchPad(label: "Pan and tilt", x: value(movers, "pan"), y: 1 - value(movers, "tilt")) { x, y in
                    model.edit { $0.set(moverIDs, "pan", to: x); $0.set(moverIDs, "tilt", to: 1 - y) }
                } background: {
                    ZStack {
                        Color.well
                        Rectangle().fill(.white.opacity(0.15)).frame(width: 1)
                        Rectangle().fill(.white.opacity(0.15)).frame(height: 1)
                    }
                }
                .frame(height: 220)
                Button("Center") {
                    model.edit { $0.set(moverIDs, "pan", to: 0.5); $0.set(moverIDs, "tilt", to: 0.5) }
                }
                .buttonStyle(.bordered)
            }
        }
        let rest = others.filter { !$0.attribute.isEmitter }
        if !rest.isEmpty {
            Panel(title: "More") { faders(rest, fixtures) }
        }
        EffectButtons(fixtures: fixtures)
    }

    private func faders(_ parameters: [Parameter], _ fixtures: [Fixture]) -> some View {
        ForEach(parameters) { p in
            let targets = fixtures.filter { f in f.profile.channels.contains { $0.key == p.key } }
            Fader(label: p.label, value: value(targets, p.key)) { set(targets.map(\.id), p.key, $0) }
        }
    }

    /// Parameters that have no dedicated control above.
    private func parameters(_ fixtures: [Fixture]) -> [Parameter] {
        var seen = Set<String>(), result: [Parameter] = []
        for f in fixtures {
            for c in f.profile.channels where !c.isFine && c.attribute != .dimmer && c.options == nil {
                if c.attribute == .strobe && !allowStrobe { continue }
                if f.profile.hasColor && [.red, .green, .blue].contains(c.attribute) { continue }
                if f.profile.hasPosition && [.pan, .tilt].contains(c.attribute) { continue }
                if seen.insert(c.key).inserted {
                    result.append(Parameter(key: c.key, label: c.attribute == .other ? c.name : c.attribute.label, attribute: c.attribute))
                }
            }
        }
        return result
    }

    private func value(_ fixtures: [Fixture], _ key: String) -> Double {
        fixtures.first.map { model.state.value($0.id, key) } ?? 0
    }

    private func set(_ ids: [UUID], _ key: String, _ value: Double) {
        model.edit { $0.set(ids, key, to: value) }
    }
}

struct ColorPanel: View {
    @Environment(AppModel.self) private var model
    let fixtures: [Fixture]
    /// Beginner mode: picking a color for dark lights also turns them on.
    let turnsOn: Bool
    /// Remembers hue at the white edge of the pad, where RGB alone has none.
    @State private var lastHue = 0.0

    init(fixtures: [Fixture], turnsOn: Bool = false) {
        self.fixtures = fixtures
        self.turnsOn = turnsOn
    }

    var body: some View {
        let ids = fixtures.map(\.id)
        let id = ids[0]
        let hs = ColorMath.hueSaturation(r: model.state.value(id, "red"), g: model.state.value(id, "green"),
                                         b: model.state.value(id, "blue"))
        Panel(title: "Color") {
            TouchPad(label: "Hue and saturation", x: hs.saturation == 0 ? lastHue : hs.hue, y: 1 - hs.saturation) { x, y in
                lastHue = x
                // Stop just short of 1, which would wrap the marker back to the left edge.
                let c = ColorMath.rgb(hue: min(x, 0.999), saturation: 1 - y)
                pick(ids, c.r, c.g, c.b)
            } background: {
                ZStack {
                    LinearGradient(colors: (0...12).map { Color(hue: Double($0) / 12, saturation: 1, brightness: 1) },
                                   startPoint: .leading, endPoint: .trailing)
                    LinearGradient(colors: [.white.opacity(0), .white], startPoint: .top, endPoint: .bottom)
                }
            }
            .frame(height: 180)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 5), spacing: 8) {
                ForEach(Setup.colors, id: \.name) { s in
                    Button { pick(ids, s.r, s.g, s.b) } label: {
                        RoundedRectangle(cornerRadius: 8)
                            .fill(Color(red: s.r, green: s.g, blue: s.b))
                            .frame(height: 44)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(s.name)
                }
            }
        }
    }
}

extension ColorPanel {
    private func pick(_ ids: [UUID], _ r: Double, _ g: Double, _ b: Double) {
        model.edit {
            $0.setColor(ids, r: r, g: g, b: b)
            if turnsOn { $0.turnOnIfDark(ids) }
        }
    }
}

extension ControlState {
    /// Brings lights to full if every one of them is at zero.
    mutating func turnOnIfDark(_ ids: [UUID]) {
        if ids.allSatisfy({ value($0, "dimmer") == 0 }) { set(ids, "dimmer", to: 1) }
    }
}


struct EffectButtons: View {
    @Environment(AppModel.self) private var model
    @AppStorage("allowStrobe") private var allowStrobe = false
    let fixtures: [Fixture]

    var body: some View {
        Panel(title: "Add effect") {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 3), spacing: 8) {
                ForEach(EffectKind.allCases.filter { $0 != .strobe || allowStrobe }) { kind in
                    let ids = fixtures.filter { kind.works(with: $0.profile) }.map(\.id)
                    Button { add(kind, ids) } label: {
                        Text(kind.label).frame(maxWidth: .infinity, minHeight: 32)
                    }
                    .buttonStyle(.bordered)
                    .disabled(ids.isEmpty)
                }
            }
            Text("Effects run in the order you selected the lights.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    private func add(_ kind: EffectKind, _ ids: [UUID]) {
        let effect = Effect(kind: kind, fixtureIDs: ids, cyclesPerBeat: kind == .strobe ? 1 : 0.25,
                            depth: kind == .circle ? 0.5 : 1, spread: kind == .strobe ? 0 : 1)
        model.edit { $0.apply(effect) }
    }
}

struct RunningEffects: View {
    @Environment(AppModel.self) private var model
    private let rates: [(label: String, value: Double)] = [
        ("16 beats", 0.0625), ("8 beats", 0.125), ("4 beats", 0.25), ("2 beats", 0.5), ("1 beat", 1), ("½ beat", 2),
    ]

    var body: some View {
        Panel(title: "Running effects") {
            ForEach(model.effects) { effect in
                VStack(spacing: 8) {
                    HStack {
                        Text("\(effect.kind.label) · \(effect.fixtureIDs.count)").font(.callout.bold())
                        Spacer()
                        Picker("Cycle length", selection: Binding(
                            get: { effect.cyclesPerBeat },
                            set: { rate in update(effect) { $0.cyclesPerBeat = rate } }
                        )) {
                            ForEach(rates, id: \.value) { Text($0.label).tag($0.value) }
                        }
                        Button(role: .destructive) { model.edit { $0.removeEffect(effect.id) } } label: {
                            Image(systemName: "xmark.circle.fill").font(.title2).frame(width: 44, height: 44)
                        }
                        .accessibilityLabel("Stop \(effect.kind.label)")
                    }
                    Fader(label: effect.kind == .circle ? "Size" : "Depth", value: effect.depth) { depth in
                        update(effect) { $0.depth = depth }
                    }
                    if effect.kind != .chase {
                        Fader(label: "Spread", value: effect.spread) { spread in update(effect) { $0.spread = spread } }
                    }
                }
            }
        }
    }

    private func update(_ effect: Effect, _ change: (inout Effect) -> Void) {
        var copy = effect
        change(&copy)
        model.edit { $0.updateEffect(copy) }
    }
}
