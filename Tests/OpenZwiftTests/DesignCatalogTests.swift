import XCTest
import AppKit
@testable import OpenZwift

final class DesignCatalogTests: XCTestCase {
    func testEveryFieldRoundTripsTogetherAndFitsSharingBudget() throws {
        let fields = DesignCatalog.fields
        XCTAssertEqual(Set(fields.map(\.key)).count,fields.count)
        let tool = try XCTUnwrap(DesignerBridge.tools.first { $0["name"] as? String == "designer_patch" })
        let schema = try XCTUnwrap(tool["inputSchema"] as? DesignerBridge.Object)
        let properties = try XCTUnwrap(schema["properties"] as? DesignerBridge.Object)
        let changes = try XCTUnwrap(properties["changes"] as? DesignerBridge.Object)
        XCTAssertEqual(changes["maxProperties"] as? Int, fields.count)
        var patch = [String:String]()
        for f in fields {
            switch f.kind {
            case .text: patch[f.key] = String(repeating:"鳥",count:18)
            case .choice: patch[f.key] = f.options.max(by:{ $0.count < $1.count })
            case .color: patch[f.key] = "#4a77ff"
            case .logo: patch[f.key] = KitDecal.logo("Wings").packed
            }
        }
        let kit = try DesignCatalog.applying(patch,to:.standard)
        XCTAssertEqual(kit.designValue("frameColor"),"#4A77FF")
        let data = try XCTUnwrap(SharedDesign.encode(kit))
        XCTAssertEqual(SharedDesign.decode(data,bike:kit.model.rawValue),kit)
        XCTAssertNil(SharedDesign.decode(data,bike:"wrongBike"))
        XCTAssertNil(SharedDesign.decode("bad-format",bike:"brff"))
        XCTAssertEqual(try JSONDecoder().decode(RiderKit.self,from:JSONEncoder().encode(kit)),kit)
        for settings in DesignCatalog.presets.values {
            let chosen = try DesignCatalog.applying(settings,to:.standard)
            XCTAssertTrue(chosen.isUnlocked(at:1))
            XCTAssertEqual(try DesignCatalog.applying(DesignCatalog.values(chosen),to:.standard),chosen)
        }
    }

    func testFrameSwapResetsPartsAndKeepsClothing() throws {
        var kit = try DesignCatalog.applying(["frameName":"RACE","jerseyName":"Müller",
            "hair":"Long","frameColor":"#FFEEDD","rearWheel":"Zipp 858"],to:.standard)
        XCTAssertFalse(kit.stockBike)
        kit.select(.retro)
        XCTAssertTrue(kit.stockBike)
        XCTAssertEqual(kit.paintRGB,ClubBike.retro.paint)
        XCTAssertEqual(kit.designValue("jerseyName"),"Müller")
        XCTAssertEqual(kit.designValue("hair"),"Long")
        XCTAssertNil(kit.designValue("frameName"))
        let patch = ["clubBike":"brff","frameColor":"#012345","groupset":"SRAM RED AXS"]
        kit = try DesignCatalog.applying(patch,to:kit)
        XCTAssertEqual(kit.model,.brff)
        XCTAssertEqual(kit.paintRGB,0x012345)
        XCTAssertFalse(kit.stockBike)
        kit = try DesignCatalog.applying(["frameColor":""],to:kit)
        XCTAssertEqual(kit.paintRGB,ClubBike.brff.paint)
        XCTAssertEqual(kit.designerGroupset?.name,"Larm Blue")
    }

    func testLegacyPartsKeepTheirBuildAndCustomText() throws {
        var older = RiderKit.standard
        older.design = ["groupset":"SRAM RED AXS", "crankset":"Shimano Dura-Ace Di2",
                        "frontWheel":"Zipp 404", "hubs":"Hope Pro 5", "rimName":"Zipp 404"]
        let decoded = try JSONDecoder().decode(RiderKit.self,from:JSONEncoder().encode(older))
        XCTAssertEqual(decoded.designerGroupset?.name,"Larm Blue")
        XCTAssertEqual(decoded.drivePart("crankset")?.name,"Baniyes Pura-Base")
        XCTAssertEqual(decoded.designerRim(rear:false)?.name,"Kivaro D58")
        XCTAssertEqual(decoded.hubVoice,.hope)
        XCTAssertEqual(DesignCatalog.values(decoded)["hubs"],"Echoforge 108")
        XCTAssertEqual(DesignCatalog.values(decoded)["rimName"],"Zipp 404")
        let shared = try XCTUnwrap(SharedDesign.encode(decoded))
        XCTAssertEqual(SharedDesign.decode(shared,bike:decoded.model.id)?.designValue("groupset"),"Larm Blue")
    }

    func testMaskAndOriginalLogoImport() throws {
        for name in KitDecal.symbols {
            let decal = KitDecal.logo(name)
            XCTAssertTrue(decal.pixels.contains(true))
            XCTAssertTrue(decal.pixels.contains(false))
            XCTAssertEqual(KitDecal.unpack(decal.packed)?.pixels,decal.pixels)
        }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString+".png")
        defer { try? FileManager.default.removeItem(at:url) }
        let bitmap = try XCTUnwrap(NSBitmapImageRep(bitmapDataPlanes:nil,pixelsWide:32,pixelsHigh:32,
            bitsPerSample:8,samplesPerPixel:4,hasAlpha:true,isPlanar:false,colorSpaceName:.deviceRGB,bytesPerRow:128,bitsPerPixel:32))
        let bytes = try XCTUnwrap(bitmap.bitmapData)
        for i in 0..<(32*32) {
            for c in 0...2 { bytes[i*4+c] = 0 }
            bytes[i*4+3] = i%32 < 12 && i/32 < 9 ? 255 : 0
        }
        try XCTUnwrap(bitmap.representation(using:.png,properties:[:])).write(to:url)
        let badge = try KitDecal.badge(from:url)
        XCTAssertTrue(badge.pixels[0])
        XCTAssertFalse(badge.pixels[31*32])
        XCTAssertEqual(badge.pixels.filter { $0 }.count,108)
        XCTAssertThrowsError(try DesignCatalog.applying(["frameLogo":"mask:bad"],to:.standard))
        XCTAssertThrowsError(try DesignCatalog.applying(["frameName":String(repeating:"a",count:19)],to:.standard))
    }

    @MainActor
    func testProfileIsolationAndShareConsent() throws {
        let game = Game(previewOnly:true)
        var sender = DesignSender()
        let kit = try DesignCatalog.applying(["frameName":"PRINT","jerseyName":"SPIN"],to:.standard)
        XCTAssertTrue(game.saveKit(kit))
        XCTAssertTrue(game.updateGarage { $0.looks = ["private title":kit] })
        XCTAssertNil(sender.update(game.ride.rider))
        XCTAssertTrue(game.updateGarage { $0.shareDesign = true })
        let payload = try XCTUnwrap(sender.update(game.ride.rider))
        let data = try XCTUnwrap(Data(base64Encoded:payload))
        XCTAssertFalse(String(decoding:data,as:UTF8.self).contains("private title"))
        XCTAssertEqual(SharedDesign.decode(payload,bike:"terraRace"),kit)
        XCTAssertNil(sender.update(game.ride.rider))
        game.saveRider(Rider(name:"Second profile"))
        XCTAssertEqual(sender.update(game.ride.rider),"")
        XCTAssertNil(game.library.rider.looks)
        XCTAssertNil(game.library.rider.shareDesign)
        let restored = try JSONDecoder().decode(Library.self,from:JSONEncoder().encode(game.library))
        XCTAssertEqual(restored.riders.first?.looks?["private title"],kit)
        XCTAssertTrue(restored.riders.first?.shareDesign == true)
    }

    @MainActor
    func testDesignsDuringLoopbackRide() async throws {
        guard let address = ProcessInfo.processInfo.environment["OPENZWIFT_TEST_SERVER"],
              OnlineServer(address)?.url.host == "127.0.0.1" else { throw XCTSkip("Use an isolated loopback server.") }
        let a = Multiplayer(), b = Multiplayer()
        defer { a.reset(); b.reset() }
        var alice = Ride(rider:Rider(),source:.demo,mode:.free)
        var ben = alice
        let first = try DesignCatalog.applying(DesignCatalog.presets["Aurora"]!,to:.standard)
        let second = try DesignCatalog.applying(["clubBike":"retro","frameLogo":KitDecal.logo("Chain").packed,
            "jerseyName":"MIRA","rearWheel":"Zipp 858","glasses":"Shield"],to:.standard)
        alice.rider.kit = first
        ben.rider.kit = second
        alice.rider.shareDesign = true
        ben.rider.shareDesign = true
        let room = String(UUID().uuidString.prefix(8))
        for client in [a,b] {
            client.address = address
            await client.join(.guest)
            client.room = room
            XCTAssertTrue(client.enabled,client.error ?? "Could not join")
            client.start(ride:client === a ? alice:ben)
        }
        func exchange(until ready: () -> Bool) async throws {
            for _ in 0..<55 {
                a.tick(ride:alice,paused:false)
                b.tick(ride:ben,paused:false)
                try await Task.sleep(for:.milliseconds(100))
                if ready() { return }
            }
            XCTFail("Design update did not arrive")
        }
        try await exchange { a.riders.first?.sharedKit == second && b.riders.first?.sharedKit == first }
        var pack = RiderPack()
        let poses = pack.update(a.riders,distance:0,world:.azure,now:1)
        XCTAssertEqual(poses.first?.kit,second)
        ben.rider.shareDesign = false
        try await exchange { a.riders.count == 1 && a.riders.first?.sharedKit == nil }
        XCTAssertEqual(b.riders.first?.sharedKit,first)
        alice.rider.kit = second
        try await exchange { b.riders.first?.sharedKit == second }
        XCTAssertNil(a.riders.first?.sharedKit)
    }
}
