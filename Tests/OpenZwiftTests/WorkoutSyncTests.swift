import Foundation
import XCTest
@testable import OpenZwift

private final class BookmarkFixture: URLProtocol {
    struct Changes: Decodable {
        let accountID: String
        let add, remove: Set<UUID>
    }
    private static let lock = NSLock()
    private static var saved = Set<UUID>()
    private static var loseReply = false
    private static var onlineWorkouts = [Workout]()

    static func setWorkouts(_ workouts: [Workout]) {
        lock.withLock { onlineWorkouts = workouts }
    }

    static func seed(_ ids: Set<UUID>, loseNextReply: Bool = false) {
        lock.withLock {
            saved = ids
            loseReply = loseNextReply
        }
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    private func body() -> Data? {
        if let data = request.httpBody { return data }
        guard let input = request.httpBodyStream else { return nil }
        input.open()
        defer { input.close() }
        var bytes = [UInt8](repeating: 0, count: 65536)
        let count = input.read(&bytes, maxLength: bytes.count)
        return count > 0 ? Data(bytes.prefix(count)) : nil
    }

    override func startLoading() {
        var status = 200
        var json = "{}"
        switch request.url?.path {
        case "/v1/login":
            let other = body().map { String(decoding: $0, as: UTF8.self).contains("other@") } == true
            json = other ? #"{"id":"other","token":"other","guest":false,"name":"Other"}"# :
                #"{"id":"me","token":"test","guest":false,"name":"Rider"}"#
        case "/v1/guest":
            json = #"{"id":"guest","token":"guest","guest":true,"name":"Guest"}"#
        case "/v1/logout": break
        case "/v1/companion":
            XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer test")
            XCTAssertEqual(request.httpMethod, "GET")
            let workouts = Self.lock.withLock { Self.onlineWorkouts }
            let data = try! JSONEncoder().encode(["workouts": workouts])
            json = String(decoding: data, as: UTF8.self)
        case "/v1/companion/bookmarks":
            XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer test")
            XCTAssertEqual(request.url?.host, "sync.invalid")
            Self.lock.withLock {
                if request.httpMethod == "POST" {
                    guard let data = body(), let changes = try? JSONDecoder().decode(Changes.self, from: data)
                    else { return XCTFail("Missing bookmark delta") }
                    XCTAssertEqual(changes.accountID, "me")
                    XCTAssertTrue(changes.add.isDisjoint(with: changes.remove))
                    Self.saved.formUnion(changes.add)
                    Self.saved.subtract(changes.remove)
                } else {
                    XCTAssertEqual(request.httpMethod, "GET")
                }
                if Self.loseReply {
                    Self.loseReply = false
                    status = 503
                } else {
                    let ids = Self.saved.map { $0.uuidString.lowercased() }
                    let data = try! JSONSerialization.data(withJSONObject: ["accountID": "me", "ids": ids])
                    json = String(decoding: data, as: UTF8.self)
                }
            }
        default: XCTFail("Unexpected request")
        }
        let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(json.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
}

final class WorkoutSyncTests: XCTestCase {
    private let a = WorkoutLibrary.sessions[0].id
    private let b = WorkoutLibrary.sessions[1].id
    private let c = WorkoutLibrary.sessions[2].id

    @MainActor private func device(_ library: Library = Library()) -> Game {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [BookmarkFixture.self]
        let online = Multiplayer(session: URLSession(configuration: config))
        return Game(previewOnly: true, previewLibrary: library, previewOnline: online)
    }

    @MainActor private func signIn(_ game: Game, account: String = "me", host: String = "sync.invalid") async {
        game.online.address = "https://" + host
        await game.online.join(.login, email: account + "@example.com", password: "test password")
        XCTAssertEqual(game.online.identity?.id, account)
    }

    @MainActor private func waitForSync(_ game: Game) async {
        while let job = game.workoutSyncTask { await job.value }
        XCTAssertEqual(game.workoutSyncStatus, .synced)
        XCTAssertEqual(game.library.workoutLink?.pending, [])
    }

    @MainActor func testCustomAccountWorkoutsAppearWithoutLinkOrDeviceImport() async throws {
        var library = Library()
        let deviceOnly = Workout(name: "Local", blocks: [Interval("Base", 900, 65)])
        let original = Workout(name: "Mixer", blocks: [Interval("Easy", 600, 60)])
        library.workouts = [deviceOnly, original]
        var edited = original
        edited.blocks = [Interval("Base", 3900, 65), Interval("VO₂", 300, 112)]
        let another = Workout(name: edited.name, blocks: [Interval("Tempo", 2400, 80)])
        BookmarkFixture.setWorkouts([edited, another])
        let game = device(library)
        game.refreshCustomWorkouts()
        XCTAssertNil(game.customWorkoutTask)
        await signIn(game)
        game.open(.training)
        game.refreshCustomWorkouts()
        await game.customWorkoutTask?.value
        XCTAssertNil(game.library.workoutLink)
        XCTAssertTrue(game.library.savedWorkoutIDs.isEmpty)
        XCTAssertEqual(game.library.workouts, library.workouts)
        XCTAssertEqual(game.trainingPlans, [edited, another, deviceOnly] + Workout.presets)
        XCTAssertEqual(game.mode, .free)
        XCTAssertEqual(game.panel, .training)
        let filter = WorkoutFilter(focus: .custom, intensity: .hard, minimumMinutes: 70, maximumMinutes: 70, query: "mixer")
        for saved in [nil, Set<UUID>()] {
            let matches = filter.choices(winter: false, ftp: 240, savedIDs: saved, custom: game.customWorkouts)
            XCTAssertEqual(matches.map(\.workout), [edited])
            XCTAssertNil(matches.first?.source)
        }
        XCTAssertFalse(game.setWorkoutSaved(edited.id, saved: true))
        filter.apply(TrainingSession(custom: edited), to: game)
        XCTAssertEqual(game.selected, edited)
        game.start()
        XCTAssertEqual(game.ride.blocks, edited.blocks)
        XCTAssertEqual(game.ride.summary.customWorkout, true)
        XCTAssertNil(game.ride.summary.workoutID)
        BookmarkFixture.setWorkouts([])
        game.refreshCustomWorkouts()
        await game.customWorkoutTask?.value
        XCTAssertEqual(game.customWorkouts, library.workouts)
        XCTAssertEqual(game.ride.blocks, edited.blocks)
    }

    @MainActor func testCustomRefreshPreservesLastGoodListAndClearsOnSignOut() async {
        let game = device()
        await signIn(game)
        let first = Workout(name: "Cloud", blocks: [Interval("Tempo", 600, 82)])
        BookmarkFixture.setWorkouts([first])
        game.refreshCustomWorkouts()
        await game.customWorkoutTask?.value
        XCTAssertEqual(game.customWorkouts, [first])
        BookmarkFixture.setWorkouts([first, first])
        game.refreshCustomWorkouts()
        await game.customWorkoutTask?.value
        XCTAssertNotNil(game.customWorkoutError)
        XCTAssertEqual(game.customWorkouts, [first])
        game.open(.training)
        RideSession.workout(first).select(in: game)
        BookmarkFixture.setWorkouts([first])
        game.refreshCustomWorkouts()
        let stale = game.customWorkoutTask
        game.online.reset()
        await stale?.value
        XCTAssertNil(game.customWorkoutError)
        XCTAssertTrue(game.customWorkouts.isEmpty)
        XCTAssertNotEqual(game.selected.id, first.id)
        XCTAssertEqual(game.mode, .free)
        XCTAssertTrue(game.library.workouts.isEmpty)
    }

    @MainActor func testTwoDevicesMergeAndPropagateRemovalsWithoutReplacingOtherEdits() async {
        BookmarkFixture.seed([WinterPlan.sessions[0].id, UUID()])
        var library = Library()
        library.workouts = [.endurance]
        let first = device(library), second = device()
        await signIn(first)
        first.setWorkoutSaved(a, saved: true)
        XCTAssertNil(first.workoutSyncTask)
        first.setWorkoutSync(true)
        await waitForSync(first)
        second.setWorkoutSaved(b, saved: true)
        await signIn(second)
        second.setWorkoutSync(true)
        await waitForSync(second)
        XCTAssertEqual(second.library.savedWorkoutIDs, [a, b])

        // The first device has never seen b. Removing a must leave b intact.
        first.setWorkoutSaved(a, saved: false)
        first.setWorkoutSaved(c, saved: true)
        await waitForSync(first)
        XCTAssertEqual(first.library.savedWorkoutIDs, [b, c])
        XCTAssertEqual(first.library.workouts, library.workouts)
        second.syncWorkouts()
        await waitForSync(second)
        XCTAssertEqual(second.library.savedWorkoutIDs, [b, c])

        second.setWorkoutSync(false)
        second.setWorkoutSaved(c, saved: false)
        XCTAssertNil(second.library.workoutLink)
        first.syncWorkouts()
        await waitForSync(first)
        XCTAssertEqual(first.library.savedWorkoutIDs, [b, c])
        XCTAssertEqual(second.library.savedWorkoutIDs, [b])
    }

    @MainActor func testLostReplyAndOfflineChangesSurviveRestartAndStayScoped() async throws {
        BookmarkFixture.seed([b], loseNextReply: true)
        let first = device()
        first.setWorkoutSync(true)
        XCTAssertNil(first.library.workoutLink)
        first.online.address = "https://sync.invalid"
        await first.online.join(.guest)
        first.setWorkoutSync(true)
        XCTAssertNil(first.library.workoutLink)
        first.online.reset()
        await signIn(first)
        first.setWorkoutSaved(a, saved: true)
        first.setWorkoutSync(true)
        await first.workoutSyncTask?.value
        guard case .failed = first.workoutSyncStatus else { return XCTFail("Expected failed sync") }
        XCTAssertEqual(first.library.workoutLink?.pending, [a])
        first.online.reset()
        first.setWorkoutSaved(a, saved: false)
        first.setWorkoutSaved(c, saved: true)
        let stored = try JSONEncoder().encode(first.library)
        let reopened = device(try JSONDecoder().decode(Library.self, from: stored))
        XCTAssertEqual(reopened.library.workoutLink?.pending, [a, c])

        await signIn(reopened, account: "other")
        XCTAssertNil(reopened.workoutSyncTask)
        reopened.online.reset()
        await signIn(reopened, host: "different.invalid")
        XCTAssertNil(reopened.workoutSyncTask)
        let owner = reopened.library.rider
        XCTAssertTrue(reopened.saveRider(Rider()))
        XCTAssertNil(reopened.library.workoutLink)
        XCTAssertTrue(reopened.library.savedWorkoutIDs.isEmpty)
        XCTAssertTrue(reopened.saveRider(owner))
        await signIn(reopened)
        await waitForSync(reopened)
        XCTAssertEqual(reopened.library.savedWorkoutIDs, [b, c])
    }

    @MainActor func testDisconnectDuringRefreshLeavesLocalCopyUntouched() async {
        BookmarkFixture.seed([a])
        let game = device()
        await signIn(game)
        game.setWorkoutSync(true)
        let request = game.workoutSyncTask
        game.setWorkoutSync(false)
        await request?.value
        XCTAssertNil(game.library.workoutLink)
        XCTAssertTrue(game.library.savedWorkoutIDs.isEmpty)
        XCTAssertEqual(game.workoutSyncStatus, .idle)
    }

    @MainActor func testResponseForAnotherAccountIsRejected() async throws {
        BookmarkFixture.seed([a])
        let game = device()
        await signIn(game)
        let client = try XCTUnwrap(game.online.companion)
        do {
            _ = try await client.bookmarks(accountID: "different", add: [], remove: [])
            XCTFail("Accepted a response for a different account")
        } catch OnlineError.badResponse {}
    }

    func testReversingAnEditDuringUploadKeepsTheNewIntent() {
        var link = WorkoutLink(server: URL(string: "https://sync.invalid")!, accountID: "me", pending: [a, b, c])
        let result = link.merge([a, b], sent: [a, b], local: [b, c])
        XCTAssertEqual(result, [b, c])
        XCTAssertEqual(link.pending, [a, c])
    }
}
