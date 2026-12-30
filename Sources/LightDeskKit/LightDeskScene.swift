import SwiftUI
import UIKit

/// Shown in the app, to tell whether an update has arrived.
let lightDeskVersion = "35"

public typealias NamedColor = (name: String, r: Double, g: Double, b: Double)

/// What the app is given by its own project: the color buttons and the lights it starts with.
@MainActor
enum Setup {
    static var colors: [NamedColor] = []
    static var makeShow: () -> Show = { Show() }
    static var makePracticeShow: () -> Show = { Show() }
}

/// The whole app. A project only has to show this.
public struct LightDeskScene: Scene {
    @State private var model: AppModel
    @Environment(\.scenePhase) private var phase

    @MainActor
    public init(colors: [NamedColor], lights: @escaping () -> Show, practice: @escaping () -> Show) {
        Setup.colors = colors
        Setup.makeShow = lights
        Setup.makePracticeShow = practice
        _model = State(initialValue: AppModel.shared)
    }

    public var body: some Scene {
        WindowGroup {
            RootView()
                .environment(model)
                .preferredColorScheme(.dark)
                .tint(.orange)
                // Swift Playground's App Preview can start already active, so the
                // change below may never happen. Start here as well.
                .onAppear {
                    UIApplication.shared.isIdleTimerDisabled = true
                    model.startIfNeeded()
                }
        }
        .onChange(of: phase) { _, newPhase in
            switch newPhase {
            case .active:
                UIApplication.shared.isIdleTimerDisabled = true
                model.resume()
            case .background:
                model.saveNow()
                model.pauseListening()
                model.stopRecording()
                model.releasePads()
                model.pauseSong()
                model.stopMeasuring()
                model.stopSyncTest()
            default:
                break
            }
        }
    }
}
