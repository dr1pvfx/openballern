import Foundation
import XCTest
@testable import OpenZwift

final class AppIdentityTests: XCTestCase {
    func testBundleNamesAndUpgradeIdentifiers() throws {
        let root = URL(fileURLWithPath:#filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        let bytes = try Data(contentsOf: root.appendingPathComponent("Resources/Info.plist"))
        let plist = try PropertyListSerialization.propertyList(from:bytes,format:nil)
        let info = try XCTUnwrap(plist as? [String:Any])
        XCTAssertEqual(AppIdentity.name, "openballern")
        XCTAssertEqual(AppIdentity.version, "0.2.4")
        for key in ["CFBundleName", "CFBundleDisplayName", "CFBundleExecutable", "CFBundleIconFile"] {
            XCTAssertEqual(info[key] as? String, AppIdentity.name)
        }
        XCTAssertEqual(info["CFBundleShortVersionString"] as? String, AppIdentity.version)
        XCTAssertEqual(info["CFBundleVersion"] as? String, "18")
        // The bundle ID and local paths anchor pre-rename preferences and data.
        XCTAssertEqual(info["CFBundleIdentifier"] as? String, "local.openzwift.ride")
        XCTAssertEqual(Library.folder.lastPathComponent, "OpenZwift")
        let transport = try XCTUnwrap(info["NSAppTransportSecurity"] as? [String:Any])
        XCTAssertNil(transport["NSExceptionDomains"])
        XCTAssertNil(transport["NSAllowsArbitraryLoads"])
    }

    func testMCPReportsPublicNameAndVersion() throws {
        let request = Data(#"{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-11-25"}}"#.utf8)
        let response = try XCTUnwrap(TrainerBridge().handle(request))
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with:response) as? [String:Any])
        let result = try XCTUnwrap(object["result"] as? [String:Any])
        let server = try XCTUnwrap(result["serverInfo"] as? [String:String])
        XCTAssertEqual(server, ["name":AppIdentity.name, "version":AppIdentity.version])
    }

    @MainActor
    func testPublicOriginAndOfflineStartup() async throws {
        let client = Multiplayer()
        XCTAssertEqual(client.address, "https://ballern.finn.wtf")
        XCTAssertFalse(client.guestOnline)
        XCTAssertFalse(client.enabled)
        XCTAssertNil(client.identity)
        let server = try XCTUnwrap(OnlineServer(client.address))
        let guest = try OnlineAccess.guest.request(to:server,username:"",password:"",name:"")
        XCTAssertEqual(guest.url?.absoluteString, "https://ballern.finn.wtf/v1/guest")
        let ride = Ride(rider:Rider(),source:.demo,mode:.free)
        let request = server.rideRequest(ride,token:"test",room:"",banded:false)
        XCTAssertEqual(request.url?.scheme,"wss")
        XCTAssertEqual(request.url?.host,"ballern.finn.wtf")
        XCTAssertEqual(request.url?.path,"/v1/ride")
        XCTAssertNil(OnlineServer("http://ballern.finn.wtf"))
        XCTAssertNil(OnlineServer("https://ballern.finn.wtf@other.invalid"))
        XCTAssertEqual(OnlineServer("http://localhost:8787")?.request("/v1/ride",socket:true).url?.scheme,"ws")
    }
}
