# macOS updates

In a distributed build, choose **openballern → Check for Updates…** from the macOS menu bar. Finish your ride and wait for trainer release before checking. Sparkle shows the available version and asks before installing and reopening openballern. Finish or close the updater before starting another ride. Earlier public builds need a one-time manual installation of a release with the updater.

## Prepare a notarized build

Use an Apple silicon Mac with the project's Developer ID Application signing identity, an authenticated `notarytool` Keychain profile, and the Sparkle release tools matching [Package.swift](Package.swift). Keep the private Sparkle key in the login Keychain under the `openballern` account. Its public key is pinned in [Info.plist](Resources/Info.plist).

```sh
export OPENBALLERN_SIGN_IDENTITY='Developer ID Application: NAME (TEAM_ID)'
export OPENBALLERN_NOTARY_PROFILE='YOUR_KEYCHAIN_PROFILE'
export SPARKLE_BIN='/path/to/Sparkle/bin'
scripts/release-macos.sh 0.2.4 18 v0.2.4-alpha.5 /path/to/empty-parent/openballern-0.2.4
```

Use a new output directory and a build number greater than all previously distributed builds. The script signs the app and nested code, submits to Apple, staples its accepted ticket, and verifies the app extracted from the final ZIP with Gatekeeper. Output includes the macOS ZIP, its SHA-256 checksum, and a signed appcast that points to the supplied tag. Treat these as release candidates until publication is authorized.

## Publish a release

Build from the source commit approved for release. Include the generated `appcast.xml` at [Updates/appcast.xml](Updates/appcast.xml) in the release changes on `dev`. With approval, upload the generated macOS ZIP to the matching GitHub release and verify the public download against its checksum. The app reads the feed from `main`. Publish the archive before the approved promotion so the advertised download is available as soon as the feed changes.

Keep the signed appcast byte-for-byte identical to the generated file. Check for the new version from a copy of the previous updater-enabled build. Verify that installation reopens the newer build and still shows the same local rider library.
