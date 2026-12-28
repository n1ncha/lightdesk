import SwiftUI

/// Laid out like a hardware DMX controller: scanner buttons, eight faders with two pages, and scene banks.
struct ScannerDeskView: View {
    @Environment(AppModel.self) private var model
    @AppStorage("allowStrobe") private var allowStrobe = false
    // These are kept, so the controller is as he left it when he comes back.
    @AppStorage("deskScanners") private var savedScanners = "1"
    @AppStorage("deskPageB") private var isPageB = false
    @AppStorage("deskBank") private var savedBank = 0
    @State private var isRecording = false
    /// The scene that's about to be recorded over.
    @State private var replacing: Int?
    /// The last fader moved, for the display.
    @AppStorage("deskChannel") private var lastChannel = 1

    private var scanners: Set<Int> { ScannerDesk.scanners(from: savedScanners) }
    /// There's always a bank with room for one more scene. A kept bank may be gone if scenes were deleted.
    private var banks: Int { model.show.scenes.count / 8 + 1 }
    private var bank: Int { min(max(0, savedBank), banks - 1) }

    private var firstScanner: Int? { scanners.min() }

    var body: some View {
        VStack(spacing: 12) {
            display
            HStack(spacing: 12) {
                scannerButtons.frame(width: 92)
                VStack(spacing: 10) {
                    HStack(spacing: 6) {
                        ForEach(1...8, id: \.self) { n in fader(isPageB ? n + 8 : n) }
                    }
                    pageButton
                }
            }
            sceneButtons
        }
        .padding(14)
        .background(Color.panel, in: RoundedRectangle(cornerRadius: 16))
        .alert("Record over this scene?", isPresented: Binding(get: { replacing != nil }, set: { if !$0 { replacing = nil } })) {
            Button("Record", role: .destructive) {
                if let index = replacing { record(index) }
                replacing = nil
            }
            Button("Cancel", role: .cancel) { replacing = nil }
        } message: {
            Text("The lights as they are now will replace what's in it.")
        }
    }

    // MARK: Display

    private var display: some View {
        HStack(spacing: 24) {
            digits("SCANNER", scanners.isEmpty ? "--" : scanners.sorted().map(String.init).joined(separator: "+"))
            digits("CHANNEL", String(format: "%02d", lastChannel))
            digits("DMX", firstScanner.map { String(format: "%03d", ScannerDesk.address(scanner: $0, channel: lastChannel)) } ?? "---")
            digits("VALUE", firstScanner.map { String(format: "%03d", Int(level($0, lastChannel))) } ?? "---")
            Spacer(minLength: 0)
            digits("BANK", String(format: "%02d", bank + 1))
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .background(Color.black, in: RoundedRectangle(cornerRadius: 8))
    }

    private func digits(_ name: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(name).font(.caption2.bold()).foregroundStyle(.secondary)
            Text(value).font(.system(size: 28, weight: .bold, design: .monospaced)).foregroundStyle(.red)
                .lineLimit(1).minimumScaleFactor(0.4)
        }
    }

    // MARK: Scanners

    private var scannerButtons: some View {
        VStack(spacing: 5) {
            Text("SCANNERS").font(.caption2.bold()).foregroundStyle(.secondary)
            ForEach(1...ScannerDesk.scanners, id: \.self) { n in scannerButton(n) }
        }
    }

    private func scannerButton(_ n: Int) -> some View {
        let isOn = scanners.contains(n)
        let names = ScannerDesk.fixtures(scanner: n, in: model.show).map(\.name).joined(separator: ", ")
        return Button { savedScanners = ScannerDesk.text(for: scanners.symmetricDifference([n])) } label: {
            HStack(spacing: 6) {
                led(isOn, .red)
                Text("\(n)").font(.callout.bold()).monospacedDigit()
                Text(names).font(.caption2).lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 7)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(isOn ? Color.white.opacity(0.28) : Color.well, in: RoundedRectangle(cornerRadius: 6))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Scanner \(n) \(names)")
        .accessibilityAddTraits(isOn ? [.isSelected] : [])
    }

    private func led(_ isOn: Bool, _ color: Color) -> some View {
        Circle().fill(isOn ? color : Color.black).frame(width: 9, height: 9)
    }

    // MARK: Faders

    private func level(_ scanner: Int, _ channel: Int) -> UInt8 {
        let address = ScannerDesk.address(scanner: scanner, channel: channel)
        if let held = model.state.overrides[ScannerDesk.universe]?[address] { return held }
        return model.frames[ScannerDesk.universe]?[address - 1] ?? 0
    }

    private func isLocked(_ channel: Int) -> Bool {
        guard !allowStrobe, !scanners.isEmpty else { return scanners.isEmpty }
        return scanners.allSatisfy { scanner in
            let address = ScannerDesk.address(scanner: scanner, channel: channel)
            return ScannerDesk.patched(address, in: model.show)?.channel.attribute == .strobe
        }
    }

    private func isHeld(_ channel: Int) -> Bool {
        let held = model.state.overrides[ScannerDesk.universe] ?? [:]
        return scanners.contains { held[ScannerDesk.address(scanner: $0, channel: channel)] != nil }
    }

    /// What the channel does, if every chosen scanner agrees.
    private func use(of channel: Int) -> String {
        let names = Set(scanners.compactMap { scanner -> String? in
            let address = ScannerDesk.address(scanner: scanner, channel: channel)
            return ScannerDesk.patched(address, in: model.show)?.channel.name
        })
        if names.count > 1 { return "Mixed" }
        return names.first ?? " "
    }

    private func fader(_ channel: Int) -> some View {
        let value = firstScanner.map { level($0, channel) } ?? 0
        let locked = isLocked(channel)
        return VStack(spacing: 4) {
            Text("\(value)").font(.caption.bold()).monospacedDigit().foregroundStyle(isHeld(channel) ? Color.orange : Color.secondary)
            SliderCap(label: "Channel \(channel) \(use(of: channel))", value: Double(value) / 255) { x in
                lastChannel = channel
                let byte = UInt8((x * 255).rounded())
                model.edit { $0.setFader(channel, scanners: scanners, to: byte, allowStrobe: allowStrobe) }
            }
            .opacity(locked ? 0.3 : 1)
            .disabled(locked)
            .overlay { if locked && !scanners.isEmpty { Image(systemName: "lock.fill").foregroundStyle(.secondary) } }
            Text("\(channel)").font(.callout.bold()).monospacedDigit()
            Text(use(of: channel)).font(.caption2).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.7)
        }
        .frame(maxWidth: .infinity)
    }

    private var pageButton: some View {
        HStack(spacing: 10) {
            Button { isPageB.toggle() } label: {
                HStack(spacing: 10) {
                    led(!isPageB, .green)
                    Text("1–8")
                    Text("PAGE").bold()
                    Text("9–16")
                    led(isPageB, .green)
                }
                .font(.callout).frame(maxWidth: .infinity, minHeight: 40)
                .background(Color.well, in: RoundedRectangle(cornerRadius: 8))
                .contentShape(Rectangle())
            }
            .accessibilityLabel(isPageB ? "Page, channels 9 to 16" : "Page, channels 1 to 8")
            Button { model.edit { $0.clearOverrides() } } label: {
                Text("Let go").font(.callout).frame(width: 90, height: 40)
                    .background(Color.well, in: RoundedRectangle(cornerRadius: 8))
                    .contentShape(Rectangle())
            }
            .disabled(model.state.overrides.isEmpty)
            .accessibilityLabel("Let go of all faders")
        }
        .buttonStyle(.plain)
    }

    // MARK: Scenes

    private var sceneButtons: some View {
        HStack(spacing: 6) {
            key("REC", isOn: isRecording) { isRecording.toggle() }
                .accessibilityLabel(isRecording ? "Cancel recording" : "Record a scene")
                .disabled(model.show.fixtures.isEmpty)
            ForEach(0..<8, id: \.self) { n in sceneButton(bank * 8 + n, n + 1) }
            VStack(spacing: 4) {
                key("▲", isOn: false) { savedBank = min(banks - 1, bank + 1) }.accessibilityLabel("Next bank").disabled(bank >= banks - 1)
                key("▼", isOn: false) { savedBank = max(0, bank - 1) }.accessibilityLabel("Previous bank").disabled(bank == 0)
            }
            .frame(width: 44)
        }
        .frame(height: 64)
    }

    private func key(_ title: String, isOn: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(.callout.bold())
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(isOn ? Color.red : Color.well, in: RoundedRectangle(cornerRadius: 6))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func sceneButton(_ index: Int, _ number: Int) -> some View {
        let scenes = model.show.scenes
        let scene = scenes.indices.contains(index) ? scenes[index] : nil
        // New scenes go in the first empty place, so only that one can be recorded on.
        let canPress = scene != nil || (isRecording && index == scenes.count)
        let isActive = scene != nil && model.activeSceneID == scene?.id
        return Button {
            if isRecording {
                if scene == nil { record(index) } else { replacing = index }
            } else if let scene {
                model.edit { $0.pressScene(scene) }
            }
        } label: {
            VStack(spacing: 3) {
                led(isActive || (isRecording && canPress), isRecording ? .red : .green)
                Text("\(number)").font(.callout.bold())
                Text(scene?.name ?? " ").font(.caption2).lineLimit(1).minimumScaleFactor(0.7)
            }
            .padding(.horizontal, 3)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color.well, in: RoundedRectangle(cornerRadius: 6))
            .opacity(canPress ? 1 : 0.4)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!canPress)
        .accessibilityLabel("Scene \(number) \(scene?.name ?? "empty")")
    }

    private func record(_ index: Int) {
        model.edit { $0.recordScene(at: index) }
        isRecording = false
    }
}

/// A fader with a cap that slides in a slot, like the ones on a real desk.
struct SliderCap: View {
    let label: String
    let value: Double
    let onChange: (Double) -> Void

    private static let cap: CGFloat = 34

    var body: some View {
        GeometryReader { geo in
            let travel = max(1, geo.size.height - Self.cap)
            ZStack(alignment: .top) {
                marks(travel)
                RoundedRectangle(cornerRadius: 3).fill(Color.black).frame(width: 7).frame(maxWidth: .infinity)
                capShape.offset(y: travel * (1 - min(1, max(0, value))))
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { drag in
                // The middle of the cap follows the finger.
                let y = (drag.location.y - Self.cap / 2) / travel
                onChange(Double(1 - min(1, max(0, y))))
            })
        }
        .frame(minHeight: 120)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
        .accessibilityValue("\(Int((value * 255).rounded()))")
        .accessibilityAdjustableAction { direction in
            onChange(min(1, max(0, value + (direction == .increment ? 0.05 : -0.05))))
        }
    }

    private func marks(_ travel: CGFloat) -> some View {
        ForEach(0..<11, id: \.self) { i in
            Color.white.opacity(i % 5 == 0 ? 0.35 : 0.15)
                .frame(width: i % 5 == 0 ? 38 : 26, height: 1)
                .frame(maxWidth: .infinity)
                .offset(y: Self.cap / 2 + travel * CGFloat(i) / 10)
        }
    }

    private var capShape: some View {
        RoundedRectangle(cornerRadius: 5)
            .fill(Color(red: 0.75, green: 0.75, blue: 0.78))
            .overlay(Color.black.frame(height: 2))
            .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(Color.black.opacity(0.5), lineWidth: 1))
            .frame(maxWidth: 46)
            .frame(height: Self.cap)
            .frame(maxWidth: .infinity)
    }
}
