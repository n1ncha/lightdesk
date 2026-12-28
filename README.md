# LightDesk

An iPad app for learning to run stage lights. It controls DMX lights over Art-Net.

This is the app's code as a Swift package, for a small app project in Swift Playground or Xcode:

```swift
import LightDeskKit
import SwiftUI

@main
struct MyApp: App {
    var body: some Scene {
        LightDeskScene(colors: [("Red", 1, 0, 0), ("Blue", 0, 0, 1)], lights: { Show() }, practice: { Show() })
    }
}
```

The project needs the Local Network capability. Microphone and Media Library are for songs.

The engine is tested with `swift test` on a Mac.

Strobe and fast flashing can trigger seizures. Strobe controls are hidden until they're turned on.

## Releases

Projects follow numbered releases, because Swift Playground may not pick up new commits on a branch. App version 15 is tag `1.15.0`. To publish an update, raise `lightDeskVersion` in `LightDeskScene.swift` and push to `main`; a GitHub Action makes the release.
