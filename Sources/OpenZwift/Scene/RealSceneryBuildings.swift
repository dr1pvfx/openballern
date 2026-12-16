import Foundation
import simd

extension RealSceneryMesh {
    /// OpenMapTiles supplies a footprint, envelope heights and sometimes a
    /// colour. All window spacing and trim are stylised within that envelope.
    private struct Architecture {
        private static let walls: [UInt32] = [
            0xf3e7d0,0xdfd5c6,0xc17b60,0xe7be96,0xd4dedb,0xb9c9cc,0xf3d9b8,0xf4efe2
        ]
        private static let materials: [String:[UInt32]] = [
            "brick":[0xb87858,0xb96c4c,0x99533d,0xcd9871,0xdda779,0xe6d7bd],
            "plaster":[0xe8dbc4,0xe7d2af,0xe2dfd3,0xf2e5d1,0xd1bb93,0xbb785a],
            "industrial":[0xb8bfc0,0x98a4a7,0xccc6bc],
            "concrete":[0xccc2ae,0xe1dfd5,0xc3b7a3],
            "mixed":[0xc17759,0xead8b8,0xe2dac9,0xa65840,0xbc8668,0xc6ab8b]
        ]
        private static let named: [String:UInt32] = [
            "white":0xfcfbf4, "black":0x33373f, "gray":0x969da4, "grey":0x969da4,
            "lightgray":0xd3d3d3, "lightgrey":0xd3d3d3, "red":0xb94338, "brown":0x89583c,
            "yellow":0xf3d174, "beige":0xebe0c9, "green":0x678e73, "blue":0x436896
        ]
        let seed: Int
        let paint, roof, accent: UInt32
        let curtainWall, residential: Bool

        init(_ shape: RealMapFeature, elevation: Double, map: TrackMap) {
            // Derive variation from geography, never the rider, current page
            // centre or the order in which the surrounding tiles arrived.
            let p = map.unproject((shape.lo+shape.hi)*0.5,elevation:0)
            let x = Int((p.longitude*100_000).rounded()), y = Int((p.latitude*100_000).rounded())
            let seed = abs(x*37+y*53)
            self.seed = seed
            let value = shape.tags["colour"]?.lowercased() ?? ""
            let rgb = value.count == 7 && value.hasPrefix("#") ? UInt32(value.dropFirst(),radix:16) : nil
            let material = shape.tags["atlasMaterial"]
            let palette = Self.materials[material ?? ""] ?? Self.walls
            let surveyed = shape.tags["atlasPaint"].flatMap { value -> UInt32? in
                guard value.hasPrefix("#"), value.utf8.count == 7 else { return nil }
                return UInt32(value.dropFirst(),radix:16)
            }
            paint = surveyed ?? (material == nil
                ? rgb ?? Self.named[value] ?? palette[seed % palette.count] : palette[seed % palette.count])
            curtainWall = elevation >= 28 || (elevation >= 12 && seed % 5 == 0)
            residential = material != nil && material != "industrial" && elevation < 14 && !curtainWall
            let sampled = material != nil ? rgb : nil
            roof = sampled ?? shape.surveyRoof?.color ?? (curtainWall ? 0x52667c : [0x96503f,0x506075,0x586673,0xb66349][seed%4])
            accent = [0x386878,0x396758,0x954130,0x334a6c,0x854333][(seed/7)%5]
        }
    }

    /// Low, simple rectangular footprints can carry a hipped cap. Leave the
    /// top at the mapped height and take its depth out of the wall below.
    /// Never bridge a courtyard or approximate a concave outline with a fan.
    private static func hipped(_ shape: RealMapFeature, height: Double, top: Float, color: UInt32,
                               into mesh: inout WorldMesh) -> Float {
        guard shape.paths.count == 1, let ring = shape.paths.first, ring.count == 4,
              (4...16).contains(height) else { return top }
        let offset = length_squared(ring[1]-ring[0]) > length_squared(ring[2]-ring[1]) ? 0 : 1
        let x = ring[1+offset]-ring[offset], z = ring[(3+offset)%4]-ring[offset]
        let wide = length(x), short = length(z)
        guard short > 3, short < 18, wide < 42, abs(dot(x,z)) < wide*short*0.1,
              length(ring[offset]+x+z-ring[2+offset]) < short*0.12 else { return top }
        let eave = top - Float(min(height*0.20,short*0.23,2.4))
        func corner(_ i: Int) -> V3 {
            let p = ring[(i+offset)%4]
            return V3(Float(p.x),eave,-Float(p.y))
        }
        let a = corner(0), b = corner(1), c = corner(2), d = corner(3)
        let l = (a+d)*0.5, r = (b+c)*0.5
        let inset = (r-l)*Float(0.36*short/wide)
        let left = l+inset+up*(top-eave), right = r-inset+up*(top-eave)
        mesh.quad(a,b,right,left,color)
        mesh.quad(c,d,left,right,color)
        mesh.face(d,a,left,color)
        mesh.face(b,c,right,color)
        return eave
    }

    static func extrude(_ shape: RealMapFeature, near distance: Double, rider: SceneryPoint,
                        on land: RealSceneryTerrain, detail: inout Int, into mesh: inout WorldMesh,
                        photos: [RealTileID:MapTile] = [:]) -> Bool {
        let size = shape.hi-shape.lo
        let count = shape.paths.reduce(0) { $0+$1.count }
        guard min(size.x,size.y)>0.55, count >= 3, count <= 720 else { return false }
        let height = shape.surveyRoof?.height ?? Double(shape.tags["render_height"] ?? "") ?? 3
        let lower = Double(shape.tags["render_min_height"] ?? "") ?? 0
        guard height.isFinite,lower.isFinite,height>max(0,lower),height<=1_000 else { return false }
        let midpoint = (shape.lo+shape.hi)*0.5
        let base = land.ground(midpoint)
        // Keep the GPX passable through GPS errors, arcades and underpasses.
        if lower < 4 && !land.track.isRoaming {
            if land.road.nearest(midpoint).distance < 3.9 { return false }
            for line in shape.paths {
                for i in line.indices {
                    let a = line[i], step = line[(i+1)%line.count]-a
                    let n = min(96,max(1,Int(ceil(length(step)/6))))
                    for k in 0..<n {
                        let p = a+step*(Double(k)/Double(n))
                        if land.road.nearest(p).distance < 4 { return false }
                    }
                }
            }
        }

        let style = Architecture(shape,elevation:height,map:land.track.map)
        let top = Float(base+height), floor = Float(base+max(lower,0))
        let pitch = SurveyPitch(shape,height:height-lower,top:top)
        pitch?.closeWalls(shape.paths,color:style.paint,into:&mesh)
        let roofStart = mesh.vertices.count
        let eave: Float
        if let (id,solid) = shape.atlas {
            solid.draw(solid.roofs,wall:false,id:id,land:land,base:base,tint:style.roof,into:&mesh)
            eave = Float(base + solid.eave)
        } else if let pitch {
            pitch.draw(shape.paths,color:style.roof,into:&mesh)
            eave = pitch.eave
        } else if lower <= 0 && (shape.surveyRoof?.shape ?? .unknown) == .unknown {
            eave = hipped(shape,height:height,top:top,color:style.roof,into:&mesh)
        } else {
            eave = top
        }
        if shape.atlas == nil && top == eave { roof(shape.paths,y:top,tint:style.roof,into:&mesh) }
        if shape.surveyRoof?.color == nil && shape.atlas?.1.tint == nil {
            drape(photos,track:land.track,from:roofStart,onto:&mesh)
        }
        if let (id,solid) = shape.atlas {
            solid.draw(solid.walls,wall:true,id:id,land:land,base:base,tint:style.paint,into:&mesh)
        }
        for ring in shape.paths {
            for i in ring.indices {
                let a = ring[i], b = ring[(i+1)%ring.count]
                let p = V3(Float(a.x),eave,-Float(a.y)), q = V3(Float(b.x),eave,-Float(b.y))
                let span = length(q-p)
                guard span > 0.09 else { continue }
                let out = cross(up,(q-p)/span)
                var lowL = p, lowR = q
                lowL.y = lower > 0 ? floor : Float(land.ground(a))-0.52
                lowR.y = lower > 0 ? floor : Float(land.ground(b))-0.52
                let low = min(floor, max(lowL.y,lowR.y)+0.52)
                let floors = min(70,max(1,Int(((eave-low)/3.35).rounded())))
                let rows = min(42,max(1,Int(span/(style.curtainWall ? 2.45 : 3.15))))
                let facesStreet = dot(SceneryPoint(Double(out.x),-Double(out.z)),rider-a) >= -5
                let close = distance < 68 && facesStreet
                // Choose one LOD for the whole wall. Never stop halfway
                // through a facade if the detail budget has run out.
                let cost = 72 + floors*24 + rows*floors*(close ? 48 : 12)
                let detailed = distance < 148 && (facesStreet || distance < 24)
                    && cost <= detail && span > 1.65 && eave-low >= 2.65
                let tint = detailed || span < 1.25 || eave-low < 2.65 ? style.paint : style.paint | 0x04000000
                if shape.atlas == nil { mesh.quad(lowL,lowR,q,p,tint,out) }
                if detailed {
                    let start = mesh.vertices.count
                    facade(a:p,b:q,span:span,out:out,floor:low,floors:floors,rows:rows,
                           ground:lower <= 0,close:close,style:style,into:&mesh)
                    detail -= mesh.vertices.count-start
                }
            }
        }
        return true
    }

    private static func facade(a: V3,b: V3,span: Float,out: V3,floor: Float,floors: Int,rows: Int,
                               ground: Bool,close: Bool,style: Architecture,into mesh: inout WorldMesh) {
        let tangent = (b-a)/span, height = a.y-floor
        let origin = a-up*height
        func panel(_ left: Float,_ right: Float,_ bottom: Float,_ high: Float,_ tint: UInt32,_ inset: Float) {
            let offset = origin+out*inset+up*bottom
            let p = offset+tangent*left, q = offset+tangent*right
            let dy = up*(high-bottom)
            mesh.quad(p,q,q+dy,p+dy,tint,out)
        }
        func course(_ y: Float,_ depth: Float,_ tint: UInt32) {
            let p = origin+up*y, q = p+tangent*span, lip = out*depth
            mesh.quad(p,q,q+lip,p+lip,0x62676c,-up)
            panel(0,span,y,y+0.12,tint,depth)
            mesh.quad(p+up*0.12,q+up*0.12,q+lip+up*0.12,p+lip+up*0.12,tint)
        }
        let story = height/Float(floors), pitch = span/Float(rows)
        let trim: UInt32 = style.curtainWall ? 0x495963 : 0xf0e3c9
        if close {
            course(height-0.18,0.27,style.roof)
            panel(0,span,height-0.42,height-0.18,trim,0.09)
            if ground { panel(0,span,-0.18,0.40,0x8c867e,0.045) }
        } else { panel(0,span,height-0.28,height,style.roof,0.08) }

        for i in 0..<floors {
            let base = Float(i)*story, street = i == 0 && ground
            if close && i > 0 && (i == 1 || !style.curtainWall) { course(base-0.10,0.16,trim) }
            for k in 0..<rows {
                let selection = (i*11 + k*7 + style.seed)
                let lit: UInt32 = selection%13 < 6 ? 0x02000000 : 0x06000000
                let door = street && k == rows/2 && span > 5.5
                // Keep low residential windows and doors at street scale
                // even when a long blank wall would make a very wide bay.
                if style.residential {
                    let center = pitch*(Float(k)+0.5)
                    let half = min(pitch*0.32,door ? 0.56 : 0.62+Float(selection%4)*0.065)
                    let left = center-half, right = center+half
                    let sill = base + (door ? 0 : min(0.9,story*0.29))
                    let top = base + min(story*0.80,door ? 2.2 : 2.15+Float(style.seed%4)*0.08)
                    panel(left-0.07,right+0.07,sill-0.08,top+0.08,trim,0.055)
                    panel(left,right,sill,top,door ? style.accent : 0x476278 | lit,0.083)
                    if close && !door {
                        panel(center-0.028,center+0.028,sill,top,trim,0.10)
                        panel(left-0.10,right+0.10,sill-0.12,sill,trim,0.14)
                    }
                    continue
                }
                let broad = street || style.curtainWall
                let margin: Float = broad ? 0.09 : 0.21
                let left = pitch*(Float(k)+margin), right = pitch*(Float(k+1)-margin)
                let sill = base + (door ? 0 : story*(broad ? 0.16 : 0.25))
                let upper = base + story*(street ? 0.79 : 0.80)
                let pane: UInt32 = [0x517893,0x738fa2,0x395872,0x6a919f][selection%4]
                let glass = pane | lit
                if !close {
                    panel(left,right,sill,upper,glass,0.055)
                    panel(left,right,sill,sill+story*0.17,0x314358 | lit,0.072)
                    continue
                }
                panel(left-0.06,right+0.06,sill,upper+0.07,0x354350,0.06)
                panel(left+0.06,right-0.06,sill+0.07,upper-0.08,glass,0.078)
                panel(left+0.06,right-0.06,sill+0.07,sill+(upper-sill)*0.34,0x30475d | lit,0.09)
                let middle = (left+right)*0.5
                panel(middle-0.035,middle+0.035,sill,upper,trim,0.101)
                if !door { panel(left-0.11,right+0.11,sill-0.11,sill+0.035,trim,0.145) }
                if street && (door || style.seed%4 == 0) {
                    let p = origin+tangent*(left-0.11)+up*(upper+0.20)
                    let q = p+tangent*(right-left+0.22)
                    let awning = out*0.69-up*0.23
                    mesh.quad(p,q,q+awning,p+awning,style.accent)
                    mesh.quad(p+awning,q+awning,q+awning-up*0.13,p+awning-up*0.13,style.accent,out)
                } else if !style.curtainWall {
                    panel(left-0.09,right+0.09,upper+0.07,upper+0.17,trim,0.14)
                }
            }
        }
    }
}

/// Approximate a surveyed pitch in the direction of the longest wall.
/// Each facet drops linearly from ridge to eave. Clip the existing footprint
/// cells against those planes so even an L-shaped house keeps its recess.
private struct SurveyPitch {
    typealias Point = SceneryPoint
    private struct Plane {
        let gradient: Point
        let intercept: Double
        func drop(_ p: Point) -> Double { dot(gradient,p)+intercept }
    }

    private let planes: [Plane]
    private let top: Float
    let eave: Float

    init?(_ building: RealMapFeature, height: Double, top: Float) {
        guard let roof = building.surveyRoof, roof.shape != .unknown, roof.shape != .flat,
              height > 1, let ring = building.paths.first, ring.count >= 3,
              building.paths.reduce(0,{ $0+$1.count }) <= 64 else { return nil }
        var along = Point.zero
        for i in ring.indices {
            let edge = ring[(i+1)%ring.count]-ring[i]
            if length_squared(edge) > length_squared(along) { along = edge }
        }
        guard length_squared(along) > 0.01 else { return nil }
        along = normalize(along)
        var across = Point(-along.y,along.x)
        var lo = Point(repeating:.infinity), hi = -lo
        for v in ring {
            let p = Point(dot(v,along),dot(v,across))
            lo = simd_min(lo,p)
            hi = simd_max(hi,p)
        }
        let mid = (lo+hi)*0.5
        let center = along*mid.x+across*mid.y
        let half = (hi-lo)*0.5
        let length = max(half.x,half.y), width = min(half.x,half.y)
        guard width >= 0.5 else { return nil }
        if half.x < half.y { swap(&along,&across) }
        var facets = [Plane]()
        func pair(_ axis: Point, _ span: Double, _ run: Double) {
            for sign in [-1.0,1.0] {
                let slope = axis*(sign/run)
                facets.append(Plane(gradient:slope,intercept:1-span/run-dot(slope,center)))
            }
        }
        pair(across,width,width)
        if roof.shape == .hipped { pair(along,length,width*0.78) }
        if roof.shape == .pyramidal { pair(along,length,length) }
        planes = facets
        self.top = top
        let rise = roof.rise > 0 ? roof.rise : min(width*0.46,height*0.24)
        eave = top-Float(min(rise,height-0.8))
    }

    /// Intersect a convex cell or a wall segment with one facet's domain.
    /// A roof always uses the lowest of its planes at any given location.
    private func clip(_ points: [Point], to index: Int, closed: Bool) -> [Point] {
        var result = points
        let plane = planes[index]
        for j in planes.indices where j != index {
            guard result.count >= (closed ? 3 : 2) else { return [] }
            let other = planes[j]
            var a = closed ? result.last! : result[0]
            var d = plane.drop(a)-other.drop(a)
            var clipped = [Point]()
            for b in result {
                let e = plane.drop(b)-other.drop(b)
                if d*e < 0 { clipped.append(a+(b-a)*(d/(d-e))) }
                if e >= 0 { clipped.append(b) }
                a = b
                d = e
            }
            result = clipped
        }
        return result
    }

    private func vertex(_ xy: Point,_ i: Int) -> V3 {
        let drop = Float(min(1,max(0,planes[i].drop(xy))))
        return V3(Float(xy.x),top-(top-eave)*drop,-Float(xy.y))
    }

    func draw(_ rings: [[Point]],color: UInt32,into mesh: inout WorldMesh) {
        RealSceneryMesh.roofCells(rings) { a,b,c,d in
            let cell = [a,b,c,d]
            for i in planes.indices {
                let face = clip(cell,to:i,closed:true)
                guard face.count >= 3 else { continue }
                let first = vertex(face[0],i)
                for k in 2..<face.count {
                    mesh.face(first,vertex(face[k-1],i),vertex(face[k],i),color)
                }
            }
        }
    }

    /// Close gable ends and recessed walls between the eave and roof.
    func closeWalls(_ rings: [[Point]],color: UInt32,into mesh: inout WorldMesh) {
        for ring in rings {
            for k in ring.indices {
                let edge = [ring[k],ring[(k+1)%ring.count]]
                for i in planes.indices {
                    let part = clip(edge,to:i,closed:false)
                    guard part.count == 2 else { continue }
                    let a = vertex(part[0],i), b = vertex(part[1],i)
                    if max(a.y,b.y) <= eave { continue }
                    mesh.quad(V3(a.x,eave,a.z),V3(b.x,eave,b.z),b,a,color,cross(up,b-a))
                }
            }
        }
    }
}
