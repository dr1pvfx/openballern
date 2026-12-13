import Foundation

/// Integrates measured crank velocity. BLE reports cadence, not the physical
/// crank angle, so the starting angle is arbitrary and stays fixed at rest.
struct PedalClock {
    private(set) var phase = 0.0
    private(set) var rpm = 0.0
    private var lastFrame: TimeInterval?
    private var expiresAt: TimeInterval = -.infinity

    mutating func update(now: TimeInterval, rpm reading: Double?, sampledAt: TimeInterval, moving: Bool) {
        guard moving, now.isFinite, sampledAt.isFinite, sampledAt <= now,
              let reading, (0...300).contains(reading) else {
            lastFrame = nil
            rpm = 0
            return
        }

        let expiry = sampledAt + 2.2 // Same live-cadence window as SpinUp.
        if let previous = lastFrame, now > previous, now - previous <= 0.25 {
            // A packet may arrive between frames. Integrate the prior rate
            // only up to the sample time, then switch without smoothing.
            let change = max(previous, sampledAt)
            let before = max(0, min(change, expiresAt) - previous)
            let after = max(0, min(now, expiry) - change)
            let radians = (rpm * before + reading * after) * .pi / 30
            phase = (phase + radians).truncatingRemainder(dividingBy: 2 * .pi)
        }

        // Never replay a pause, display stall, or period of missing telemetry.
        lastFrame = now <= expiry ? now : nil
        expiresAt = expiry
        rpm = now <= expiry ? reading : 0
    }
}
