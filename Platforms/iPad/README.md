# openballern for iPad

The landscape iPad app runs on iPadOS 17 or later. It shares the Swift ride simulation, Metal renderer, SwiftUI editors, account and multiplayer clients, LiveKit media, and Bluetooth trainer controls with the Mac app. Start with **Demo** to ride without hardware or an account. Demo rides do not update history or FTP.

- Choose **Worlds** for the eight looping courses. **Real Life** includes Hamburg and five other GPX routes, offline scenery, Files import, and optional live scenery and weather.
- Use **−** and **+** for gears or ERG adjustments. Hold the arrows to steer in free roam and the hand button to brake. With proximity chat enabled on a fixed course, hold the microphone to talk. Bluetooth Click controls, gamepads and keyboard shortcuts are also available.
- On a connected trainer, use **End & release** to finish. Losing foreground focus pauses a ride, mutes voice, and requests release of trainer control. A request does not guarantee a mechanical reset. Stop pedaling if resistance feels excessive. Verify pause, release, disconnect and reconnection on a real trainer before relying on them.
- Use the share sheet to save FIT and CSV files or send them to another app. Rider data stays in the app container unless you choose to share it.
- The coach uses local ride cues and spoken workout instructions. Desktop overlays, external CLI/MCP tools, Sparkle, Unreal, the Python map builder and local photogrammetry imports are Mac features. You can import prepared JSON tiles on iPad.

## Build and test

Use Xcode 26.2 or newer, XcodeGen, and an installed iOS simulator runtime. From the repository root, generate the local project after adding or removing files.

```sh
xcodegen generate --spec Platforms/iPad/project.yml
scripts/heavy -- xcodebuild -project Platforms/iPad/openballern.xcodeproj \
    -scheme openballern -derivedDataPath .build/ipad -jobs 2 \
    -destination 'generic/platform=iOS Simulator' build
```

Run `Platforms/iPad/check.sh "$SIMULATOR_ID"` with a dedicated iPad simulator UUID for a debug-only, in-memory check of all eight worlds, six bundled GPX files, Metal readback, gear and ERG changes, interruption, resume, finish, and training modes. This installs the app, terminates any previous instance on that simulator and leaves the simulator booted.

Use a dedicated iPad simulator for UI tests. They change the selected rider's course and exercise demo rides without connecting to a physical sensor. Replace the destination with its simulator ID.

```sh
scripts/heavy -- xcodebuild -project Platforms/iPad/openballern.xcodeproj \
    -scheme openballern -derivedDataPath .build/ipad -jobs 2 \
    -destination "platform=iOS Simulator,id=$SIMULATOR_ID" \
    -parallel-testing-enabled NO -only-testing:RideTests test
```

For device builds, supply the development team in local Xcode settings or pass `DEVELOPMENT_TEAM` to xcodebuild. The generated project is ignored. The app ID is `wtf.finn.openballern`. Keep TestFlight build numbers independent from the Mac update feed. Only sign for distribution or upload with explicit approval.

The app targets 30 frames per second, renders the Metal scene at up to 1600 pixels on its longest edge, and keeps text at the display resolution. Simulator profiles test layout and behavior. They cannot establish sustained frame rate, thermal behavior, Bluetooth reliability or memory pressure on an M1 or earlier chip.
