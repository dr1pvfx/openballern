# macOS updates

In a distributed build, choose **openballern → Check for Updates…** from the macOS menu bar. Finish your ride and wait for trainer release before checking. Sparkle shows the available version and asks before installing and reopening openballern. Finish or close the updater before starting another ride. Earlier public builds need a one-time manual installation of a release with the updater.

## Prepare a notarized build

Use an Apple silicon Mac with the project's Developer ID Application signing identity, an authenticated `notarytool` Keychain profile, and the Sparkle release tools matching [Package.swift](Package.swift). Keep the private Sparkle key in the login Keychain under the `openballern` account. Its public key is pinned in [Info.plist](Resources/Info.plist).

```sh
export OPENBALLERN_SIGN_IDENTITY='Developer ID Application: NAME (TEAM_ID)'
export OPENBALLERN_NOTARY_PROFILE='YOUR_KEYCHAIN_PROFILE'
export SPARKLE_BIN='/path/to/Sparkle/bin'
scripts/release-macos.sh 0.1.6 9 v0.1.6-alpha.7 /path/to/empty-parent/openballern-0.1.6
```

Use a new output directory and a build number greater than all previously distributed builds. The script signs the app and nested code, submits to Apple, staples its accepted ticket, and verifies the app extracted from the final ZIP with Gatekeeper. Output includes the macOS ZIP, its SHA-256 checksum, and a signed appcast that points to the supplied tag. Treat these as release candidates until publication is authorized.

## Prepare both Mac editions

The standard archive keeps its original bundle ID, filename and feed. Experimental ULTRA has ID `local.openzwift.ride.ultra`, feed `Updates/ultra.xml` and archive `openballern-ULTRA-macOS-arm64.zip`. Prepare both from the same commit with the same version and build number. Run both packaging commands before changing either checked-in feed. The build number must advance past both feeds.

Install the [ULTRA build prerequisites](Platforms/Ultra/README.md#build-and-ride), including MetaHuman Creator core data. Run the following in a fresh release workspace. Use an existing absolute directory outside the checkout for `$output`. The two release commands require distribution approval and the signing environment above.

```sh
scripts/ultra.sh assets
scripts/ultra.sh metahuman
scripts/package-ultra.sh "$output/renderer"
renderer="$output/renderer/BallernUltra-Mac-Shipping.app"
OPENBALLERN_ULTRA_CHECK=packaged OPENBALLERN_ULTRA_GAME="$renderer/Contents/MacOS/BallernUltra-Mac-Shipping" \
    scripts/heavy -- swift test -Xswiftc -DOPENBALLERN_ULTRA --filter UltraRideTests.testUnrealReceivesTheRide
scripts/release-macos.sh "$version" "$build" "$tag" "$output/normal"
scripts/release-macos.sh "$version" "$build" "$tag" "$output/ultra" --ultra "$renderer"
```

The packaged test needs a [local Hamburg survey](Photogrammetry.md). It exercises socket delivery, the face, the rider, survey loading and orderly shutdown. Repeat against the extracted signed helper under `openballern ULTRA.app/Contents/Helpers/BallernUltra.app`. Verify both archives, copy each signed feed byte for byte, and include both ZIPs in the release and checksum file alongside the Linux server. The website links to the ULTRA asset on GitHub. The server's `/download` continues to serve the standard app.

## Publish a release

Build from the source commit approved for release. Include the generated `appcast.xml` at [Updates/appcast.xml](Updates/appcast.xml) in the release changes on `dev`. With approval, upload the generated macOS ZIP to the matching GitHub release and verify the public download against its checksum. The app reads the feed from `main`. Publish the archive before the approved promotion so the advertised download is available as soon as the feed changes.

Keep the signed appcast byte-for-byte identical to the generated file. Check for the new version from a copy of the previous updater-enabled build. Verify that installation reopens the newer build and still shows the same local rider library.
