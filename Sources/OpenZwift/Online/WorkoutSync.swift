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
