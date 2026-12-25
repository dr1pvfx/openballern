import Foundation
import simd

extension Nordschleife {
    // Orange rail panels at selected marshal positions. A negative station
    // places a post on the left. Only identified posts get number boards.
    static let marshal = [
        -610,870,-1140,1320,-1910,-2350,2880,3650,-3960,4120,4660,-5170,-5370,
        6110,-6410,7270,7460,8110,-8990,9610,-10190,-10480,11120,-11670,12115,
        -12230,-12380,12620,13040,-13450,13520,-13910,-14280,-14380,14450,
        -14560,14950,-15390,-15500,15760,-16190,16510,16920,17050,-17430,
        17880,-18420,19240,-19500,19900,20200,-20640
    ]

    private static let posts = [12230:"145",12380:"146",12620:"147"]

    func signs(_ m: inout WorldMesh,_ line: GrandPrix.Line,_ survey: Survey,_ start: Int,_ end: Int) {
        let span = start..<end
        func row(_ d: Int) -> Row { Row(self,line,survey,d) }
        func place(_ r: Row,_ side: Float,_ extra: Float = 0.6) -> V3 {
            r.point(side*(r.span(side)+extra))
        }

        // Section names and distance boards are oriented for the rider.
        func board(_ station: Int,_ side: Float,_ name: String,_ width: Float,
                   _ height: Float,_ bg: UInt32,_ ink: UInt32) {
            let r = row(station), right = r.road.right
            let normal = cross(right,up)
            let p = place(r,side)+up*2.15
            let gap = max(0,width/2-0.42)
            m.box(p-right*gap-up*1.95,V3(0.085,4,0.085),0x6a7377,right:right)
            if gap > 0.6 { m.box(p+right*gap-up*1.95,V3(0.085,4,0.085),0x6a7377,right:right) }
            m.box(p,V3(width+0.07,height+0.07,0.09),0xedeee9,right:right)
            m.box(p+normal*0.055,V3(width,height,0.045),bg,right:right)
            KitDecal.text(name).draw(&m,color:ink,maxWidth:width-0.2,maxHeight:height*0.71,normal:normal) { x,y in
                p+right*x+up*y+normal*0.096
            }
        }

        for (i,s) in sections.enumerated() where i > 0 && span.contains(s.start) {
            if sections[i-1].name == s.name || s.name == "T13" { continue }
            let side: Float = Self.apron(s.start,1) || row(s.start).turn > 0 ? -1 : 1
            board(s.start,side,s.name,min(5.5,max(2.85,Float(s.name.count)*0.3)),0.85,0x184960,0xfcf7e6)
        }
        for km in 1...20 where span.contains(km*1000) {
            board(km*1000,1,"\(km) km",1.25,0.83,0xf5f2e7,0x173447)
        }
        for d in [250,450] where span.contains(d) {
            board(d,-1,d == 250 ? "200 M" : "FINISH",2.4,0.85,0x133633,0x25ec7c)
        }
        for location in Self.marshal where span.contains(abs(location)) {
            let i = abs(location), r = row(i)
            let side: Float = location < 0 ? -1 : 1
            if let number = Self.posts[i] { board(i,side,number,0.96,0.8,0xfffcf2,0x18202d) }
            guard !Self.apron(i,side), !Self.deck(i) else { continue }
            let u = r.road.right, v = cross(u,up)
            let p = place(r,side,1.9)
            // Raised marshal shelter with a front window and overhanging roof.
            m.box(p-up*0.8,V3(1.95,4,1.74),0x8d9392,right:u)
            m.box(p+up*1.7,V3(1.88,1.03,1.67),0x294457,right:u)
            m.box(p+up*2.33,V3(2.38,0.22,2.18),0xeee9da,right:u)
            for x: Float in [-0.88,0.88] {
                m.box(p+u*x+v*0.86+up*1.7,V3(0.09,1.07,0.09),0xf0f0ec,right:u)
            }
            m.box(p+v*0.9+up*1.11,V3(1.97,0.25,0.12),0xff712e,right:u)
        }
        // Approximate positions of the modern monitoring and warning system.
        for count in [100,46] {
            for j in 0..<count {
                let i = (j*layout.length + (count == 100 ? 6100 : 13260))/count
                guard span.contains(i) else { continue }
                let r = row(i)
                let side: Float = r.turn > 0 || Self.apron(i,1) ? -1 : 1
                let right = r.road.right
                let p = place(r,side,0.89)
                if count == 100 {
                    m.box(p+up*1.6,V3(0.13,8.5,0.13),0x929e9d,right:right)
                    let arm = p+up*5.7-right*side*0.6
                    m.box(arm,V3(1.36,0.11,0.11),0x838c8c,right:right)
                    let lens = arm-right*side*0.57-up*0.2
                    m.box(lens,V3(0.36,0.28,0.54),0xe7e8e3,right:right)
                    m.box(lens+cross(right,up)*0.28,V3(0.24,0.21,0.08),0x151f29,right:right)
                } else {
                    m.box(p,V3(0.22,5.1,0.22),0x66696b,right:right)
                    m.box(p+up*2.6,V3(1.62,1.38,0.23),0x252f35,right:right)
                    m.box(p+up*2.6+cross(right,up)*0.13,V3(1.43,1.19,0.07),0x12191d,right:right)
                }
            }
        }
    }

    /// Original fan chalk and paint. Follow the road height and direction for
    /// every stroke rather than laying a flat decal across a climbing bend.
    func paint(_ m: inout WorldMesh,_ line: GrandPrix.Line,_ start: Int,_ end: Int) {
        func spot(_ d: Float,_ x: Float,_ h: Float) -> V3 {
            line.sample(d).point(x,lift(at:d,across:x)+h)
        }
        for i in [0,250,450] where (start..<end).contains(i) {
            let d = Float(i), span: Float = i == 0 ? 4.5 : 3.8
            let front = i == 0 ? Float(0.48) : 0.22
            let color: UInt32 = i == 0 ? 0xf3efe5 : 0x25ec7c
            m.quad(spot(d,-span,0.022),spot(d,span,0.022),spot(d+front,span,0.022),spot(d+front,-span,0.022),color)
        }
        let dense = [760...1540,5060...5500,7140...7710,11630...12040,12200...12500,
                     13260...14800,15140...15900,16300...16970,17090...17400]
        let words = ["RING","ALLES GUTE","24H","EIFEL","WIR","ALLEZ!","HÖLLE","1927","NORD","ADENAU",
                     "TEAM 13","VAMOS","GRÜN","RAD","KETTE","BERG","GIB GAS","EINMAL","VOLLGAS","KRAFT"]
        var random = LandscapeRandom(98241+start)
        for i in stride(from:start,to:end,by:10) {
            let busy = dense.contains { $0.contains(i) } && !(14700..<15852).contains(i)
            guard random.next() < (busy ? 0.74 : 0.072), i > 225,
                  !(12038...12195).contains(i), !(16985...17082).contains(i) else { continue }
            let d = Float(i)+random.between(-3,3)
            let x = random.between(-1.6,1.6)
            let tilt = random.between(-0.74,0.74)
            let color = random.pick([0xe1dfcc,0xa9a89f,0x9b9346,0xb0493c,0x6e8fa6,0xcac9b6,0xb0b3b0])
            func surface(_ u: Float,_ v: Float) -> V3 {
                spot(d+u*tilt+v,x+u-v*tilt,0.022)
            }
            if random.next() < 0.27 {
                let word = words[Int(random.next()*Float(words.count))]
                KitDecal.text(word).draw(&m,color:color,maxWidth:3.85,maxHeight:0.93,normal:up) { u,v in
                    surface(u,v*1.8)
                }
            } else {
                // Scuffed circles, arrows and hand-drawn hearts.
                let motif = Int(random.next()*3)
                let pts: [SIMD2<Float>]
                if motif == 0 {
                    pts = [SIMD2(-0.8,0.2),SIMD2(0,1.1),SIMD2(0.8,0.2),SIMD2(0,1.1),SIMD2(0,-1.2)]
                } else if motif == 1 {
                    pts = [SIMD2(0,-1),SIMD2(-1,0.36),SIMD2(-0.7,1),SIMD2(0,0.51),
                           SIMD2(0.7,1),SIMD2(1,0.36),SIMD2(0,-1)]
                } else {
                    pts = (0...12).map { j in
                        let angle = Float(j) * .pi / 6
                        return SIMD2(cos(angle),sin(angle)*1.26)
                    }
                }
                for (p,q) in zip(pts,pts.dropFirst()) {
                    let n = normalize(SIMD2(p.y-q.y,q.x-p.x))*random.between(0.04,0.085)
                    m.quad(surface(p.x+n.x,p.y+n.y),surface(p.x-n.x,p.y-n.y),
                           surface(q.x-n.x,q.y-n.y),surface(q.x+n.x,q.y+n.y),color)
                }
            }
        }
    }
}
