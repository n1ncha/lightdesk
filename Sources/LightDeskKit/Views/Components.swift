import LightDeskCore
import SwiftUI

extension Color {
    static let desk = Color(red: 0.07, green: 0.07, blue: 0.08)
    static let panel = Color(red: 0.12, green: 0.12, blue: 0.14)
    static let well = Color(red: 0.19, green: 0.19, blue: 0.22)
}

func percent(_ value: Double) -> String { "\(Int((value * 100).rounded()))%" }

/// Where a touch falls along a control, 0...1.
private func fraction(_ position: CGFloat, of length: CGFloat) -> Double {
    Double(min(1, max(0, position / max(1, length))))
}

/// A wide horizontal fader that is easy to grab without looking.
struct Fader: View {
    let label: String
    let value: Double
    var tint: Color = .orange
    let onChange: (Double) -> Void

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Color.well
                tint.opacity(0.75).frame(width: geo.size.width * min(1, max(0, value)))
                HStack {
                    Text(label)
                    Spacer()
                    Text(percent(value)).monospacedDigit()
                }
                .font(.callout.weight(.medium))
                .foregroundStyle(.white)
                .shadow(color: .black, radius: 2)
                .padding(.horizontal, 14)
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { drag in
                onChange(fraction(drag.location.x, of: geo.size.width))
            })
        }
        .frame(height: 48)
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
        .accessibilityValue(percent(value))
        .accessibilityAdjustableAction { direction in
            onChange(min(1, max(0, value + (direction == .increment ? 0.05 : -0.05))))
        }
    }
}

/// Vertical fader used for masters and raw channels.
struct VerticalFader: View {
    let label: String
    let value: Double
    var tint: Color = .orange
    let onChange: (Double) -> Void

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .bottom) {
                Color.well
                tint.opacity(0.8).frame(height: geo.size.height * min(1, max(0, value)))
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { drag in
                onChange(1 - fraction(drag.location.y, of: geo.size.height))
            })
        }
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
        .accessibilityValue(percent(value))
        .accessibilityAdjustableAction { direction in
            onChange(min(1, max(0, value + (direction == .increment ? 0.05 : -0.05))))
        }
    }
}

/// Two-axis touch pad with a marker, used for color and position.
struct TouchPad<Background: View>: View {
    let label: String
    let x: Double
    let y: Double
    let onChange: (Double, Double) -> Void
    @ViewBuilder let background: Background

    var body: some View {
        GeometryReader { geo in
            ZStack {
                background
                Circle()
                    .strokeBorder(.white, lineWidth: 3)
                    .frame(width: 34, height: 34)
                    .shadow(color: .black, radius: 3)
                    .position(x: x * geo.size.width, y: y * geo.size.height)
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { drag in
                onChange(fraction(drag.location.x, of: geo.size.width), fraction(drag.location.y, of: geo.size.height))
            })
        }
        .clipShape(RoundedRectangle(cornerRadius: 12))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
        .accessibilityValue("\(percent(x)), \(percent(y))")
    }
}

struct Panel<Content: View>: View {
    let title: String
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title).font(.headline)
            content
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.panel, in: RoundedRectangle(cornerRadius: 14))
    }
}

/// Buttons for a channel that works in steps.
struct OptionPanel: View {
    @Environment(AppModel.self) private var model
    let fixtures: [Fixture]
    let channel: ProfileChannel

    var body: some View {
        let ids = fixtures.map(\.id)
        let current = channel.option(for: model.state.value(ids[0], channel.key))
        Panel(title: channel.name) {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 84), spacing: 8)], spacing: 8) {
                ForEach(channel.options ?? [], id: \.byte) { option in
                    Button {
                        model.edit {
                            $0.set(ids, channel.key, to: option.value)
                            if channel.isSwitched && option.byte > 0 { $0.turnOnIfDark(ids) }
                        }
                    } label: {
                        Text(option.name)
                            .font(.callout)
                            .multilineTextAlignment(.center)
                            .frame(maxWidth: .infinity, minHeight: 48)
                            .foregroundStyle(.white)
                            .background(option == current ? Color.orange : Color.well, in: RoundedRectangle(cornerRadius: 10))
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(option == current ? .isSelected : [])
                }
            }
            if channel.isSwitched && channel.attribute == .other {
                Text("Runs the light's own show and ignores the other settings. It may flash quickly.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}

/// One panel for each stepped channel among the fixtures.
struct OptionPanels: View {
    let fixtures: [Fixture]

    private var channels: [ProfileChannel] {
        var seen = Set<String>()
        return fixtures.flatMap(\.profile.channels).filter { $0.options != nil && seen.insert($0.key).inserted }
    }

    var body: some View {
        ForEach(channels, id: \.key) { channel in
            OptionPanel(fixtures: fixtures.filter { f in f.profile.channels.contains { $0.key == channel.key } }, channel: channel)
        }
    }
}

/// The color a fixture shows on screen for a set of values.
func displayColor(_ fixture: Fixture, _ v: [String: Double]) -> Color {
    func get(_ a: Attribute) -> Double { v[a.rawValue] ?? fixture.profile.defaultValue(a.rawValue) }
    guard fixture.profile.hasIntensity else { return .gray }
    var r = 0.0, g = 0.0, b = 0.0
    func add(_ amount: Double, _ cr: Double, _ cg: Double, _ cb: Double) {
        r += amount * cr; g += amount * cg; b += amount * cb
    }
    if let choices = fixture.profile.colorChoices {
        let c = choices.option(for: v[choices.key] ?? choices.defaultValue)?.rgb ?? [1, 1, 1]
        add(1, c[0], c[1], c[2])
    } else if fixture.profile.channels.contains(where: { $0.attribute.isEmitter }) {
        add(get(.red), 1, 0, 0); add(get(.green), 0, 1, 0); add(get(.blue), 0, 0, 1)
        add(get(.white), 1, 1, 1); add(get(.amber), 1, 0.6, 0); add(get(.uv), 0.35, 0, 0.8)
        add(get(.warmWhite), 1, 0.75, 0.45); add(get(.coolWhite), 0.8, 0.9, 1)
        let peak = max(1, r, g, b)
        r /= peak; g /= peak; b /= peak
    } else {
        add(1, 1, 0.85, 0.6)
    }
    let d = get(.dimmer)
    return Color(red: r * d, green: g * d, blue: b * d)
}
