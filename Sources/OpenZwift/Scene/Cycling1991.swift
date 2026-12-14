import Foundation
import simd

/// Horizontal slices (height, left, right) of a print, in hundredths of its
/// design space. Subdivide in both axes so the ink hugs curved fabric and tubes.
enum Cycling1991 {
    typealias Surface = (Float, Float) -> V3

    private static func stroke(_ mesh: inout WorldMesh, _ color: UInt32, _ normal: V3,
                               _ surface: Surface, _ rows: [V3]) {
        for (a,b) in zip(rows, rows.dropFirst()) {
            let steps = max(1, Int(ceil(length(b-a)/5)))
            let columns = max(1, Int(ceil(max(a.z-a.y,b.z-b.y)/5)))
            func point(_ i: Int, _ j: Int) -> V3 {
                let row = a + (b-a) * (Float(i)/Float(steps))
                return surface(row.y + (row.z-row.y) * (Float(j)/Float(columns)), row.x)
            }
            for i in 0..<steps {
                for j in 0..<columns {
                    mesh.quad(point(i,j), point(i,j+1), point(i+1,j+1), point(i+1,j), color, normal)
                }
            }
        }
    }

    /// The same swept, forked chrome flame on the sleeve and fork blade.
    static func flame(_ mesh: inout WorldMesh, silver: UInt32, normal: V3, surface: Surface) {
        stroke(&mesh,silver,normal,surface,[
            V3(0,15,15), V3(15,10,17), V3(30,-5,9), V3(44,-9,4), V3(55,-6,9),
            V3(66,2,18), V3(76,3,21), V3(87,-6,16), V3(100,-32,7)
        ])
        stroke(&mesh,silver,normal,surface,[
            V3(22,-29,-29), V3(37,-34,-26), V3(51,-30,-16), V3(60,-21,2),
            V3(68,-10,9), V3(76,-7,4), V3(85,-11,-11)
        ])
        stroke(&mesh,silver,normal,surface,[
            V3(25,41,41), V3(41,32,44), V3(56,15,34), V3(70,13,25), V3(81,17,17)
        ])
        stroke(&mesh,silver,normal,surface,[
            V3(64,-46,-46), V3(76,-44,-37), V3(83,-38,-27), V3(88,-35,-16), V3(92,-34,-6), V3(100,-32,-3)
        ])
        stroke(&mesh,silver,normal,surface,[
            V3(8,-43,-43), V3(24,-46,-39), V3(33,-41,-30), V3(40,-29,-29)
        ])
        stroke(&mesh,silver,normal,surface,[
            V3(58,46,46), V3(73,35,44), V3(87,12,35), V3(100,-12,7)
        ])
        let shadow = (silver >> 1) & 0x7f7f7f
        stroke(&mesh,shadow,normal,{ x,y in surface(x,y) + normal*0.00055 },[
            V3(28,6,6), V3(43,-5,1), V3(54,-2,3), V3(69,10,15), V3(78,9,17),
            V3(86,1,12), V3(97,-21,-21)
        ])
    }

    static func jersey(_ mesh: inout WorldMesh, green: UInt32, point: (Float,Float,Float) -> V3) {
        // Mirror the outer ones and the hooked nines around the spine.
        for side: Float in [-1,1] {
            func back(_ x: Float, _ y: Float) -> V3 { point(side*x*0.0185, 565-y*3.65, 3) }
            func mark(_ rows: [V3]) { stroke(&mesh, green, south, back, rows) }
            mark([V3(0,36,36), V3(8,35,39), V3(14,32,46), V3(22,37,44), V3(37,36,43),
                  V3(62,35,42), V3(73,32,44), V3(83,27,36), V3(87,19,26), V3(89,13,13)])
            mark([V3(9,39,39), V3(14,38,47), V3(20,43,50), V3(28,49,49)])
            mark([V3(13,33,33), V3(20,34,39), V3(30,37,37)])
            mark([V3(51,36,36), V3(64,31,37), V3(70,27,35), V3(77,32,32)])
            mark([V3(58,42,42), V3(71,39,45), V3(80,48,48)])
            mark([V3(4,0,0), V3(8,5,17), V3(13,2,23), V3(18,3,11), V3(31,2,11),
                  V3(45,4,11), V3(55,6,14), V3(66,11,18), V3(81,18,21), V3(100,21,21)])
            mark([V3(4,22,22), V3(10,14,20), V3(15,13,26), V3(22,20,29), V3(27,20,28),
                  V3(30,17,26), V3(33,8,24), V3(38,9,19), V3(42,14,14)])
            mark([V3(15,28,28), V3(25,24,29), V3(30,22,32), V3(35,25,25)])
            mark([V3(19,3,3), V3(28,5,11), V3(34,2,9), V3(40,1,1)])
            mark([V3(39,10,10), V3(51,7,13), V3(56,12,16), V3(59,20,20)])
            mark([V3(46,8,8), V3(55,6,12), V3(58,3,16), V3(60,1,13), V3(66,13,13)])
            mark([V3(62,16,16), V3(70,14,20), V3(75,17,24), V3(81,20,20)])
        }

        // A narrow knockout keeps the white italic lettering clear at ride distance.
        let white: UInt32 = 0xf7f8fb, black: UInt32 = 0x101114
        stroke(&mesh,black,south,{ x,y in point(x*0.018, 431-y*3.5, 4.5) },
               [V3(0,-46,48), V3(13,-48,46)])
        func italic(_ decal: KitDecal, width: Float, height: Float, color: UInt32,
                    normal: V3, surface: Surface) {
            decal.draw(&mesh,color:color,maxWidth:Float(decal.width),maxHeight:Float(decal.height),
                       normal:normal) { x,y in
                let h = y / Float(decal.height)
                return surface(width * (x / Float(decal.width) + h*0.045), height*h)
            }
        }
        italic(.text("CYCLING"),width:1.60,height:35,color:white,normal:south) { x,y in
            point(x,408+y,6)
        }

        // Rider's left chest, clear of the zip.
        for (radius,lift,color): (Float,Float,UInt32) in [(1,3,black),(0.90,4.5,white)] {
            let oval = (-10...10).map { i -> V3 in
                let y = Float(i)/10, w = sqrt(max(0,1-y*y))
                return V3(y*10,-w*16,w*16)
            }
            stroke(&mesh,color,-south,{ x,y in
                point(.pi+0.52+x*0.018*radius,462+y*2.35*radius,lift)
            },oval)
        }
        italic(.text("023"),width:0.39,height:20,color:black,normal:-south) { x,y in
            point(.pi+0.52+x,462+y,6)
        }
    }
}
