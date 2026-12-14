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

    /// Sample each shared corner once, then let Metal interpolate the image
    /// across the terrain or roofs. Run before adding roads, trim and trees.
    static func drape(_ tiles: [RealTileID:MapTile], track: RealTrack,
                      from start: Int, onto mesh: inout WorldMesh) {
        guard !tiles.isEmpty else { return }
        var sampled = [SIMD2<Float>:UInt32]()
        let missing = UInt32.max
        for i in start..<mesh.vertices.count where mesh.vertices[i].rgb != RealSceneryTerrain.Cover.water.rgb {
            let v = mesh.vertices[i]
            let key = SIMD2(v.x,-v.z)
            if sampled[key] == nil {
                let p = track.map.unproject(SceneryPoint(key),elevation:0)
                sampled[key] = MapTile.sample(p,in:tiles)?.color ?? missing
            }
            if let color = sampled[key], color != missing { mesh.vertices[i].rgb = color }
        }
    }
}
