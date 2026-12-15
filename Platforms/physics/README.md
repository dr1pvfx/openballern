# Optional WebAssembly ride physics

The macOS game and this experiment call the same `RoadLoad.step` implementation. The test rig uses a bicycle and rider with 84 kg total mass, 1.8 kg of equivalent wheel inertia, 0.32 m² drag area, 0.004 rolling coefficient and standard air. Supply simulated wheel power and the current grade. Device control and rider settings stay outside this experiment.

## Build and check

Use [Swift 6.4.2 with its matching WebAssembly SDK](https://www.swift.org/documentation/articles/wasm-getting-started.html), `wasm-ld` and Node.js. The following commands download the SDK into this worktree only. Its SHA-256 comes from the [Swift release index](https://www.swift.org/api/v1/install/releases.json).

```sh
set -e
stage=.build/portable-physics
mkdir -p "$stage"
curl -fLSs https://download.swift.org/swift-6.4.2-release/wasm-sdk/swift-6.4.2-RELEASE/swift-6.4.2-RELEASE_wasm.artifactbundle.tar.gz -o "$stage/sdk.tar.gz"
echo "83baca83553f8c443cda7b84800912e6e709c3acd2e7ebf277794ca5836c0da5  $stage/sdk.tar.gz" | shasum -a 256 -c -
tar -xzf "$stage/sdk.tar.gz" -C "$stage"
Platforms/physics/build.sh
```

Use the Swift.org compiler for this target. Apple Swift bundled with Xcode may lack the WebAssembly backend. Swift.org 6.2.3 also works with the matching 6.2.3 SDK.

Set `WASM_SDK` to an existing SDK's `wasm32-unknown-wasip1` directory to skip the download. Set `WASM_SWIFTC` and `WASM_LD` to override the compiler and linker on PATH. The script runs under `scripts/heavy` and writes `.build/portable-physics/physics.wasm` only after Node checks the import list, reference speeds, coasting and a partial-step stop.

## Calling convention

The instance needs no host imports. For each small time step, call `speed(previousSpeed, wheelWatts, gradePercent, seconds)` to return the new speed in m/s, then `meters()` for the distance traveled in that step. Read the distance before the next speed call. Keep total distance and simulation time in the caller.
