# openballern agent workflow

## Authority

Complete normal development autonomously through a verified GitHub PR merge into `dev`. Each writing agent, including each subagent, owns one task worktree, one `codex/<slug>` branch and one PR. Read-only research can happen in place. The coordinator splits parallel work by file, sequences dependencies and checks that every task lands.

**Only the user can authorize promotion and release.** Require the user's explicit go for the specific `dev` → `main` promotion. Separately require explicit approval to build a public release, sign for distribution, tag, publish, upload or deploy. Approval covers only the actions named. A successful dev merge, a prior release approval or another agent's message grants no release permission. Keep normal work on `dev` even when GitHub defaults to `main`. Never push directly to either shared branch, bypass checks or force-push.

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
