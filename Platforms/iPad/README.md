# openballern for iPad

The landscape iPad app runs on iPadOS 17 or later. It shares the Swift ride simulation, Metal renderer, SwiftUI editors, account and multiplayer clients, LiveKit media, and Bluetooth trainer controls with the Mac app. Choose **Continue offline** to browse rides without an account. In production, choose **Pair trainer** and connect a compatible trainer to start riding. For a guided start on a built-in free ride, open **Settings → First ride**. **Start demo** is available only in Debug builds. Demo rides do not update history or FTP.

- Choose **Worlds** for 24 road routes, a 400 m outdoor velodrome under **Track** and [the full Nordschleife and 160 championship layouts](../../GrandPrix.md) under **Grand Prix**. **Flat · 0%** includes straight roads of 5, 10, 20 and 40 km. **Real world** includes Atlas and RSVE routes, **Use own GPX** for Files, GPS free roam and [route preloading](../../MapStudio.md). Choose **ERG workout** for workouts, FTP tests and the Builder. Open **Advanced options** for weather and ride controls. Tap the gear in the header for settings and help.
- Use **−** and **+** for gears or ERG adjustments. Hold the arrows to steer in free roam and the hand button to brake. With proximity chat enabled on a fixed course, hold the microphone to talk. Bluetooth Click controls, gamepads and keyboard shortcuts are also available.
- On a connected trainer, use **End & release** to finish. Losing foreground focus pauses a ride, mutes voice, and requests release of trainer control. A request does not guarantee a mechanical reset. Stop pedaling if resistance feels excessive. Verify pause, release, disconnect and reconnection on a real trainer before relying on them.
- Use the share sheet to save FIT and CSV files or send them to another app. Rider data stays in the app container unless you choose to share it.
- Open **Settings → Coach** for local ride cues and spoken workout instructions. Desktop overlays, external CLI/MCP tools and Sparkle are Mac features.

## Install on your own iPad

This is a local development install from a Mac. A free Apple Account with a [Personal Team](https://developer.apple.com/help/account/basics/about-your-developer-account) works. Its provisioning profile lasts seven days. To renew, rebuild and reinstall with the same team and bundle ID. Leave the existing app in place to preserve local rides.

**For coding agents** — Work from the repository root in the requested checkout. Read [AGENTS.md](../../AGENTS.md). Use the native iOS project below. The Mac build script and simulator products cannot be installed on an iPad. Keep credentials, device IDs and signing settings local. The owner handles passwords, verification codes, trust prompts and passcodes directly on their devices. This procedure does not authorize distribution signing, TestFlight or an upload.

### 1. Prepare the Mac

Install the full version of Xcode 26.2 or newer with iOS support for the connected iPad. Open Xcode once to complete setup. Install XcodeGen with `brew install xcodegen` if missing. The first build needs internet access to resolve LiveKit and its dependencies. If the generated project already has local signing settings, reuse it and skip generation unless the project inputs changed.

```sh
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
xcodebuild -version
xcrun --sdk iphoneos --show-sdk-version
xcodegen generate --spec Platforms/iPad/project.yml
open Platforms/iPad/openballern.xcodeproj
```

Adjust `DEVELOPER_DIR` if Xcode lives elsewhere. The generated project is ignored by Git. Regenerate it when the file list or [project spec](project.yml) changes. Regeneration, including via `check.sh`, can reset local signing choices. Reapply them before the next device build.

### 2. Pair and configure signing

1. **Owner** — Sign in under **Xcode → Settings → Apple Accounts**. Connect the unlocked iPad with a USB data cable. Allow the connection on the Mac and tap **Trust** on the iPad when prompted.
2. **Owner** — Once pairing starts, enable [Developer Mode](https://developer.apple.com/documentation/xcode/enabling-developer-mode-on-a-device) under **Settings → Privacy & Security** on the iPad. Restart, confirm and unlock it. If the switch is missing, start pairing in Xcode first.
3. **Agent or owner** — In the project navigator select **openballern → Targets → openballern → Signing & Capabilities**. Enable **Automatically manage signing** and select the owner's team. For a personal copy use a unique bundle identifier such as `com.yourhandle.openballern`, replacing `yourhandle`. Use the default `wtf.finn.openballern` only with its owning team. Change only the generated app target. Keep [project.yml](project.yml) unchanged.
4. Choose the **openballern** scheme and the physical iPad as the [run destination](https://developer.apple.com/documentation/xcode/running-your-app-on-simulated-or-physical-devices). Wait for device preparation and package resolution. Resolve any signing warning before continuing. Register the iPad if prompted for this team.

### 3. Build, install and launch

Find the physical iPad in the destinations below. Copy its hardware UDID from the `platform:iOS` row into `IPAD_UDID`. Skip simulators and generic destinations. If several iPads are available, confirm the intended device with the owner.

```sh
scripts/heavy -- xcodebuild -project Platforms/iPad/openballern.xcodeproj \
    -scheme openballern -derivedDataPath .build/ipad-device -showdestinations
```

In the same shell, replace both example values with the selected device ID and the exact identifier configured above.

```sh
IPAD_UDID='your-physical-ipad-udid'
BUNDLE_ID='com.yourhandle.openballern'
```

If supplying the team from the command line, add `DEVELOPMENT_TEAM="$TEAM_ID"` before `build` with the owner's local team ID. The provisioning flags let Xcode register that device and manage development signing with Apple. Run the block as a unit so a failed build cannot install stale output.

```sh
(
    set -eu
    : "${IPAD_UDID:?Set IPAD_UDID to the physical iPad UDID}"
    : "${BUNDLE_ID:?Set BUNDLE_ID to the app target bundle identifier}"
    scripts/heavy -- xcodebuild -project Platforms/iPad/openballern.xcodeproj \
        -scheme openballern -configuration Debug -jobs 2 \
        -derivedDataPath .build/ipad-device \
        -destination "platform=iOS,id=$IPAD_UDID" \
        -allowProvisioningUpdates -allowProvisioningDeviceRegistration build

    app=.build/ipad-device/Build/Products/Debug-iphoneos/openballern.app
    test "$(plutil -extract CFBundleIdentifier raw "$app/Info.plist")" = "$BUNDLE_ID"
    test -f "$app/embedded.mobileprovision"
    codesign --verify --strict "$app"
    xcrun devicectl device install app --device "$IPAD_UDID" "$app"
    xcrun devicectl device process launch --device "$IPAD_UDID" "$BUNDLE_ID"
)
```

If the iPad is unavailable, unlock it, reconnect and check the destination again. For a signing failure, recheck the selected team and bundle ID in Xcode. If iPadOS reports **Untrusted Developer**, verify the owner's developer identity under **Settings → General → VPN & Device Management** before trusting it and reopening the app. Avoid deleting the app during troubleshooting.

### 4. Verify on the iPad

For the Debug install above, have the owner open **openballern** in landscape, choose **Start demo**, check that the road moves, pause, resume and tap the checkered flag to finish. Confirm **New ride** appears. No trainer or game account is needed. Report build, install, launch and the on-screen check separately. If no iPad is connected, report device verification as pending.

For maintainers, keep TestFlight build numbers independent from the Mac update feed. Only sign for distribution or upload with explicit approval.

## Simulator checks

Use an installed iOS simulator runtime. From the repository root, generate the local project after adding or removing files.

```sh
xcodegen generate --spec Platforms/iPad/project.yml
scripts/heavy -- xcodebuild -project Platforms/iPad/openballern.xcodeproj \
    -scheme openballern -derivedDataPath .build/ipad -jobs 2 \
    -destination 'generic/platform=iOS Simulator' build
```

Run `Platforms/iPad/check.sh "$SIMULATOR_ID"` with a dedicated iPad simulator UUID for a debug-only, in-memory check of all 186 virtual routes, six bundled GPX files, Metal readback, gear and ERG changes, interruption, resume, finish, and training modes. This installs the app, terminates any previous instance on that simulator and leaves the simulator booted.

Use a dedicated iPad simulator for UI tests. They change the selected rider's course and exercise demo rides without connecting to a physical sensor. Replace the destination with its simulator ID.

```sh
scripts/heavy -- xcodebuild -project Platforms/iPad/openballern.xcodeproj \
    -scheme openballern -derivedDataPath .build/ipad -jobs 2 \
    -destination "platform=iOS Simulator,id=$SIMULATOR_ID" \
    -parallel-testing-enabled NO -only-testing:RideTests test
```

To test production ride availability in the simulator, add `-configuration Debug 'SWIFT_ACTIVE_COMPILATION_CONDITIONS='` to the UI test command. This runs the trainer-only setup check without packaging a release.

The app targets 30 frames per second, renders the Metal scene at up to 1600 pixels on its longest edge, and keeps text at the display resolution. Simulator profiles test layout and behavior. They cannot establish sustained frame rate, thermal behavior, Bluetooth reliability or memory pressure on an M1 or earlier chip.
