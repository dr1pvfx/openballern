import SwiftUI

/// Deterministic offscreen views for inspecting the real Metal kit and
/// native controls. No local profile, MCP registration or trainer access.
@MainActor enum DesignPreview {
    static func render(to directory: URL) throws {
        try FileManager.default.createDirectory(at:directory,withIntermediateDirectories:true)
        let game = Game(previewOnly:true)
        var profile = game.library.rider
        profile.name = "Alex"
        profile.bodyProfile = BodyProfile(height:183,source:.estimate,age:32,sex:.male)
        game.saveRider(profile)
        let studio = KitStudio()
        for name in DesignCatalog.presets.keys.sorted() {
            let paint = DesignCatalog.presets[name] ?? [:]
            let kit = try DesignCatalog.applying(paint.merging([
                "frameName":"openballern","topTubeName":"A. KIM","decalColor":"#FFFCF1",
                "hair":"Curls","beard":"Stubble","glasses":"Shield","lensColor":"#1DE8D2",
                "expression":"Smile","sleeveLogo":KitDecal.openballern,"tape":"Chevron","cuffStyle":"Twin",
                "hubs":"Crownline 72","computer":"Navirun Tour","tapeColor":"#262034"
            ]) { _, last in last },to:.standard)
            game.saveKit(kit)
            for view in ["jersey","rider","bike"] {
                try studio.preview(kit,view)?.write(to:directory.appendingPathComponent(name+"-"+view+".png"))
            }
            if name == "Aurora" {
                try panel(game,.jersey,"Colors",directory,"Garage")
                try panel(game,.jersey,"Details",directory,"Jersey-Details")
                game.saveKit(try DesignCatalog.applying(["rearRimName":"Night Shift"], to: kit))
                try panel(game,.bike,"Wheels",directory,"Wheels")
                game.saveKit(kit)
                try panel(game,.bike,"Drive",directory,"Drive")
                try panel(game,.bike,"Hubs",directory,"Freehubs")
                try panel(game,.rider,"Body",directory,"Body")
                game.saveKit(try DesignCatalog.applying(["glasses":"None"], to: kit))
                try panel(game,.rider,"Face",directory,"Character")
                game.saveKit(try DesignCatalog.applying([
                    "jerseyName":"KIM","jerseyNumber":"27","printPanel":"Dark","printColor":"#FFFCF1"
                ], to:kit))
                try panel(game,.jersey,"Print",directory,"Print",compact:true)
                game.saveKit(kit)
                try panel(game,.bike,"Frames",directory,"Frames",compact:true)
                let road = RideSceneView(frame:.init(x:0,y:0,width:1440,height:850))
                road.configure(kit:kit,body:profile.body)
                road.update(distance:176,speed:9,cadence:88,grade:1)
                for mode in [0,4] {
                    road.cameraMode = mode
                    guard let data = road.snapshot().tiffRepresentation else { throw CocoaError(.fileWriteUnknown) }
                    try NSBitmapImageRep(data:data)?.representation(using:.png,properties:[:])?
                        .write(to:directory.appendingPathComponent("Road-\(mode).png"))
                }
            }
        }
        try ridePlanner(game, directory)
    }

    private static func ridePlanner(_ game: Game, _ directory: URL) throws {
        let rect = NSRect(x:0,y:0,width:1440,height:850)
        let scene = RideSceneView(frame:rect)
        scene.update(distance:176,speed:9,cadence:88,grade:1)
        let friends = [
            OnlineFriend(username:"benji",name:"Benji",status:"friend",live:false,liveDemo:false),
            OnlineFriend(username:"nora",name:"Nora",status:"friend",live:false,liveDemo:false)
        ]
        let ui = ZStack {
            Image(nsImage:scene.snapshot()).resizable()
            Color.black.opacity(0.33)
            RidePlanner(online:game.online,friends:friends,initial:.azure,username:"nora",
                        tracks:.constant([]),preview:true,page:.constant(.plan("nora")))
                .frame(width:780,height:365).padding(24).glass(25)
        }.frame(width:rect.width,height:rect.height).foregroundStyle(.white).preferredColorScheme(.dark).tint(Paint.orange)
        try capture(ui, in:rect, to:directory.appendingPathComponent("Ride-Planner.png"))
    }

    private static func panel(_ game: Game,_ section: DesignSection,_ page: String,_ directory: URL,
                              _ name: String, compact: Bool = false) throws {
        let w: CGFloat = compact ? 908:1220, h: CGFloat = compact ? 604:774
        let rect = NSRect(x:0,y:0,width:w,height:h)
        let ui = Garage(game:game,initial:section,page:page)
            .frame(width:w,height:h).foregroundStyle(.white).preferredColorScheme(.dark).tint(Paint.orange)
        try capture(ui, in:rect, to:directory.appendingPathComponent(name+".png"))
    }

    private static func capture(_ ui: some View, in rect: NSRect, to url: URL) throws {
        let host = NSHostingView(rootView:ui)
        let window = NSWindow(contentRect:rect,styleMask:[.borderless],backing:.buffered,defer:false)
        window.isOpaque = false
        window.backgroundColor = .clear
        window.appearance = NSAppearance(named:.darkAqua)
        window.contentView = host
        host.frame = rect
        host.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.1))
        host.layoutSubtreeIfNeeded()
        guard let pixels = host.bitmapImageRepForCachingDisplay(in:rect) else { throw CocoaError(.fileWriteUnknown) }
        host.cacheDisplay(in:rect,to:pixels)
        try pixels.representation(using:.png,properties:[:])?.write(to:url)
        window.contentView = nil
    }
}
