import Foundation
import SwiftUI
import XCTest
@testable import OpenZwift

private final class EmailFixture: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}
    override func startLoading() {
        let json: String
        var status = 200
        XCTAssertEqual(request.url?.host, "account.invalid")
        switch request.url?.path {
        case "/v1/login", "/v1/register":
            status = 202
            json = #"{"verificationRequired":true,"email":"sample@example.com"}"#
        case "/v1/resend", "/v1/logout":
            json = #"{"ok":true}"#
        case "/v1/verify":
            let body = request.httpBody ?? request.httpBodyStream.flatMap { stream -> Data? in
                stream.open()
                defer { stream.close() }
                var bytes = [UInt8](repeating:0, count:1024)
                let count = stream.read(&bytes, maxLength:1024)
                return count > 0 ? Data(bytes.prefix(count)) : nil
            }
            let payload = body.flatMap { try? JSONDecoder().decode([String:String].self, from:$0) }
            XCTAssertEqual(payload?["password"], "test password")
            XCTAssertEqual(payload?["email"], "sample@example.com")
            XCTAssertEqual(payload?["code"], "000123")
            json = #"{"token":"test","name":"Sprinter","id":"abc","guest":false}"#
        case "/v1/companion":
            XCTAssertEqual(request.value(forHTTPHeaderField:"Authorization"), "Bearer test")
            json = #"{"profile":null,"garage":null,"plans":[],"routes":[],"workouts":[],"rides":[],"versions":{}}"#
        default:
            XCTFail("Unexpected request")
            json = "{}"
        }
        let response = HTTPURLResponse(url:request.url!, statusCode:status, httpVersion:nil, headerFields:nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy:.notAllowed)
        client?.urlProtocol(self, didLoad: Data(json.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
}

final class CompanionTests: XCTestCase {
    func testCredentials() throws {
        let server = try XCTUnwrap(OnlineServer("https://account.invalid"))
        let password = "test password"
        let email = "sample@example.com"
        let signup = try OnlineAccess.register.request(to:server, email:email, username:" sample ", password:password)
        let fields = try JSONDecoder().decode([String:String].self, from:XCTUnwrap(signup.httpBody))
        XCTAssertEqual(fields, ["email":email, "username":"sample", "name":"sample", "password":password])
        let login = try OnlineAccess.login.request(to:server, email:email, username:"ignored", password:password)
        let auth = try JSONDecoder().decode([String:String].self, from:XCTUnwrap(login.httpBody))
        XCTAssertEqual(auth, ["email":email, "password":password])
        XCTAssertNoThrow(try OnlineAccess.login.request(to:server, email:email, password:"old-pass"))
        XCTAssertThrowsError(try OnlineAccess.login.request(to:server, email:"sample", password:password))
        XCTAssertThrowsError(try OnlineAccess.register.request(to:server, email:email, username:"sample", password:"🔥🔥🔥🔥"))
        XCTAssertThrowsError(try OnlineAccess.register.request(to:server, email:email, username:"sample", password:"short pass"))
    }

    @MainActor
    func testWelcomeWaitsForVerificationAndKeepsLocalRider() async throws {
        _ = NSApplication.shared
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [EmailFixture.self]
        let online = Multiplayer(session: URLSession(configuration: config))
        let game = Game(previewOnly: true, previewOnline: online)
        let rider = game.library.active
        game.open(.welcome)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 940, height: 632),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView = NSHostingView(rootView: WelcomePanel(game: game, online: online))
        defer { window.contentView = nil }
        window.contentView?.layoutSubtreeIfNeeded()

        online.address = "https://account.invalid"
        await online.join(.register, email: "sample@example.com", username: "sample", password: "test password")
        XCTAssertEqual(game.panel, .welcome)
        XCTAssertFalse(online.enabled)
        await online.verify("000123", password: "test password")
        for _ in 0..<100 where game.panel == .welcome {
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertEqual(game.panel, .setup)
        XCTAssertTrue(online.enabled)
        XCTAssertFalse(online.riding)
        XCTAssertEqual(game.library.active, rider)
    }

    @MainActor
    func testContinueOfflineClearsPendingVerificationAndAllowsLaterLogin() async {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [EmailFixture.self]
        let online = Multiplayer(session: URLSession(configuration: config))
        let game = Game(previewOnly: true, previewOnline: online)
        game.open(.welcome)
        online.address = "https://account.invalid"
        await online.join(.register, email: "sample@example.com", username: "sample", password: "test password")
        XCTAssertNotNil(online.verificationEmail)
        game.close()
        XCTAssertEqual(game.panel, .setup)
        XCTAssertNil(online.verificationEmail)
        XCTAssertNil(online.identity)
        XCTAssertFalse(online.enabled)
        XCTAssertFalse(game.liveEarth)
        XCTAssertTrue(game.preview)
        game.open(.online)
        XCTAssertEqual(game.panel, .online)
        XCTAssertEqual(online.address, OnlineServer.suggested)
        online.address = "https://account.invalid"
        await online.join(.login, email: "sample@example.com", password: "test password")
        await online.verify("000123", password: "test password")
        XCTAssertTrue(online.enabled)
        XCTAssertEqual(game.panel, .online)
    }

    @MainActor
    func testPendingAccountIsBoundToOriginalServerAndReset() async throws {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [EmailFixture.self]
        let online = Multiplayer(session:URLSession(configuration:config))
        online.address = "https://account.invalid"
        await online.join(.register, email:"sample@example.com", username:"sample", password:"test password")
        XCTAssertFalse(online.enabled)
        XCTAssertNil(online.companion)
        XCTAssertEqual(online.verificationEmail, "sample@example.com")
        online.address = "https://other.invalid"
        await online.resendCode()
        XCTAssertTrue(online.codeResent)
        await online.verify("abc123", password:"test password")
        XCTAssertNotNil(online.error)
        XCTAssertNil(online.identity)
        await online.verify("000123", password:"test password")
        XCTAssertTrue(online.enabled)
        XCTAssertNil(online.verificationEmail)
        let client = try XCTUnwrap(online.companion)
        let data = try await client.fetch()
        XCTAssertTrue(data.workouts.isEmpty)
        online.uploadNewRides = true
        online.reset()
        XCTAssertNil(online.companion)
        XCTAssertFalse(online.uploadNewRides)
    }

    @MainActor
    func testImportPreservesLocalHistoryAndConflictingWorkouts() throws {
        var local = Library()
        local.riders[0].bodyProfile = BodyProfile(height:170, source:.estimate, age:40, sex:.female)
        local.riders[0].looks = ["Favorite":.standard]
        local.history = [Ride(rider:local.rider,source:.bluetooth,mode:.free).summary]
        let saved = Workout(name:"Local", blocks:[Interval("Effort", 60, 110)])
        local.workouts = [saved]
        let remote = Rider(name:"Website", ftp:210, weight:68, weeklyMinutes:240, trafficEnabled:true, preferredWorld:.fjord)
        let workout = Workout(name:"New", blocks:[Interval("Sprint", 30, 500, absolute:true)])
        let conflict = Workout(id:saved.id, name:"Different", blocks:workout.blocks)
        let garage = ["clubBike":"vanyon", "groupset":"SRAM RED AXS", "jerseyLogo":KitDecal.logo("Bolt").packed]
        let data = CompanionLibrary(profile:CompanionProfile(remote), garage:garage, workouts:[workout,conflict],
                                    plans:[], routes:[], rides:[], versions:["workouts/" + saved.id.uuidString.lowercased():"rev"])
        XCTAssertTrue(data.valid)
        XCTAssertEqual(data.version(for:"workouts/" + saved.id.uuidString), "rev")
        let updated = try data.setup(for:local.rider, level:1, profile:true, garage:true)
        XCTAssertEqual(updated.bodyProfile?.age, 40)
        XCTAssertEqual(updated.bodyProfile?.height, 178)
        XCTAssertEqual(updated.kit?.model, .vanyon)
        XCTAssertEqual(updated.kit?.design?["groupset"], "Larm Blue")
        XCTAssertEqual(updated.looks, local.rider.looks)
        let game = Game(previewOnly:true, previewLibrary:local)
        XCTAssertTrue(game.saveRider(updated, addingWorkouts:data.workouts))
        XCTAssertEqual(game.library.active, local.active)
        XCTAssertEqual(game.world, .fjord)
        XCTAssertEqual(game.library.rider.ftp, 210)
        XCTAssertEqual(game.library.workouts, [workout,saved])
        XCTAssertEqual(game.library.history.first?.id, local.history.first?.id)
        for invalid in [["jersey":"gold"], ["frameColor":"#abcdef00"], ["name":"unknown"]] {
            let bad = CompanionLibrary(profile:nil, garage:invalid, workouts:[], plans:[], routes:[], rides:[], versions:[:])
            XCTAssertThrowsError(try bad.setup(for:local.rider, level:1, profile:true, garage:true))
        }
    }

    func testOptionalRideSettings() throws {
        var local = Rider()
        let speed = SpeedSettings(position:.drops, surface:.loose, meter:.crank, bikeKg:9, cda:0.31, crr:0.008)
        let remote = Rider(speedSettings:speed, showGhost:true)
        let data = try JSONEncoder().encode(CompanionProfile(remote))
        try JSONDecoder().decode(CompanionProfile.self, from:data).apply(to:&local)
        XCTAssertEqual(local.speedSettings, speed)
        XCTAssertEqual(local.showGhost, true)
        var legacy = try XCTUnwrap(JSONSerialization.jsonObject(with:data) as? [String:Any])
        legacy.removeValue(forKey:"speedSettings")
        legacy.removeValue(forKey:"showGhost")
        try JSONDecoder().decode(CompanionProfile.self, from:JSONSerialization.data(withJSONObject:legacy)).apply(to:&local)
        XCTAssertEqual(local.speedSettings, speed)
        XCTAssertEqual(local.showGhost, true)
        try CompanionProfile(Rider()).apply(to:&local)
        XCTAssertEqual(local.speedSettings, SpeedSettings())
        XCTAssertEqual(local.showGhost, false)
    }

    func testProfileAndRideUploadOnlyContainChosenData() throws {
        let rider = Rider(bodyProfile:BodyProfile(height:174, source:.estimate, age:37, sex:.male),
                          looks:["secret":.standard], shareDesign:true, preferredWorld:.alpine)
        let profile = try JSONEncoder().encode(CompanionProfile(rider))
        let fields = try XCTUnwrap(JSONSerialization.jsonObject(with:profile) as? [String:Any])
        XCTAssertEqual(Set(fields.keys), ["name","weight","height","ftp","weeklyMinutes","trafficEnabled","hornMuted","preferredWorld","showGhost","speedSettings"])
        let ride = Ride(rider:rider, source:.bluetooth, mode:.free).summary
        let summary = try JSONEncoder().encode(CompanionRide.export(ride, withFiles:false))
        let sent = try XCTUnwrap(JSONSerialization.jsonObject(with:summary) as? [String:Any])
        XCTAssertNil(sent["fit"])
        XCTAssertNil(sent["csv"])
        XCTAssertNil(sent["riderID"])
        XCTAssertNil(sent["analytics"])
        XCTAssertEqual(sent["date"] as? Int64, Int64(ride.date.timeIntervalSince1970))
        XCTAssertThrowsError(try CompanionRide(ride, csv:"x", fit:Data(count:8 * 1024 * 1024)))
        XCTAssertEqual(FTPValue.estimate(165.5), 166)
        XCTAssertNil(FTPValue.estimate(.nan))
        XCTAssertNil(FTPValue.estimate(650))
    }

    /// Rebuild the website catalog with OPENBALLERN_CATALOG_PATH set to a
    /// destination file. Reuse matching preset IDs across process launches.
    func testCatalogExport() throws {
        let current = URL(fileURLWithPath:#filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Server/catalog.json")
        struct Catalog: Decodable { let workouts: [Workout] }
        let previous = try? JSONDecoder().decode(Catalog.self, from:Data(contentsOf:current))
        var presets = Workout.presets
        for i in presets.indices {
            if let prior = previous?.workouts.first(where:{ $0.name == presets[i].name }) {
                presets[i].id = prior.id
                for j in presets[i].blocks.indices where prior.blocks.indices.contains(j) {
                    presets[i].blocks[j].id = prior.blocks[j].id
                }
            }
        }
        func hex(_ rgb: UInt32) -> String { String(format:"#%06X", rgb) }
        func point(_ p: V3) -> [Float] { [p.x, p.y, p.z] }
        let frames: [[String:Any]] = ClubBike.allCases.map { bike in
            let fit = bike.fit
            return ["id":bike.id, "name":bike.name, "detail":bike.detail, "paint":hex(bike.paint),
                    "wordmark":bike.wordmark, "steel":bike.steel, "flatBar":bike.flatBar,
                    "singleSpeed":bike.singleSpeed, "tanWall":bike.tanWall, "discBrakes":bike.discBrakes,
                    "tyre":bike.tyre, "rimDepth":bike.rimDepth, "crankLength":fit.crankLength,
                    "rear":point(fit.rear), "front":point(fit.front), "crank":point(fit.crank),
                    "seat":point(fit.seat), "saddle":point(fit.saddle), "grip":point(fit.grip),
                    "head":point(fit.head), "crown":point(fit.crown)]
        }
        let builds: [[String:Any]] = CatalogueBike.allCases.map { bike in
            ["id":bike.id, "name":bike.name, "detail":bike.spec.detail, "base":bike.spec.base.id,
             "paint":hex(bike.spec.paint), "parts":bike.stockParts]
        }
        let rims: [[String:Any]] = BikeRim.catalog.map { rim in
            ["name":rim.name, "word":rim.word, "front":rim.front, "rear":rim.rear,
             "disc":rim.disc, "blades":rim.blades, "tint":hex(rim.tint)]
        }
        let catalog: [String:Any] = [
            "fields": DesignCatalog.describe(section:nil, level:1),
            "sections": DesignCatalog.sections,
            "presets": DesignCatalog.presets,
            "logos": Dictionary(uniqueKeysWithValues:KitDecal.symbols.map { ($0,KitDecal.logo($0).packed) }),
            "samples": Dictionary(uniqueKeysWithValues: DesignCatalog.fields.filter { $0.kind == .color }.map { ($0.key,String(format:"#%06X",$0.sample)) }),
            "defaults": DesignCatalog.values(.standard),
            "bikes": frames, "builds": builds, "rims": rims,
            "starter": DesignCatalog.values(.starter),
            "cyclingJersey": RiderKit.cycling1991Jersey,
            "finishes": Dictionary(uniqueKeysWithValues:RiderKit.Finish.allCases.map { ($0.rawValue,hex($0.rgb)) }),
            "skin": Dictionary(uniqueKeysWithValues:RiderKit.Skin.allCases.map { ($0.rawValue,hex($0.rgb)) }),
            "effects": Dictionary(uniqueKeysWithValues: DesignCatalog.fields.compactMap { field in
                field.rideEffect.map { (field.key, $0) }
            }),
            "workouts": try JSONSerialization.jsonObject(with: JSONEncoder().encode(presets))
        ]
        let data = try JSONSerialization.data(withJSONObject: catalog, options:[.prettyPrinted,.sortedKeys])
        if let path = ProcessInfo.processInfo.environment["OPENBALLERN_CATALOG_PATH"] {
            try data.write(to:URL(fileURLWithPath:path), options:.atomic)
        } else if FileManager.default.fileExists(atPath:current.path) {
            let stored = try JSONSerialization.jsonObject(with:Data(contentsOf:current))
            // BikeFit uses Float. Compare the JSON representations so both
            // sets of dimensions go through the same number conversion.
            let exported = try XCTUnwrap(JSONSerialization.jsonObject(with:data) as? NSDictionary)
            XCTAssertTrue(exported.isEqual(stored), "Regenerate Server/catalog.json with OPENBALLERN_CATALOG_PATH")
        }
    }

    /// Exercise both implementations without a physical trainer or real mailbox.
    @MainActor
    func testLoopbackCompanion() async throws {
        guard let address = ProcessInfo.processInfo.environment["OPENZWIFT_TEST_SERVER"],
              OnlineServer(address)?.url.host == "127.0.0.1" else {
            throw XCTSkip("Set OPENZWIFT_TEST_SERVER to an isolated loopback URL.")
        }
        let handle = "test_" + UUID().uuidString.prefix(8).lowercased()
        let login = Multiplayer()
        defer { login.reset() }
        login.address = address
        await login.join(.register, email:handle + "@example.com", username:handle, password:UUID().uuidString)
        let client = try XCTUnwrap(login.companion, login.error ?? "No account")
        let initial = try await client.fetch()
        let rider = Rider(name:"Test Rider", ftp:235, weight:72.4,
                          speedSettings:SpeedSettings(position:.drops, surface:.hardpack, meter:.crank,
                                                      bikeKg:8.5, cda:0.29, crr:0.004), showGhost:true)
        try await client.saveProfile(rider, library:initial)
        try await client.saveKit(.standard, library:initial)
        let workout = Workout(name:"Intervals", blocks:[Interval("Warmup",120,55), Interval("Main", 30, 300, absolute:true)])
        try await client.saveWorkout(workout)
        let picker = Game(previewOnly:true, previewOnline:login)
        picker.refreshCustomWorkouts()
        await picker.customWorkoutTask?.value
        XCTAssertEqual(picker.customWorkouts, [workout])
        XCTAssertTrue(picker.library.workouts.isEmpty)
        let progress = try await client.fetch()
        XCTAssertEqual(progress.profile, CompanionProfile(rider))
        XCTAssertEqual(progress.garage, DesignCatalog.values(.standard))
        XCTAssertEqual(progress.workouts, [workout])
        do {
            try await client.saveProfile(rider, library:initial)
            XCTFail("A stale profile should be rejected.")
        } catch OnlineError.message(let message) { XCTAssertTrue(message.contains("Refresh")) }
        var changed = workout
        changed.blocks[1].seconds = 60
        try await client.saveWorkout(changed, library:progress)
        picker.refreshCustomWorkouts()
        await picker.customWorkoutTask?.value
        XCTAssertEqual(picker.customWorkouts, [changed])
        var ride = Ride(rider:rider, source:.bluetooth, mode:.free)
        ride.advance(seconds:2, sample:SensorSample(watts:216, rpm:88))
        let summary = ride.summary
        try await client.saveRide(summary, withFiles:false)
        func post(_ kind: String, _ fields: [String:Any]) async throws {
            var request = client.server.request("/v1/companion/" + kind, token:client.token)
            request.httpMethod = "POST"
            request.setValue("application/json",forHTTPHeaderField:"Content-Type")
            request.httpBody = try JSONSerialization.data(withJSONObject:fields)
            let (_, response) = try await client.session.data(for:request)
            XCTAssertEqual((response as? HTTPURLResponse)?.statusCode, 200)
        }
        try await post("routes", ["name":"Test GPX",
                                   "gpx":#"<gpx><trk><trkseg><trkpt lat="0" lon="0"><ele>100</ele></trkpt><trkpt lat="0.01" lon="0"><ele>150</ele></trkpt></trkseg></trk></gpx>"#])
        let course = "gpx-8c814c46eefefdaf221b7593715ad0a1"
        try await post("plans", ["id":UUID().uuidString, "name":"Plan",
                                  "sessions":[["startsAt":1800000000, "workoutID":workout.id.uuidString.lowercased(), "world":course]]])
        let updated = try await client.fetch()
        let route = try XCTUnwrap(updated.routes.first)
        let track = try await client.track(route)
        XCTAssertEqual(RideWorld.real(track).rawValue, course)
        XCTAssertEqual(updated.plans.first?.sessions.first?.startsAt.timeIntervalSince1970, 1800000000)
        XCTAssertEqual(updated.rides.first?.id, summary.id)
        XCTAssertEqual(updated.workouts, [changed])

        let activity = ride.summary
        let fit = ActivityFIT.encode(summary:activity, points:ride.points)
        let csv = "time_s,power_W,cadence_rpm,heart_rate_bpm,distance_m,speed_kph,grade_percent,gear,target_W\n" +
                  "1,216,88,123,2.50,9.0,0.0,12,\n2,216,88,123,6.00,12.6,0.0,12,\n"
        let files = try CompanionRide(activity, csv:csv, fit:fit)
        let fields = try JSONSerialization.jsonObject(with:JSONEncoder().encode(files))
        try await post("rides", XCTUnwrap(fields as? [String:Any]))
        for (ext, file) in [("fit",fit), ("csv",Data(csv.utf8))] {
            let path = "/v1/companion/rides/" + activity.id.uuidString + "/" + ext
            let (bytes, _) = try await client.session.data(for:client.server.request(path, token:client.token))
            XCTAssertEqual(bytes, file)
        }
    }
}
