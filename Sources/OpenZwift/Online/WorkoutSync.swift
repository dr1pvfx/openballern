import Foundation

/// Stored with the local rider's bookmarks. A pending ID's membership in
/// savedWorkoutIDs is its desired state, even after a lost acknowledgement.
struct WorkoutLink: Codable, Equatable {
    let server: URL
    let accountID: String
    var pending: Set<UUID>

    static func canSave(_ id: UUID) -> Bool {
        WorkoutLibrary.byID[id] != nil && WinterPlan.slots[id] == nil
    }

    /// Only acknowledge changes that still match the rider's intent. An edit
    /// made during a request takes precedence over that response.
    mutating func merge(_ remote: Set<UUID>, sent: Set<UUID>, local: Set<UUID>) -> Set<UUID> {
        let acknowledged = sent.filter { local.contains($0) == remote.contains($0) }
        pending.subtract(acknowledged)
        return remote.filter(Self.canSave).subtracting(pending).union(local.intersection(pending))
    }
}

enum WorkoutSyncStatus: Equatable {
    case idle, syncing, synced, failed(String)
}

extension Game {
    // Keep account data out of the shared local Builder library. An older
    // manual import may already have the same ID. Prefer the online version
    // while signed in and leave the device copy intact for offline use.
    var customWorkouts: [Workout] {
        var seen = Set(Workout.presets.map(\.id))
        return (companionWorkouts + library.workouts).filter {
            WorkoutLibrary.byID[$0.id] == nil && seen.insert($0.id).inserted
        }
    }

    func replaceCompanionWorkouts(_ workouts: [Workout]) {
        if let task = customWorkoutTask {
            task.cancel()
            customWorkoutTask = nil
        }
        if customWorkoutError != nil { customWorkoutError = nil }
        guard companionWorkouts != workouts else { return }
        let wasOnline = companionWorkouts.contains(selected)
        companionWorkouts = workouts
        // Ride owns its own copy of the active intervals. Don't leave a
        // signed-out account's choice in setup for the next rider.
        if wasOnline, !customWorkouts.contains(selected) {
            selected = .sweetSpot
            if preview, mode == .workout { mode = .free }
        }
    }

    func refreshCustomWorkouts() {
        guard customWorkoutTask == nil, let client = online.companion else { return }
        let rider = library.active
        customWorkoutTask = Task { [weak self] in
            let result: Result<[Workout], Error>
            do { result = .success(try await client.fetchWorkouts()) }
            catch { result = .failure(error) }
            guard let self, !Task.isCancelled, self.library.active == rider,
                  self.online.identity?.token == client.token,
                  self.online.companion?.server.url == client.server.url else { return }
            self.customWorkoutTask = nil
            switch result {
            case .success(let workouts):
                self.replaceCompanionWorkouts(workouts)
            case .failure(OnlineError.expired):
                self.replaceCompanionWorkouts([])
                self.customWorkoutError = "Sign back in to see Companion workouts."
            case .failure:
                self.customWorkoutError = "Couldn’t refresh Companion workouts."
            }
        }
    }

    // Only poll while a workout picker is actually on screen. Entering
    // the picker or returning to the app always refreshes right away.
    func watchCustomWorkouts() async {
        while !Task.isCancelled, online.companion != nil {
            refreshCustomWorkouts()
            do { try await Task.sleep(for: .seconds(60)) }
            catch { return }
        }
    }

    var workoutAccountMatches: Bool {
        guard let link = library.workoutLink, let client = online.companion else { return false }
        return link.server == client.server.url && link.accountID == online.identity?.id
    }

    func setWorkoutSync(_ enabled: Bool) {
        guard enabled != (library.workoutLink != nil) else { return }
        var next = library
        if enabled {
            guard let client = online.companion, let identity = online.identity else { return }
            // First sync is a union. Never infer removals from a new device.
            next.workoutLink = WorkoutLink(server: client.server.url, accountID: identity.id,
                                           pending: next.savedWorkoutIDs.filter(WorkoutLink.canSave))
        } else {
            next.workoutLink = nil
        }
        guard commitBookmarks(next) else { return }
        cancelWorkoutSync()
        if enabled { syncWorkouts() }
    }

    func cancelWorkoutSync() {
        workoutSyncTask?.cancel()
        workoutSyncTask = nil
        workoutSyncStatus = .idle
    }

    func syncWorkouts() {
        guard workoutSyncTask == nil, workoutAccountMatches,
              let client = online.companion, let link = library.workoutLink else { return }
        let rider = library.active
        let local = library.savedWorkoutIDs
        let sent = link.pending.filter(WorkoutLink.canSave)
        workoutSyncStatus = .syncing
        workoutSyncTask = Task { [weak self] in
            let result: Result<Set<UUID>, Error>
            do {
                result = .success(try await client.bookmarks(accountID: link.accountID,
                                                             add: sent.intersection(local),
                                                             remove: sent.subtracting(local)))
            } catch { result = .failure(error) }
            guard let self, !Task.isCancelled, self.library.active == rider,
                  self.online.identity?.token == client.token, self.workoutAccountMatches,
                  var current = self.library.workoutLink else { return }
            self.workoutSyncTask = nil
            switch result {
            case .success(let remote):
                var next = self.library
                let updated = current.merge(remote, sent: sent, local: next.savedWorkoutIDs)
                if updated != next.savedWorkoutIDs || current != next.workoutLink {
                    next.savedWorkoutIDs = updated
                    next.workoutLink = current
                    guard self.commitBookmarks(next) else {
                        self.workoutSyncStatus = .failed("Couldn’t save changes on this device.")
                        return
                    }
                }
                if current.pending.contains(where: WorkoutLink.canSave) { self.syncWorkouts() }
                else { self.workoutSyncStatus = .synced }
            case .failure(let error):
                self.workoutSyncStatus = .failed(error.localizedDescription)
            }
        }
    }
}
