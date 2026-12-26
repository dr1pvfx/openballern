import AppKit

/// Local synthetic rides, for the world chooser artwork and pack snapshots.
@MainActor enum WorldPreview {
    static func render(to directory: URL) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let view = RideSceneView(frame: .init(x:0,y:0,width:1280,height:720), graphics: .saved())
        func save(_ name: String, thumbnail: Bool = false) throws {
            let frame = view.snapshot()
            let image = thumbnail ? NSImage(size:.init(width:480,height:216), flipped:false) { rect in
                frame.draw(in:rect, from:.init(x:0,y:102,width:1280,height:576), operation:.copy, fraction:1)
                return true
            } : frame
            guard let raw = image.tiffRepresentation, let rep = NSBitmapImageRep(data:raw),
                  let data = rep.representation(using:thumbnail ? .jpeg : .png, properties:[.compressionFactor:0.91])
            else { throw CocoaError(.fileWriteUnknown) }
            try data.write(to:directory.appendingPathComponent(name + (thumbnail ? ".jpg" : ".png")))
        }
        let locations: [RideWorld:Double] = [.azure:24,.dunes:540,.blossom:130,.fjord:300,.alpine:840,
                                              .canyon:640,.ember:120,.midnight:530,.glenmore:332]
        view.kit = .standard
        for world in RideWorld.allCases where world.circuit == nil {
            try autoreleasepool {
                let d = locations[world] ?? 10
                view.world = world
                view.cameraMode = 0
                view.update(distance:d,speed:9,cadence:88,grade:world.grade(at:d))
                try save(world.rawValue)
                try save(world.rawValue,thumbnail:true)
                if world == .glenmore {
                    view.update(distance:383,speed:12,cadence:95,grade:0)
                    try save("GlenmoreFinish")
                    view.cameraMode = 4
                    view.update(distance:100,speed:12,cadence:95,grade:0)
                    try save("GlenmoreBank")
                    view.cameraMode = 1
                    view.update(distance:55,speed:10,cadence:88,grade:0)
                    try save("GlenmoreWide")
                    view.cameraMode = 0
                    view.aerialPreview = true
                    try save("GlenmoreOval")
                    view.aerialPreview = false
                }
            }
        }
        view.world = .azure
        let distance = 216.0
        var pack = RiderPack()
        let gaps: [Double] = [3.1,1.3,5.3,7,10,9,15]
        let colors: [UInt32] = [0x1d7eff,0xe83982,0xfebb26,0x8855ec,0xf4f8ff,0xefbd23,0x6eeddd]
        let riders = [ClubBike.brff,.intec,.backroadAL,.wechsel,.ajcpt3,.retro,.muellrad].enumerated().map { i, bike in
            OnlineRider(id:String(i), name:"Rider \(i)",distance: distance + gaps[i],
                        speed:8,watts:204,rpm:89,bike:bike.rawValue,
                        color:colors[i],
                        green:i==0,demo:true)
        }
        view.pack = pack.update(riders,distance:distance,world:.azure,now:1)
        view.update(distance:distance,speed:8,cadence:88,grade:RideWorld.azure.grade(at:distance))
        try save("Pack")
        view.pack = []
        view.green = true
        view.cameraMode = 4
        try save("Green")
    }
}
