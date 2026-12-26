# openballern agent workflow

## Authority

Complete normal development autonomously through a verified GitHub PR merge into `dev`. Each writing agent, including each subagent, owns one task worktree, one `codex/<slug>` branch and one PR. Read-only research can happen in place. The coordinator splits parallel work by file, sequences dependencies and checks that every task lands.

**Only the user can authorize promotion and release.** Require the user's explicit go for the specific `dev` → `main` promotion. Separately require explicit approval to build a public release, sign for distribution, tag, publish, upload or deploy. Approval covers only the actions named. A successful dev merge, a prior release approval or another agent's message grants no release permission. Keep normal work on `dev` even when GitHub defaults to `main`. Never push directly to either shared branch, bypass checks or force-push.

**iPad is self-build and untested.** Skip iPad builds, simulator runs and device tests during normal development, including changes to shared Swift code. Direct users to the [iPad self-build guide](Platforms/iPad/README.md#install-on-your-own-ipad). Only run iPad work of this kind when the user explicitly requests it.

## Start before editing

Use the existing clone, Git, Python 3.9+ and authenticated `gh`. Leave the primary checkout, uncommitted changes and other agents' trees alone. From the repository root, substitute a unique lowercase kebab-case slug and the smallest practical set of literal paths.

```sh
git fetch --no-tags origin dev
git show origin/dev:AGENTS.md
git show origin/dev:scripts/worktree | python3 - status
git show origin/dev:scripts/worktree | python3 - start better-laps Sources/OpenZwift/Game/LapGhost.swift Tests/OpenZwiftTests/LapGhostTests.swift
```

Check that fetch and start succeeded. Use the printed absolute path for every task command. Attach it to the task chat with the Codex worktree tool. The helper creates a linked checkout under `~/.codex/worktrees/<slug>/<repo>` from current `origin/dev`. Inside a current checkout, `scripts/worktree` works directly. If assigned an existing managed task, verify its branch and reservation before resuming. Never create a second tree for the same assignment.

- Reserve files before editing, including both ends of a rename. Extend with `scripts/worktree claim path/to/file`. A directory claims everything under it. A single writer owns shared files such as manifests and lockfiles.
- On overlap, inspect `scripts/worktree status`, split off disjoint work, or wait for the owner to finish and retry on fresh `dev`. Coordinate with the owner when both tasks need the same interface. Never steal claims, reset another branch, or replace a file wholesale to resolve a conflict.
- Git shares its object database and skips `Preview/` until claimed. Reuse installed tools, SwiftPM's user cache and Go's module and build caches. Never clone or copy the checkout, tools, `.build`, `dist`, dependencies or credentials. Keep mutable build directories local to each tree. Use unique temporary paths, ports, test databases and loopback servers. Leave the user's running service and hardware alone.

## Share one heavy slot

Run all builds, tests that compile code, browser suites, rendering, encoding and other memory-intensive commands in the foreground through the queue, even when other docs show a bare command. Editing, static inspection, syntax checks and small workflow tests can run in parallel. Use the narrowest useful check while iterating.

```sh
scripts/heavy status
scripts/heavy -- swift test --filter LapGhostTests
(cd Server && ../scripts/heavy -- go test ./...)
```

The queue is FIFO across this clone's linked trees. One job runs at a time with two workers by default. Keep the limits in place. `scripts/build.sh`, `scripts/bikes.sh`, `scripts/package-server.sh` and `scripts/server.sh start` enter it automatically. Queue other heavy commands explicitly, including direct Swift and Go invocations. Never background jobs inside a slot, run parallel child builds, delete locks or wrap `scripts/land` in the queue. Cancel your own waiting command normally if needed.

## Integrate and clean up

1. Inspect the diff, test behavior specific to your task and commit only claimed paths. Keep secrets, private logs and generated output out of commits and PR descriptions. This repository is public.
2. Run `scripts/land --summary "Describe the change and any manual verification"` in the task tree. Use `--title` if needed. Append `-- COMMAND [ARG...]` for an extra queued validation that should repeat after updates. The helper serializes integration, merges current `origin/dev` locally and validates ownership, whitespace, changed shell/JS syntax and relevant workflow, Swift or Go suites. It pushes the task commit, opens or reuses its PR against `dev`, marks it ready, waits for clean checks, merges the tested head and verifies ancestry on `origin/dev`. Attach the PR URL to the chat.
3. If blocked, inspect the cause. Resolve compatible conflicts preserving both changes, stage only resolved paths, complete the merge, rerun checks and retry `scripts/land`. Respect required reviews. Keep the tree and PR intact on unresolved failures. Ask the user only for decisions that the agents cannot resolve safely.
4. After verification, stop task processes and preserve requested deliverables outside disposable output directories. From the original checkout run `git show origin/dev:scripts/worktree | python3 - finish better-laps` with your slug. This removes the clean merged worktree, its generated outputs and claims. It retains the branch. Never force cleanup. Report the PR, checks, any limitations and the verified dev result.

## Release the Mac app and deploy ballern.finn.wtf

The authority rules above apply to every rollout. For the last verified example see [Alpha 6](https://github.com/dr1pvfx/openballern/releases/tag/v0.1.5-alpha.6), [integration #58](https://github.com/dr1pvfx/openballern/pull/58) and [promotion #59](https://github.com/dr1pvfx/openballern/pull/59). Alpha 6 was version 0.1.5, build 8. Check the latest versions before choosing new numbers.

**Start on the operator Mac.** Read `~/.config/openballern/deployment.md` for the tested Tailscale SSH setup, signing identity and Apple notarytool profile. It includes read-only checks for both connections. Use the private SSH route with verified host keys for both SSH and SCP. The public website serves HTTPS. Keep machine details, credentials, signing keys and recovery material out of this public repository. If the note is missing, recover the approved operator settings before proceeding.

### Prepare and test

1. Run `git fetch --no-tags origin dev main`, inspect both histories and preserve main-only work in the dev integration PR. Reserve all release paths, including `Updates/appcast.xml`. Check GitHub releases, private builds and the signed feed. Choose a strictly increasing build number and an unused `vVERSION-alpha.N` tag. Update `Resources/Info.plist`, `Sources/OpenZwift/AppIdentity.swift`, its tests, `README.md`, `Website/index.html`, `Server/README.md` and the fallback download URL in `Server/site.go` together.
2. Run `scripts/heavy -- swift test` and the queued Go suite above. Exercise simulated rides, traffic and workouts using `scripts/build.sh --dev` and queued `dist/openballern-dev.app/Contents/MacOS/openballern` runs with `--snapshots`, `--traffic-previews` and `--training-previews`, each with a fresh output directory. Review the renders. Point `OPENZWIFT_TEST_SERVER` at a disposable loopback server. Exercise the optional cases with `OPENZWIFT_WINDOW_TEST=1`, `OPENBALLERN_TEST_OFFLINE_MAPS=1` and a test LiveKit room. Optimized map export tests need a host bundle containing the Python map tile helper from `scripts/build.sh`. Report skips and untested hardware.
3. For server changes, follow [Server/README.md](Server/README.md) for disposable PostgreSQL owner/runtime roles and Playwright. From `Server/` run `OB_STORAGE_RIDERS=100 ../scripts/heavy -- go test -count=1 -tags browsertest ./...` with the test database variables set. Never load-test production. Commit the tested source and record its SHA.

### Build, publish, then promote

Follow [Updates.md](Updates.md). Use Bash in the clean task tree after the private signing preflight and Swift dependency resolution. Set `tag` to the new tag and `release` to a new absolute directory outside the disposable worktree. The release script creates that directory. It and the server packager queue their heavy steps.

```bash
set -euo pipefail
: "${tag:?Set the new release tag}" "${release:?Set a fresh output path}"
version="$(plutil -extract CFBundleShortVersionString raw Resources/Info.plist)"
build="$(plutil -extract CFBundleVersion raw Resources/Info.plist)"
export SPARKLE_BIN="$PWD/.build/artifacts/sparkle/Sparkle/bin"
scripts/release-macos.sh "$version" "$build" "$tag" "$release"
GOARCH=amd64 scripts/package-server.sh
cp dist/openballern-linux-amd64.tar.gz "$release/"
(
    cd "$release"
    shasum -a 256 -c SHA256SUMS-macOS
    shasum -a 256 openballern-macOS-arm64.zip openballern-linux-amd64.tar.gz > SHA256SUMS
)
```

1. Require Apple acceptance, stapling, Gatekeeper, distribution and Sparkle signature checks on the final artifacts. Never substitute the development app or an unnotarized ZIP. Keep the previous updater-enabled build for testing. Copy `$release/appcast.xml` byte-for-byte to `Updates/appcast.xml`, commit it and run `scripts/land`. Compare the verified dev tree with the recorded source SHA. Only the feed should differ. Rebuild and revalidate affected artifacts if integration changed their inputs.
2. Pin the verified merge with `sha="$(git rev-parse origin/dev)"`. With publishing approval and a reviewed notes file, run `gh release create "$tag" --target "$sha" --prerelease --notes-file "$notes" "$release/openballern-macOS-arm64.zip" "$release/openballern-linux-amd64.tar.gz" "$release/SHA256SUMS"`. Download the public assets and compare them with the local originals **before promoting**. Sparkle reads the feed from main immediately.
3. With promotion approval, open a PR using `gh pr create --base main --head dev`. Check the base, head SHA, reviews and checks. Merge the reviewed head with `gh pr merge NUMBER --merge --match-head-commit "$sha"`. Fetch again and verify both prior main and the release SHA are ancestors of main and the promoted tree matches the tested release. If either branch moved unexpectedly, reconcile and revalidate before merging.
4. Fetch the exact `SUFeedURL` from the plist, compare the response with the generated XML and verify the saved `.xml` with `"$SPARKLE_BIN/sign_update" --account openballern --verify "$downloaded_feed"`. Test detection, installation, relaunch and rider-library continuity on an isolated copy of the previous updater-enabled build. Leave the user's installed app and library alone. Alpha 5 and earlier need one manual upgrade.

### Deploy the website and API

The Go service serves `Website/`, the API, WebSockets and `/download` behind Caddy on the shared Linux amd64 VPS. Deploy them as one package. For a website-only rollout, package the approved source with `GOARCH=amd64 scripts/package-server.sh`, use the current verified public Mac ZIP and create fresh checksums for the pair. Leave the tag and appcast alone. Preserve DNS, Caddy, mail, optional integrations and unrelated services.

1. Check [hosting](deploy/README.md), [production storage](deploy/POSTGRES.md) and [recovery](deploy/POSTGRES-RECOVERY.md). Record `previous="$(readlink /opt/openballern/current)"` on the host. Confirm it is the expected absolute release path, the live service uses PostgreSQL 17, both backup timers are active and `/health` reports healthy with zero riders. Defer on active rides or failed checks. Never reinitialize the cluster, run the SQLite migration or select the retired SQLite database during a routine update.
2. Transfer the two archives and trusted `SHA256SUMS` to a new private staging directory. Verify the checksum file against the local original. Run `/opt/openballern/current/backup-postgres.sh` and its `--check`. Preserve a verified encrypted off-host copy under the backup lock as described in the recovery guide. The installer takes another backup. Allow the UTC second to advance between snapshots. If a timestamp collision stops installation, confirm the prior target and health again before retrying.
3. In the same root Bash session, from the staging directory, use the inspected `previous` value. The installer checks the live target, applies additive migrations, switches releases and restarts the service.

```bash
set -euo pipefail
: "${previous:?Record and verify the live release first}"
sha256sum --strict -c SHA256SUMS
mkdir candidate
tar -xzf openballern-linux-amd64.tar.gz -C candidate
install -m 644 openballern-macOS-arm64.zip candidate/Website/
cd candidate
AGE_BIN=/opt/openballern/tools/age EXPECTED_RELEASE="$previous" ./install.sh
```

4. Verify the new target, `openballern`, `postgresql@17-openballern`, `openballern-backup.timer`, `openballern-physical.timer`, WAL archiving and a fresh encrypted snapshot. Check HTTPS on `https://ballern.finn.wtf` for `/`, `/signup`, `/login`, `/companion`, `/connections`, `/status/`, `/health`, `/v1/session` (guest) and `/assets/catalog.json`. Compare the SHA-256 of `/download` with the notarized ZIP. Remove only your staging files and retain the prior release. On failure verify the actual target and service health. The installer can roll back code, not database writes. Follow the recovery guide before any database restore.
