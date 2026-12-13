import Foundation
import simd

private extension RealHeightTile {
    init(grid: [Float]) { heights = grid }
}

extension RealSceneryMesh {
    /// At z12 the 256x256 Terrarium pixels have exactly the spacing of the
    /// z14 survey's 64x64 cells. Register the survey at pixel centres so the
    /// existing mesh, roadbed and roam physics sample the same merged DEM.
    static func terrainTiles(_ live: [RealTileID:RealHeightTile],
                             adding enhancements: [RealTileID:MapTile]) -> [RealTileID:RealHeightTile] {
        var merged = live
        for (key,tile) in enhancements where key == tile.id {
            let parent = RealTileID(z:12,x:key.x >> 2,y:key.y >> 2)
            let x = (key.x & 3)*64, y = (key.y & 3)*64
            // Out-of-coverage pixels remain unavailable to RealTerrainSource.
            var pixels = merged[parent]?.heights ?? [Float](repeating:.nan,count:256*256)
            for j in 0..<64 {
                for i in 0..<64 {
                    let uv = (SceneryPoint(Double(i),Double(j))+0.5)/64
                    pixels[(y+j)*256+x+i] = Float(tile.elevation(at:uv))
                }
            }
            merged[parent] = RealHeightTile(grid:pixels)
        }
        return merged
    }

    /// The terrain is an unindexed triangle list. Sample the orthophoto
    /// once per shared corner, then let Metal interpolate its RGB across
    /// each face. Retain the game's materials for water, roads and models.
    private static func drape(_ tiles: [RealTileID:MapTile], track: RealTrack,
                              before end: Int, onto mesh: inout WorldMesh) {
        typealias Cover = RealSceneryTerrain.Cover
        let land: Set<UInt32> = [Cover.open.rgb,Cover.city.rgb,Cover.farm.rgb,Cover.sand.rgb,
                                Cover.rock.rgb,Cover.grass.rgb,Cover.park.rgb,Cover.woodland.rgb]
        var sampled = [SIMD2<Float>:UInt32]()
        let missing = UInt32.max
        for i in 0..<end where land.contains(mesh.vertices[i].rgb) {
            let v = mesh.vertices[i]
            let key = SIMD2(v.x,-v.z)
            if sampled[key] == nil {
                let p = track.map.unproject(SceneryPoint(key),elevation:0)
                sampled[key] = MapTile.sample(p,in:tiles)?.color ?? missing
            }
            if let color = sampled[key], color != missing { mesh.vertices[i].rgb = color }
        }
    }

    static func build(track: RealTrack, distance: Double, features: [RealMapFeature],
                      tiles: [RealTileID:RealHeightTile], mapped: Bool, partial: Bool,
                      revision: Int, roam: RoamPose? = nil, coverage: Set<RealTileID>? = nil,
                      enhancements: [RealTileID:MapTile]) -> RealScenerySnapshot? {
        let combined = terrainTiles(tiles,adding:enhancements)
        guard let scene = build(track:track,distance:distance,features:features,tiles:combined,
                                mapped:mapped,partial:partial,revision:revision,roam:roam,
                                coverage:coverage), !Task.isCancelled else { return nil }
        guard !enhancements.isEmpty else { return scene }
        let styles = Set(enhancements.values.map(\.style))
        let photo = styles.contains(.realistic)
        let style = styles.count > 1 ? "Mixed" : photo ? "Realistic" : "Game look"
        var mesh = scene.context
        if photo { drape(enhancements,track:track,before:scene.shadowStart,onto:&mesh) }
        return RealScenerySnapshot(trackID:scene.trackID,revision:revision,context:mesh,shadowStart:scene.shadowStart,
                                   mapRoads:scene.mapRoads,areaLabel:scene.areaLabel,
                                   description:"AI · " + style + (partial ? " · partial" : ""),
                                   partial:partial,buildingCount:scene.buildingCount,roamSurface:scene.roamSurface)
    }
}
