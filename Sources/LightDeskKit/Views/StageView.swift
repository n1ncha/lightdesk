import LightDeskCore
import SwiftUI

/// The beginner page: a pretend stage, a few big controls, and the DMX behind them.
struct StageView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        if model.show.fixtures.isEmpty {
            ContentUnavailableView {
                Label("Your stage is empty", systemImage: "lightbulb")
            } description: {
                Text("Start with some pretend lights. You don't need any equipment.")
            } actions: {
                Button("Use practice lights") { model.loadPracticeLights() }.buttonStyle(.borderedProminent)
            }
        } else {
            VStack(spacing: 14) {
                stage
                ScrollView {
                    if model.selectedFixtures.isEmpty {
                        hint
                    } else {
                        SimpleControls(fixtures: model.selectedFixtures)
                    }
                }
            }
            .padding(16)
        }
    }

    private var stage: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(stageTitle).font(.title2.bold())
                Spacer()
                Button("All lights") { model.selection = model.show.fixtures.map(\.id) }
                Button("Let go") { model.selection = [] }.disabled(model.selection.isEmpty)
            }
            .buttonStyle(.bordered)
            .controlSize(.large)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(alignment: .top, spacing: 6) {
                    ForEach(model.show.fixtures) { StageLight(fixture: $0) }
                }
            }
        }
        .padding(14)
        .background(Color.black, in: RoundedRectangle(cornerRadius: 16))
    }

    private var stageTitle: String {
        let count = model.selection.count
        if model.state.blackout { return "Blackout is on" }
        return count == 0 ? "Tap a light" : (count == 1 ? "1 light picked" : "\(count) lights picked")
    }

    private var hint: some View {
        VStack(spacing: 10) {
            Image(systemName: "hand.tap.fill").font(.largeTitle).foregroundStyle(.orange)
            Text("Tap one or more lights on the stage, then pick a color.").font(.title3)
            Text("Or open Scenes and tap one to see a whole look at once.").foregroundStyle(.secondary)
        }
        .padding(40)
        .frame(maxWidth: .infinity)
    }
}

/// The light spreading out below a lamp.
struct Beam: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.midX - 7, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.midX + 7, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
        path.closeSubpath()
        return path
    }
}

struct StageLight: View {
    @Environment(AppModel.self) private var model
    let fixture: Fixture

    var body: some View {
        let values = model.state.resolved(fixture)
        let brightness = (values["dimmer"] ?? 0) * (model.state.blackout ? 0 : model.state.master)
        let color = displayColor(fixture, values.merging(["dimmer": 1]) { _, full in full })
        let isPicked = model.selection.contains(fixture.id)
        let moves = fixture.profile.hasPosition
        let swing = moves ? ((values["pan"] ?? 0.5) - 0.5) * 70 : 0
        let reach = moves ? 0.6 + 0.4 * (values["tilt"] ?? 0.5) : 0.8

        Button { model.toggle(fixture.id) } label: {
            VStack(spacing: 4) {
                Text(fixture.name).font(.callout.bold()).lineLimit(1)
                Circle()
                    .fill(color.opacity(max(0.12, brightness)))
                    .overlay(Circle().strokeBorder(isPicked ? Color.orange : Color.gray, lineWidth: isPicked ? 5 : 2))
                    .frame(width: 48, height: 48)
                Beam()
                    .fill(LinearGradient(colors: [color.opacity(0.9 * brightness), color.opacity(0.05 * brightness)],
                                         startPoint: .top, endPoint: .bottom))
                    .frame(width: 76, height: 150 * reach)
                    .rotationEffect(.degrees(-swing), anchor: .top)
                    .frame(height: 150, alignment: .top)
            }
            .frame(width: 100)
            .padding(.vertical, 8)
            .background(isPicked ? Color.well.opacity(0.6) : Color.clear, in: RoundedRectangle(cornerRadius: 12))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(fixture.name)
        .accessibilityValue(percent(brightness))
        .accessibilityAddTraits(isPicked ? .isSelected : [])
    }
}

struct SimpleControls: View {
    @Environment(AppModel.self) private var model
    let fixtures: [Fixture]
    @State private var savedName: String?

    private let tricks: [(kind: EffectKind, name: String, icon: String)] = [
        (.pulse, "Breathe", "wind"), (.chase, "Chase", "figure.run"),
        (.rainbow, "Rainbow", "rainbow"), (.circle, "Circles", "arrow.triangle.2.circlepath"),
    ]

    var body: some View {
        let ids = fixtures.map(\.id)
        // Lights with fixed colors follow along when picked together with full-color ones.
        let colored = fixtures.contains { $0.profile.hasColor }
            ? fixtures.filter { $0.profile.hasColor || $0.profile.colorChoices != nil } : []
        let movers = fixtures.filter { $0.profile.hasPosition }.map(\.id)
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 300), spacing: 14, alignment: .top)], spacing: 14) {
            Panel(title: "Brightness") {
                Fader(label: "Bright", value: model.state.value(ids[0], "dimmer")) { level in
                    model.edit { $0.set(ids, "dimmer", to: level) }
                }
                HStack {
                    Button { model.edit { $0.set(ids, "dimmer", to: 0) } } label: {
                        Text("Off").frame(maxWidth: .infinity, minHeight: 36)
                    }
                    Button { model.edit { $0.set(ids, "dimmer", to: 1) } } label: {
                        Text("Full").frame(maxWidth: .infinity, minHeight: 36)
                    }
                }
                .buttonStyle(.bordered)
                if fixtures.contains(where: { $0.profile.isOnOff }) {
                    Text("The Kinta can't dim. It's either on or off.").font(.caption).foregroundStyle(.secondary)
                }
            }
            if !colored.isEmpty { ColorPanel(fixtures: colored, turnsOn: true) }
            OptionPanels(fixtures: fixtures)
            if !movers.isEmpty {
                Panel(title: "Aim") {
                    TouchPad(label: "Aim", x: model.state.value(movers[0], "pan"),
                             y: model.state.value(movers[0], "tilt")) { x, y in
                        model.edit { $0.set(movers, "pan", to: x); $0.set(movers, "tilt", to: y) }
                    } background: {
                        Color.well
                    }
                    .frame(height: 180)
                }
            }
            Panel(title: "Tricks") {
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)], spacing: 8) {
                    ForEach(tricks, id: \.name) { trick in trickButton(trick.kind, trick.name, trick.icon) }
                }
                Text("Tap BPM in time with a song to change the speed.").font(.caption).foregroundStyle(.secondary)
            }
            Panel(title: "Save it") {
                Button { save() } label: {
                    Label("Save this look as a scene", systemImage: "star.fill").frame(maxWidth: .infinity, minHeight: 40)
                }
                .buttonStyle(.borderedProminent)
                if let savedName { Text("Saved as \(savedName). Find it in Scenes.").font(.callout) }
                Button("Start these lights over") { model.edit { $0.reset(ids) } }.buttonStyle(.bordered)
            }
            DMXPanel(fixture: fixtures[0])
        }
    }

    private func trickButton(_ kind: EffectKind, _ name: String, _ icon: String) -> some View {
        let able = fixtures.filter { kind.works(with: $0.profile) }.map(\.id)
        let running = model.state.effects.filter { effect in
            effect.kind == kind && effect.fixtureIDs.contains(where: able.contains)
        }
        return Button {
            model.edit { state in
                if running.isEmpty {
                    state.turnOnIfDark(able)
                    state.apply(Effect(kind: kind, fixtureIDs: able, cyclesPerBeat: 0.25, depth: 1))
                } else {
                    for effect in running { state.removeEffect(effect.id) }
                }
            }
        } label: {
            Label(name, systemImage: icon)
                .frame(maxWidth: .infinity, minHeight: 48)
                .foregroundStyle(.white)
                .background(running.isEmpty ? Color.well : Color.orange, in: RoundedRectangle(cornerRadius: 10))
        }
        .buttonStyle(.plain)
        .disabled(able.isEmpty)
        .opacity(able.isEmpty ? 0.35 : 1)
        .accessibilityValue(running.isEmpty ? "Off" : "On")
    }

    private func save() {
        let name = "My scene \(model.show.scenes.count + 1)"
        let everyone = model.show.fixtures.map(\.id)
        model.edit { $0.show.scenes.append($0.capture(name: name, fadeSeconds: 2, fixtureIDs: everyone)) }
        savedName = name
    }
}

/// Shows the real numbers behind the picture.
struct DMXPanel: View {
    @Environment(AppModel.self) private var model
    let fixture: Fixture

    var body: some View {
        Panel(title: "What's happening: \(fixture.name)") {
            Text("Every light listens to its own DMX channels. Each channel is just a number from 0 to 255. Move something and watch!")
                .font(.callout).foregroundStyle(.secondary)
            ForEach(Array(fixture.profile.channels.enumerated()), id: \.offset) { offset, channel in
                row(number: fixture.address + offset, name: channel.name + (channel.isFine ? " (fine)" : ""),
                    tint: tint(channel.attribute))
            }
            Text("This light's address is \(fixture.address). That's the number of its first channel.")
                .font(.callout)
        }
    }

    private func row(number: Int, name: String, tint: Color) -> some View {
        let value = number <= 512 ? Int(model.frames[fixture.universe]?[number - 1] ?? 0) : 0
        return HStack(spacing: 10) {
            Text("\(number)").monospacedDigit().foregroundStyle(.secondary).frame(width: 34)
            Text(name).lineLimit(1).frame(width: 96, alignment: .leading)
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Color.well
                    tint.frame(width: geo.size.width * Double(value) / 255)
                }
            }
            .frame(height: 14)
            .clipShape(RoundedRectangle(cornerRadius: 7))
            Text("\(value)").font(.headline).monospacedDigit().frame(width: 40)
        }
        .accessibilityElement(children: .combine)
    }

    private func tint(_ attribute: Attribute) -> Color {
        switch attribute {
        case .red: .red
        case .green: .green
        case .blue: Color(red: 0.2, green: 0.4, blue: 1)
        case .dimmer: .orange
        default: .gray
        }
    }
}
