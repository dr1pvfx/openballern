import Foundation
import simd

/// Stations in metres on the complete T13 lap. Positive x is the rider's
/// right, y is vertical and z follows the horizontal tangent. See
/// NordschleifeLandmarks.md for the map references and sight-line adjustments.
enum NordschleifeLandmarks {
    private static let concrete: UInt32 = 0xb5b7b2, steel: UInt32 = 0x87959e
    private static let charcoal: UInt32 = 0x303743, chalk: UInt32 = 0xf4f3e7
    private static let glass: UInt32 = 0x06385468, red: UInt32 = 0xcd3037
    private static let blue: UInt32 = 0x185c9e, yellow: UInt32 = 0xffc539

    private struct Site {
        let p, x, z: V3

        init(_ road: RoadPoint) {
            p = road.p
            x = road.right
            z = cross(up,x)
        }

        func at(_ u: Float, _ h: Float, _ v: Float = 0) -> V3 {
            p + x*u + up*h + z*v
        }

        func box(_ m: inout WorldMesh, _ u: Float, _ h: Float, _ v: Float,
                 _ w: Float, _ height: Float, _ d: Float, _ color: UInt32) {
            m.box(at(u,h,v),V3(w,height,d),color,right:x)
        }

        func label(_ m: inout WorldMesh, _ text: String, _ u: Float, _ h: Float, _ v: Float,
                   _ w: Float, _ height: Float, _ normal: V3, _ color: UInt32 = chalk) {
            let origin = at(u,h,v), across = cross(up,normal)
            KitDecal.text(text).draw(&m,color:color,maxWidth:w,maxHeight:height,normal:normal) { a,b in
                origin + across*a + up*b
            }
        }
    }

    private enum Model {
        case t13(Int), pits, post, span, gantry, diner, booths, castle, village, camp(Int)
    }

    private struct Mark {
        let station: Int
        let offset, radius, along: Float
        let model: Model

        init(_ station: Int, _ offset: Float, _ radius: Float, _ model: Model, along: Float = 0) {
            self.station = station
            self.offset = offset
            self.radius = radius
            self.model = model
            self.along = along
        }
    }

    // Small adjoining clear zones follow the shape of the spectator banks and
    // stepped T13 footprint. Avoid clearing the woodland opposite the stand.
    private static let marks: [Mark] = [
        Mark(12,29,17,.t13(0)), Mark(36,30,17,.t13(1)), Mark(60,32,17,.t13(2)),
        Mark(84,33,17,.t13(3)), Mark(108,33,17,.t13(4)),
        Mark(1027,-25,19,.camp(0)), Mark(4061,0,22,.post),
        Mark(5339,-26,20,.camp(1)), Mark(8037,0,58,.village),
        Mark(14345,-25,23,.camp(2)), Mark(14397,-25,23,.camp(3)),
        Mark(14444,-25,23,.camp(4)), Mark(15253,-25,22,.camp(5)),
        Mark(15335,-25,22,.camp(6)), Mark(15372,-25,21,.camp(7)),
        Mark(18120,0,16,.gantry), Mark(19311,40,26,.diner), Mark(19368,22,22,.booths),
        Mark(19852,0,21,.span), Mark(20060,122,93,.castle), Mark(20780,-75,64,.pits,along:94)
    ]
    private static let decks = [1898..<1962, 8028..<8046, 17918..<17946]

    static func exclusions(_ line: GrandPrix.Line) -> [(center: V3, radius: Float)] {
        var areas = marks.map { mark in
            let s = Site(line.sample(Float(mark.station)))
            return (s.at(mark.offset,0,mark.along),mark.radius)
        }
        areas.append((line.sample(8103).point(-23),22))
        for d in stride(from:19238,through:19398,by:30) {
            areas.append((line.sample(Float(d)).point(32),32))
        }
        // Keep the approaches to the bridges open for their abutments.
        areas.append((line.sample(19852).point(-34),20))
        for range in decks {
            for d in stride(from:range.lowerBound,through:range.upperBound,by:12) {
                areas.append((line.sample(Float(d)).p,17))
            }
        }
        return areas
    }

    static func draw(_ m: inout WorldMesh, _ line: GrandPrix.Line, _ start: Int, _ end: Int) {
        draw(&m,start,end,sample:line.sample)
    }

    static func draw(_ m: inout WorldMesh, _ start: Int, _ end: Int, sample: (Float) -> RoadPoint) {
        guard start < end else { return }
        let block = start..<end
        for mark in marks where block.contains(mark.station) {
            let site = Site(sample(Float(mark.station)))
            switch mark.model {
            case .t13(let bay): testCentre(&m,site,bay)
            case .pits: paddock(&m,site)
            case .post: bridge(&m,site,antonius:false)
            case .span: bridge(&m,site,antonius:true)
            case .gantry: gantry(&m,site)
            case .village: village(&m,site,sample)
            case .diner: diner(&m,site)
            case .booths: tolls(&m,site)
            case .castle: castle(&m,site)
            case .camp(let index): camp(&m,site,index)
            }
        }
        for range in decks where block.overlaps(range) {
            if block.contains(range.lowerBound) {
                let middle = (range.lowerBound + range.upperBound)/2
                underpass(&m,middle,range.count,sample)
            }
            deck(&m,range.clamped(to:block),sample)
        }
        for range in [0..<210,19200..<19450,20710..<20832] where block.overlaps(range) {
            apron(&m,range.clamped(to:block),sample)
        }
    }

    /// The small service lane wraps through the lap seam. Sample every other
    /// metre to stay on the changing grade and tangent through Hohenrain.
    private static func apron(_ m: inout WorldMesh, _ range: Range<Int>, _ sample: (Float) -> RoadPoint) {
        let pit = !(19200..<19450).contains(range.lowerBound)
        let inner: Float = pit ? 5.5 : 6
        func width(_ i: Int) -> Float {
            if pit {
                let d = Float(i > 20000 ? i-20832 : i)
                return min(29,12+max(0,min((d+14)*0.82,(150-d)*0.42)))
            }
            return min(62,12+max(0,min(Float(i-19216),Float(19426-i)))*1.5)
        }
        for i in stride(from:range.lowerBound,to:range.upperBound,by:2) {
            let j = min(i+2,range.upperBound)
            let a = sample(Float(i)), b = sample(Float(j))
            let u = width(i), v = width(j)
            func ribbon(_ l: Float,_ h: Float,_ r: Float,_ k: Float,_ y: Float,_ tint: UInt32) {
                m.quad(a.point(l,y),b.point(h,y),b.point(k,y),a.point(r,y),tint)
            }
            ribbon(inner,inner,u,v,0.027,0x64666a)
            ribbon(u-0.18,v-0.18,u,v,0.036,chalk)
            m.quad(a.point(u,0.025),b.point(v,0.025),b.point(v,-4),a.point(u,-4),concrete,a.right)
            if pit ? i < 145 || i >= 20744 : (19232..<19398).contains(i) {
                let x = inner+0.55
                let color = pit ? [UInt32(0xd4444c),chalk,0x3268a4,chalk,0x6bb3df,chalk][i/4%6] : concrete
                m.quad(a.point(x),b.point(x),b.point(x,0.91),a.point(x,0.91),color,-a.right)
                m.quad(a.point(x,0.91),b.point(x,0.91),b.point(x+0.3,0.91),a.point(x+0.3,0.91),chalk)
                m.quad(a.point(x+0.3),b.point(x+0.3),b.point(x+0.3,0.91),a.point(x+0.3,0.91),concrete,a.right)
                if i%4 == 0 { ribbon(11,11,11.14,11.14,0.043,chalk) }
            }
            if !pit && (19258..<19396).contains(i) && i%4 == 0 {
                ribbon(34,34,40,40,0.044,chalk)
            }
        }
    }

    /// Five stepped precast bays. Six rows of seventeen panels per bay replace
    /// the former spectator seats. Charging stalls and windows face the apron.
    private static func testCentre(_ m: inout WorldMesh, _ s: Site, _ bay: Int) {
        let front = [Float(22),23.6,25.3,26.5,26.4][bay]
        s.box(&m,front+6.6,-0.5,0,13.2,9,24.5,concrete)
        s.box(&m,front-0.1,2.4,0,0.12,2.6,23.5,glass)
        for i in -3...3 {
            let v = Float(i)*3.45
            s.box(&m,front-0.22,1.9,v,0.32,4,0.25,steel)
        }
        s.box(&m,front+12.75,7.1,0,0.9,6.6,24,0x868988)
        for sign: Float in [-1,1] {
            m.face(s.at(front,4,12*sign),s.at(front+13,4,12*sign),s.at(front+13,10.55,12*sign),concrete,s.z*sign)
        }
        func cell(_ u: Float, _ v: Float, _ h: Float) -> V3 {
            s.at(front+u,4.32+u*0.49+h,v)
        }
        m.quad(cell(0,-12,0),cell(0,12,0),cell(13,12,0),cell(13,-12,0),steel)
        for i in 0..<6 {
            for j in -8...8 {
                let u = 0.1+Float(i)*2.15, v = Float(j)*1.395
                m.quad(cell(u,v-0.66,0.04),cell(u,v+0.66,0.04),
                       cell(u+2.07,v+0.66,0.04),cell(u+2.07,v-0.66,0.04),i%2 == 0 ? 0x213553 : 0x263e60)
            }
        }
        s.box(&m,front-0.49,4.3,0,1.9,1.26,23.9,charcoal)
        s.box(&m,front-1.47,3.8,0,0.12,0.14,23.9,red)
        if bay == 0 || bay == 4 {
            s.label(&m,"T13",front-1.48,4.37,0,4,0.83,-s.x)
        } else if bay == 2 {
            s.label(&m,"TEST & PERFORMANCE CENTER",front-1.48,4.37,0,20,0.83,-s.x)
        }
        if bay == 0 {
            // Fixed start signal and the timing cabin at the pit entrance.
            s.box(&m,15.2,1.55,-8,3.7,4.2,3.5,chalk)
            s.box(&m,15.2,2.74,-8,3.76,1.2,3.56,glass)
            s.box(&m,15.2,3.56,-8,4.2,0.4,4,red)
            s.box(&m,6.95,1.92,-11,0.19,3.9,0.19,steel)
            s.box(&m,6.95,3.75,-11,0.66,1.75,0.28,charcoal)
            for i in 0...2 {
                s.box(&m,6.95,3.2+Float(i)*0.55,-11.16,0.39,0.39,0.08,i == 0 ? 0x52ee81 : 0x561919)
            }
        }
        if bay == 3 {
            for v: Float in [-4,4] {
                s.box(&m,front-3,1,v,1,2,1.1,chalk)
                s.box(&m,front-3.52,1.42,v,0.1,0.68,0.7,charcoal)
                s.box(&m,front-3.53,1.91,v,0.1,0.13,0.95,0x67c889)
            }
        }
    }

    /// The pre-war paddock is behind Hohenrain, separate from the modern
    /// T13 access lane. Three rows of corrugated sheds ring a paved yard.
    private static func paddock(_ m: inout WorldMesh, _ s: Site) {
        s.box(&m,-75,-4,94,83,8,90,0x8c8d87)
        for side: Float in [-1,1] {
            let x = -75+side*36
            s.box(&m,x,1.54,94,8,3.3,81,steel)
            s.box(&m,x,3.32,94,9,0.32,82,0x535f64)
            for i in -10...10 {
                let d = Float(i)*3.8
                s.box(&m,x-4.1*side,1.32,94+d,0.17,2.7,3.45,0x798684)
                s.box(&m,x-4.2*side,2.89,94+d,0.18,0.4,2.7,0x286650)
            }
        }
        s.box(&m,-75,1.5,135,80,3,7,steel)
        s.box(&m,-75,3.21,135,81,0.42,8,charcoal)
        s.box(&m,-75,4.4,133,33,2.2,0.65,0x254437)
        s.label(&m,"HISTORISCHES FAHRERLAGER",-75,4.4,132.6,31,1.48,-s.z)
    }

    /// Service tracks cross above the racing line at Postbrücke and
    /// Antoniusbuche. Keep the beam undersides clear even on a grade.
    private static func bridge(_ m: inout WorldMesh, _ s: Site, antonius: Bool) {
        let left: Float = antonius ? -50 : -17
        let right: Float = antonius ? 15 : 20
        let width = right-left, middle = (right+left)/2
        let color = antonius ? blue : charcoal
        for sign: Float in [-1,1] {
            s.box(&m,sign*12.35,1.25,0,2.2,10.5,6.1,0x94948c)
            s.box(&m,sign*12.35,6.4,0,4,0.9,6.4,concrete)
            s.box(&m,sign*11.1,0.65,0,0.46,1.45,7,red)
            for i in 0..<4 {
                s.box(&m,sign*10.83,0.67,Float(i)*2-3,0.17,1.44,0.89,chalk)
            }
        }
        if antonius { s.box(&m,-34,1,0,2.1,11,6.1,concrete) }
        s.box(&m,middle,7.08,0,width,1.16,6.25,concrete)
        for v: Float in [-1.4,1.4] { s.box(&m,middle,6.17,v,width,0.73,0.8,steel) }
        for v: Float in [-3.02,3.02] {
            s.box(&m,middle,8.85,v,width,0.11,0.11,steel)
            for i in 0...Int(width/2) {
                s.box(&m,left+Float(i)*2,8.2,v,0.1,1.24,0.11,steel)
            }
        }
        s.box(&m,0,7.48,-3.22,24,2.41,0.24,color)
        s.label(&m,antonius ? "ANTONIUSBUCHE" : "AREMBERG",0,7.49,-3.38,16,1.44,-s.z)
        for u: Float in [-10,10] {
            if antonius {
                m.tube(s.at(u,7.5,-3.34),s.at(u,7.5,-3.41),0.97,yellow,n:12,caps:true)
            } else {
                for j: Float in [-0.62,0.18] {
                    let x = u+j
                    m.quad(s.at(x-0.39,8.19,-3.37),s.at(x+0.13,8.19,-3.37),
                           s.at(x+0.73,6.77,-3.37),s.at(x+0.21,6.77,-3.37),red,-s.z)
                }
            }
        }
    }

    private static func gantry(_ m: inout WorldMesh, _ s: Site) {
        for u: Float in [-11,11] {
            for v: Float in [-0.71,0.71] {
                s.box(&m,u,2.2,v,0.38,12,0.38,steel)
            }
            s.box(&m,u,0,0,1.15,2.5,2.2,concrete)
            for i in 0...4 {
                let y = 1+Float(i)*1.35
                let z: Float = i%2 == 0 ? -0.71 : 0.71
                m.tube(s.at(u,y,z),s.at(u,y+1.35,-z),0.09,steel,n:4)
            }
        }
        s.box(&m,0,7.8,0,22.7,0.28,1.65,steel)
        s.box(&m,0,6.86,0,22.7,1.9,1.6,chalk)
        s.box(&m,-8.5,6.86,-0.82,5.6,1.91,0.10,red)
        s.label(&m,"DÖTTINGER HÖHE",2.5,6.86,-0.89,14.4,1.35,-s.z,charcoal)
        s.label(&m,"18 KM",-8.5,6.86,-0.89,4.45,1.05,-s.z)
    }

    /// Unlike the two overpasses, the rider goes over these roads. The
    /// adjacent terrain drops away beneath the swept parapets and deck.
    private static func deck(_ m: inout WorldMesh, _ range: Range<Int>, _ sample: (Float) -> RoadPoint) {
        for i in stride(from:range.lowerBound,to:range.upperBound,by:2) {
            let a = sample(Float(i)), b = sample(Float(min(i+2,range.upperBound)))
            m.quad(a.point(-6.5,-1.23),b.point(-6.5,-1.23),b.point(6.5,-1.23),a.point(6.5,-1.23),concrete,-up)
            for sign: Float in [-1,1] {
                let x = 6.25*sign, edge = 6.5*sign
                let color = (8028..<8046).contains(i) ? blue : red
                let paint = i%8 < 4 ? color : chalk
                m.quad(a.point(edge,-1.23),b.point(edge,-1.23),b.point(edge,0.93),a.point(edge,0.93),concrete,a.right*sign)
                m.quad(a.point(x,-0.08),b.point(x,-0.08),b.point(x,0.93),a.point(x,0.93),paint,-a.right*sign)
                m.quad(a.point(x,0.93),b.point(x,0.93),b.point(edge,0.93),a.point(edge,0.93),chalk)
                m.box(a.point(edge,1.96),V3(0.08,2.1,0.1),steel,right:a.right)
                for y: Float in [1.73,2.95] {
                    m.quad(a.point(edge,y),b.point(edge,y),b.point(edge,y+0.07),a.point(edge,y+0.07),steel,-a.right*sign)
                }
            }
        }
    }

    private static func underpass(_ m: inout WorldMesh, _ middle: Int, _ span: Int, _ sample: (Float) -> RoadPoint) {
        let s = Site(sample(Float(middle)))
        let v = Float(span)/2
        for sign: Float in [-1,1] {
            let abutment = Site(sample(Float(middle)+sign*(v-1.6)))
            abutment.box(&m,0,-5.1,0,13,8,2.2,0x939592)
            if span > 40 {
                let pier = Site(sample(Float(middle)+sign*10))
                pier.box(&m,0,-5.1,0,12.4,8,1.14,0x82858a)
            }
        }
        m.quad(s.at(-48,-6.2,-4),s.at(-48,-6.2,4),s.at(48,-6.2,4),s.at(48,-6.2,-4),0x56595d)
        for i in -8...8 {
            let x = Float(i)*5
            m.quad(s.at(x,-6.16,-0.1),s.at(x,-6.16,0.1),s.at(x+2,-6.16,0.1),s.at(x+2,-6.16,-0.1),chalk)
        }
    }

    private static func village(_ m: inout WorldMesh, _ s: Site, _ sample: (Float) -> RoadPoint) {
        // The buildings beside the B257 face the hairpin and the climb to
        // Ex-Mühle. Place the upper two independently as the road turns.
        house(&m,Site(sample(8016)),43,0xe9d5bd,false)
        house(&m,Site(sample(8073)),38,chalk,true)
        house(&m,Site(sample(8091)),-24,0xf4eee2,false)
        house(&m,Site(sample(8109)),-22,0xe7dec6,false)
        s.box(&m,9.3,1.25,8,0.14,4.2,0.14,steel)
        s.box(&m,9.3,2.8,8,4.65,1.18,0.18,blue)
        s.label(&m,"BREIDSCHEID",9.3,2.8,7.88,4.3,0.94,-s.z)
    }

    private static func house(_ m: inout WorldMesh, _ s: Site, _ x: Float, _ wall: UInt32, _ cafe: Bool) {
        let y: Float = cafe ? 4.7 : 7
        let sign: Float = x > 0 ? 1 : -1
        let face = x-6*sign
        let black: UInt32 = 0x454451
        s.box(&m,x,y/2-3,0,12,y+6,15,wall)
        for side: Float in [-1,1] {
            let u = x+6.6*side
            m.quad(s.at(u,y,-8),s.at(u,y,8),s.at(x,y+3.9,8),s.at(x,y+3.9,-8),black)
            m.face(s.at(x-6,y,7.5*side),s.at(x+6,y,7.5*side),s.at(x,y+3.9,7.5*side),wall,s.z*side)
            s.box(&m,x,y+1.3,7.55*side,1.5,1.7,0.13,glass)
            for u: Float in [-4,0,4] {
                s.box(&m,x+u,y-1.9,7.55*side,1.6,1.8,0.13,glass)
            }
        }
        s.box(&m,x+2,y+3.5,4,0.9,3.8,0.9,0x925346)
        for z: Float in [-5,-1.6,1.6,5] {
            s.box(&m,face,y-1.66,z,0.29,1.93,2.14,glass)
            s.box(&m,face-sign*0.16,y-1.66,z,0.08,1.94,0.11,chalk)
        }
        if cafe {
            s.box(&m,face-0.22,4.35,0,0.47,1.05,14.4,red)
            s.label(&m,"IMBISS ZUR NORDSCHLEIFE",face-0.51,4.35,0,13,0.74,-s.x)
            for i in -7...7 {
                s.box(&m,face-1.45,3.55,Float(i),3,0.22,1,i%2 == 0 ? chalk : red)
            }
            s.box(&m,face-3,-1.8,0,6,4,15,concrete)
        } else {
            s.box(&m,face-sign,4,0,2.15,0.3,13,concrete)
            s.box(&m,face-sign*2,5.2,0,0.13,0.14,13,0x574438)
            for i in -6...6 {
                s.box(&m,face-sign*2,4.64,Float(i),0.11,1.07,0.14,0x574438)
            }
        }
    }

    /// The glazed diner has a barrel roof and exposed transverse ribs. The
    /// service road and toll lanes remain scenery alongside the open lap.
    private static func diner(_ m: inout WorldMesh, _ s: Site) {
        s.box(&m,42,-0.85,0,18,4,17,concrete)
        s.box(&m,42,3.68,0,17,5.1,16,red)
        s.box(&m,33.42,3.5,0,0.21,3.8,13.8,glass)
        s.box(&m,42,3.5,-8,14,3.8,0.18,glass)
        s.box(&m,30,-0.7,0,6.6,3.8,18,concrete)
        s.box(&m,26.8,1.87,0,0.1,1.4,18,glass)
        for i in -4...4 {
            s.box(&m,33.27,3.54,Float(i)*1.75,0.17,4.15,0.12,chalk)
            s.box(&m,42+Float(i)*1.75,3.54,-8.12,0.12,4.15,0.17,chalk)
        }
        for i in -5..<5 {
            func height(_ u: Float) -> Float { 8.44-u*u*0.024 }
            let a = Float(i)*2, b = a+2
            m.quad(s.at(42+a,height(a),-8.6),s.at(42+b,height(b),-8.6),
                   s.at(42+b,height(b),8.6),s.at(42+a,height(a),8.6),i%2 == 0 ? 0xb3242b : red)
            for v: Float in [-8.6,8.6] {
                m.quad(s.at(42+a,6,v),s.at(42+b,6,v),s.at(42+b,height(b),v),
                       s.at(42+a,height(a),v),red,v*s.z)
                m.tube(s.at(42+a,height(a),v),s.at(42+b,height(b),v),0.14,steel,n:5)
            }
        }
        s.box(&m,32.1,6.27,0,0.34,1.8,17.4,red)
        s.label(&m,"DEVIL'S DINER",31.88,6.32,0,13,1.4,-s.x)
        s.label(&m,"DEVIL'S DINER",42,6.88,-8.67,11.8,1.22,-s.z)
        for z: Float in [-5.8,0,5.8] {
            s.box(&m,29.3,2.69,z,0.1,3.1,0.1,chalk)
            m.solid(s.at(29.3,3.72,z),s.at(29.3,4.52,z),red,[V3(0,2.27,2.27),V3(1,0,0)],n:8)
            s.box(&m,29.3,1.88,z,1.4,0.13,1.5,steel)
        }
    }

    private static func tolls(_ m: inout WorldMesh, _ s: Site) {
        s.box(&m,25.9,1.1,0,7.6,6.3,13.8,0xdddddb)
        s.box(&m,25.9,2.77,0,7.76,1.44,14,glass)
        s.box(&m,25.9,4.17,0,8.3,0.79,14.5,red)
        s.box(&m,15.2,4.85,0,14.75,0.6,8.8,0x485561)
        s.box(&m,15.2,4.84,-4.47,14.8,1.26,0.21,red)
        s.label(&m,"NORDSCHLEIFE",15.2,4.85,-4.61,12,0.98,-s.z)
        for i in 0...3 {
            let x = 8.65+Float(i)*4.27
            s.box(&m,x,0.34,0,0.94,0.73,11.8,concrete)
            s.box(&m,x,2.1,1,0.32,5.3,0.32,chalk)
            s.box(&m,x,1.58,-1,0.65,1.68,0.94,charcoal)
            s.box(&m,x,1.8,-1.49,0.44,0.28,0.09,0x9fe5eb)
            if i < 3 {
                s.box(&m,x+2.1,3.87,-1,0.83,0.66,0.24,charcoal)
                s.box(&m,x+2.1,3.9,-1.16,0.36,0.33,0.08,0x79ee83)
                s.box(&m,x+2,1.05,2,3.38,0.17,0.15,chalk)
                for u: Float in [0.6,1.7,2.8] {
                    s.box(&m,x+u,1.05,2,0.48,0.18,0.18,red)
                }
            }
        }
    }

    /// The map location is beyond the renderer's 485 m fog limit. Compress
    /// the lateral distance to the hill, retaining the right-hand skyline on
    /// the approach to Antoniusbuche. Keep the 20 m height of the Bergfried.
    private static func castle(_ m: inout WorldMesh, _ s: Site) {
        let stone: UInt32 = 0xa39b89
        let summit = s.at(122,46)
        var rng = LandscapeRandom(1927)
        var ring = [V3]()
        for i in 0..<18 {
            let a = Float(i)*Float.pi/9
            let axis = s.x*cos(a)+s.z*sin(a)
            ring.append(axis)
            let root = summit+axis*52-up*13
            m.solid(root,root+up*rng.between(9,17),rng.pick([0x3c623e,0x345941,0x4c7248]),
                    [V3(0,5,5),V3(1,0,0)],n:5)
        }
        m.solid(summit-up*76,summit,0x47653b,
                [V3(0,89,89),V3(0.52,77,77),V3(0.9,48,48),V3(1,33,33),V3(1,0,0)],n:18)
        let keep = summit+s.x*3+s.z*2
        m.solid(keep,keep+up*20,stone,
                [V3(0,6.6,6.6),V3(0.84,5.6,5.6),V3(0.87,6.1,6.1),V3(1,6.1,6.1),V3(1,0,0)],n:18)
        for (i,d) in ring.enumerated() {
            if i%2 == 0 { m.box(keep+d*5.5+up*20.55,V3(1.3,1.3,2.1),stone,right:d) }
            if i%3 == 0 {
                m.box(keep+d*5.93+up*14,V3(0.33,2.4,0.84),charcoal,right:d)
                let tower = summit+d*23
                let h: Float = i == 6 ? 14 : 9
                m.tube(tower,tower+up*h,4.7,stone,n:10,caps:true)
                if i%2 == 0 {
                    m.solid(tower+up*h,tower+up*(h+9),charcoal,[V3(0,5,5),V3(1,0,0)],n:10)
                }
                let next = summit+ring[(i+3)%ring.count]*23
                let center = (tower+next)/2
                m.box(center+up*3.3,V3(23,6.9,2.54),0x897f70,right:normalize(next-tower))
                for u: Float in [0.31,0.46,0.61,0.76] {
                    m.box(tower+(next-tower)*u+up*7,V3(2.5,1.2,2.8),stone,right:normalize(next-tower))
                }
            }
        }
        m.tube(keep+up*20,keep+up*30,0.17,steel,n:4)
        flag(&m,keep+up*30,s.z,1.4)
    }

    private static func flag(_ m: inout WorldMesh, _ p: V3, _ z: V3, _ scale: Float) {
        for (i,tint) in [charcoal,red,yellow].enumerated() {
            let a = p-up*(Float(i)*0.43*scale)
            let b = a+(z*1.1+up*0.14)*scale
            let c = b+(z*1.22-up*0.18+cross(up,z)*0.21)*scale
            let drop = up*(0.43*scale)
            let n = cross(z,up)
            m.quad(a,b,b-drop,a-drop,tint,n)
            m.quad(b,c,c-drop,b-drop,tint,n)
        }
    }

    private static func camp(_ m: inout WorldMesh, _ s: Site, _ index: Int) {
        // Small spectator groups follow the outside of each bend. A grass
        // bank below the vehicles anchors the campsites on changing grades.
        var rng = LandscapeRandom(index+24)
        let tent = rng.pick([0xedab33,0x2764b1,0x418252,red,chalk])
        let bank: UInt32 = 0x7d9952
        s.box(&m,-29,-3,0,22,10,27,bank)
        m.quad(s.at(-18,2,-13.5),s.at(-18,2,13.5),s.at(-11,-1,13.5),s.at(-11,-1,-13.5),bank)
        for sign: Float in [-1,1] {
            m.face(s.at(-18,2,13.5*sign),s.at(-11,-1,13.5*sign),s.at(-18,-5,13.5*sign),bank,s.z*sign)
        }
        let pole = s.at(-18.5,11,10)
        m.tube(pole-up*9,pole,0.09,steel,n:4)
        flag(&m,pole,s.z,1)
        for v: Float in [-9.2,-4.1] {
            s.box(&m,-23,3.52,v,6.2,2.39,2.81,chalk)
            s.box(&m,-22.9,3.85,v,6.35,0.84,2.88,glass)
            s.box(&m,-22,4.85,v,4.46,0.34,2.97,chalk)
            s.box(&m,-23,3.24,v,6.27,0.22,2.95,tent)
            for x: Float in [-25,-21] {
                m.tube(s.at(x,2.43,v-1.42),s.at(x,2.43,v+1.42),0.46,charcoal,n:6,caps:true)
            }
        }
        for u: Float in [-25,-19] {
            for v: Float in [0.5,7.5] {
                s.box(&m,u,3.4,v,0.1,2.8,0.1,chalk)
            }
        }
        let roof = [s.at(-25,4.8,0.5),s.at(-19,4.8,0.5),s.at(-19,4.8,7.5),s.at(-25,4.8,7.5)]
        for i in 0..<4 {
            m.face(roof[i],roof[(i+1)%4],s.at(-22,6.5,4),i%2 == 0 ? tent : chalk)
        }
        for i in 0..<(index < 2 ? 10 : 20) {
            let x = rng.between(-17.7,-13.5)
            let z = Float(i)*1.2-11+rng.between(-0.2,0.2)
            let y = 2-(x+18)*3/7
            let shirt = rng.pick([0xc74e27,0x21498c,chalk,red,charcoal,yellow])
            s.box(&m,x,y+0.38,z,0.32,0.88,0.44,charcoal)
            s.box(&m,x,y+1.11,z,0.38,0.62,0.53,shirt)
            s.box(&m,x,y+1.6,z,0.32,0.35,0.3,rng.pick([0xe5b78f,0x885940,0xc58b60]))
            s.box(&m,x+0.06,y+1.79,z,0.44,0.13,0.33,i%2 == 0 ? red : charcoal)
            if i%3 == 0 {
                m.tube(s.at(x,y+1.26,z),s.at(x+0.48,y+1.94,z+0.19),0.09,shirt,n:4)
                s.box(&m,x+0.48,y+1.94,z+0.19,0.09,0.21,0.35,charcoal)
            }
        }
    }
}
