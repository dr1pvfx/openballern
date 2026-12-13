import Foundation
import simd

/// Local catalogue of the fourteen club builds. Coordinates in metres are
/// artist fits to the reference photos, not manufacturer fit specifications.
enum ClubBike: String, CaseIterable, Identifiable, Codable {
    case terraRace, stahlmaschine, brff, backroadAL, retro, wechsel, lavender
    case muellrad, ajcpt3, vanyon, huso, kubikes, zwiftRide, intec
    var id: String { rawValue }

    var name: String {
        switch self {
        case .terraRace: return "Veldmark Grit"
        case .stahlmaschine: return "Stahlspur"
        case .brff: return "Dunefoil"
        case .backroadAL: return "Meadowline AL"
        case .retro: return "Retro Renner"
        case .wechsel: return "Wendewerk Allroad"
        case .lavender: return "Lavender Haze"
        case .muellrad: return "Müllrad"
        case .ajcpt3: return "Dockline 3"
        case .vanyon: return "Gorgecraft Enduro"
        case .huso: return "Huso Road One"
        case .kubikes: return "Pocket Riot"
        case .zwiftRide: return "Stillstride"
        case .intec: return "Milepost Rando"
        }
    }

    var detail: String {
        switch self {
        case .terraRace: return "Carbon gravel race"
        case .stahlmaschine: return "Steel road and utility"
        case .brff: return "Aero gravel"
        case .backroadAL: return "Alloy all-road"
        case .retro: return "Classic steel road"
        case .wechsel: return "Custom steel all-road"
        case .lavender: return "Steel adventure"
        case .muellrad: return "Steel city single-speed"
        case .ajcpt3: return "Steel club road"
        case .vanyon: return "Endurance road"
        case .huso: return "Light road"
        case .kubikes: return "Compact balance-bike build"
        case .zwiftRide: return "Indoor-frame build"
        case .intec: return "Steel randonneur"
        }
    }

    var wordmark: String {
        switch self {
        case .terraRace: return "VELDMARK"
        case .stahlmaschine: return "STAHLSPUR"
        case .brff: return "DUNEFOIL"
        case .backroadAL: return "MEADOWLINE"
        case .retro: return "RENNER"
        case .wechsel: return "WENDEWERK"
        case .lavender: return "LAVENDER"
        case .muellrad: return "MUELLRAD"
        case .ajcpt3: return "DOCKLINE"
        case .vanyon: return "GORGECRAFT"
        case .huso: return "HUSO"
        case .kubikes: return "POCKET RIOT"
        case .zwiftRide: return "STILLSTRIDE"
        case .intec: return "MILEPOST"
        }
    }

    var paint: UInt32 {
        switch self {
        case .terraRace: return 0x8246bf
        case .stahlmaschine: return 0x343b47
        case .brff: return 0xf9ecc3
        case .backroadAL: return 0xb5c687
        case .retro: return 0x191824
        case .wechsel: return 0xbcc4c4
        case .lavender: return 0xc5b6d2
        case .muellrad: return 0x22584c
        case .ajcpt3: return 0x183a68
        case .vanyon: return 0x20232b
        case .huso: return 0xe7edf6
        case .kubikes: return 0x26a6a4
        case .zwiftRide: return 0xfffcf0
        case .intec: return 0xb71668
        }
    }

    var tyre: Float {
        switch self {
        case .kubikes: return 0.066
        case .muellrad, .lavender: return 0.046
        case .backroadAL: return 0.042
        case .terraRace, .brff: return 0.040
        case .intec: return 0.036
        case .wechsel, .huso: return 0.032
        case .retro: return 0.025
        default: return 0.028
        }
    }

    var rimDepth: Float {
        switch self {
        case .brff: return 0.058
        case .wechsel: return 0.052
        case .ajcpt3, .terraRace: return 0.044
        case .vanyon, .backroadAL: return 0.029
        case .retro, .stahlmaschine: return 0.023
        case .zwiftRide: return 0.068
        default: return 0.020
        }
    }

    var tanWall: Bool { [.ajcpt3, .wechsel, .backroadAL, .intec].contains(self) }
    var discBrakes: Bool { ![.retro, .huso, .kubikes, .zwiftRide].contains(self) }
    var singleSpeed: Bool { self == .kubikes || self == .zwiftRide || self == .muellrad }
    var flatBar: Bool { self == .kubikes || self == .muellrad }
    var steel: Bool { [.retro,.ajcpt3,.stahlmaschine,.lavender,.muellrad,.intec,.wechsel].contains(self) }
    var fit: BikeFit { BikeFit(self) }
}

struct BikeFit {
    let rear, front, crank, hip, saddle, grip: V3
    let crankLength, pedalOffset, wheelRadius: Float
    let seat, head, crown: V3

    init(_ model: ClubBike) {
        // Rear centre, front reach, seat cluster, head height, stack and grip width.
        let spec: (Float, Float, Float, Float, Float, Float)
        switch model {
        case .terraRace: spec = (0.428, 0.611, 0.725, 0.815, 0.895, 0.214)
        case .stahlmaschine: spec = (0.416, 0.591, 0.803, 0.825, 0.916, 0.203)
        case .brff: spec = (0.423, 0.615, 0.742, 0.81, 0.882, 0.202)
        case .backroadAL: spec = (0.436, 0.617, 0.704, 0.833, 0.912, 0.218)
        case .retro: spec = (0.415, 0.590, 0.823, 0.826, 0.925, 0.195)
        case .wechsel: spec = (0.423, 0.605, 0.774, 0.815, 0.896, 0.202)
        case .lavender: spec = (0.441, 0.616, 0.752, 0.844, 0.935, 0.228)
        case .muellrad: spec = (0.453, 0.616, 0.786, 0.847, 1.01, 0.300)
        case .ajcpt3: spec = (0.41, 0.597, 0.791, 0.811, 0.892, 0.201)
        case .vanyon: spec = (0.416, 0.598, 0.737, 0.822, 0.909, 0.207)
        case .huso: spec = (0.410, 0.589, 0.734, 0.806, 0.895, 0.207)
        case .kubikes: spec = (0.385, 0.558, 0.552, 0.781, 0.984, 0.258)
        case .zwiftRide: spec = (0.424, 0.608, 0.728, 0.780, 0.918, 0.208)
        case .intec: spec = (0.452, 0.615, 0.789, 0.838, 0.965, 0.210)
        }
        let (chainstay, reach, clusterY, headY, gripY, width) = spec
        wheelRadius = model == .kubikes ? 0.251 : 0.311 + model.tyre
        crankLength = model == .kubikes ? 0.136 : model == .retro ? 0.170 : 0.172
        pedalOffset = 0.106
        crank = V3(0, model == .kubikes ? 0.246 : 0.28, 0.055)
        rear = V3(0, wheelRadius, crank.z + chainstay)
        front = V3(0, wheelRadius, crank.z - reach)
        let saddleY: Float = model == .kubikes ? 0.923 : 0.975
        saddle = V3(0, saddleY, model == .zwiftRide ? 0.181 : 0.215)
        hip = saddle + V3(0, 0.101, -0.021)
        seat = crank + (saddle - crank) * ((clusterY - crank.y) / (saddleY - crank.y))
        head = V3(0, headY, front.z + 0.171)
        crown = V3(0, model == .kubikes ? 0.575 : 2 * wheelRadius + 0.026, head.z - 0.043)
        grip = V3(width, gripY, head.z - (model.flatBar ? 0.062 : 0.196))
    }
}
