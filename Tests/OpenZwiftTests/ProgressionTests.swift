import Foundation
import XCTest
@testable import OpenZwift

final class ProgressionTests: XCTestCase {
    private let rider = Rider(name: "Test")
    private let utc = TimeZone(secondsFromGMT: 0)!

    private func date(_ iso: String) -> Date {
        ISO8601DateFormatter().date(from: iso)!
    }

    private func ride(_ when: String, seconds: Int = 1800, metres: Double = 10_000,
                      climb: Double = 0, title: String = Mode.free.rawValue,
                      ftp: Int? = nil, source: String = RideInput.bluetooth.rawValue,
                      riderID: UUID? = nil) -> RideSummary {
        RideSummary(date: date(when), riderID: riderID ?? rider.id, title: title,
                    duration: seconds, distance: metres, ascent: climb, average: 180,
                    peak: 325, kilojoules: 324, ftp: ftp, input: source)
    }

    private func progress(_ history: [RideSummary], now: String = "2026-03-30T12:00:00Z",
                          zone: TimeZone? = nil) -> Progression {
        Progression(rider: rider, history: history, now: date(now), timeZone: zone ?? utc)
    }

    func testFreshRiderAndLevelBoundary() {
        let start = progress([])
        XCTAssertEqual(start.level, 1)
        XCTAssertEqual(start.nextLevelDistance, 10_000)
        XCTAssertEqual(start.xp, 0)
        XCTAssertEqual(start.streak, 0)
        XCTAssertEqual(start.badges.count, 25)
        XCTAssertEqual(start.challenges.count, 6)
        let all = start.badges + start.challenges
        XCTAssertEqual(Set(all.map(\.id)).count, all.count)
        XCTAssertTrue(all.allSatisfy { !$0.earned && $0.progress == 0 })
        XCTAssertEqual(Progression.baseXP(seconds: 29, distance: 499, ascent: 19), 0)
        XCTAssertEqual(Progression.baseXP(seconds: 30, distance: 500, ascent: 20), 3)
        XCTAssertEqual(Progression.baseXP(seconds: -2, distance: -.infinity, ascent: .nan), 0)
        let first = progress([ride("2026-03-30T09:00:00Z")])
        XCTAssertEqual(first.rideXP, 80)
        XCTAssertEqual(first.badgeXP, 20)
        XCTAssertEqual(first.challengeXP, 0)
        XCTAssertEqual(first.level, 2)
        XCTAssertEqual(first.fraction(), 0)
        XCTAssertEqual(first.nextLevelDistance, 22_000)
    }

    func testOnlyUniqueEligibleRidesForThisRider() {
        let when = "2026-03-29T11:00:00Z"
        let one = ride(when)
        let inputs = [one, one, ride(when, seconds: 0), ride(when, source: "Demo"),
                      ride(when, source: "Follow Zwift"), ride(when, riderID: UUID()),
                      ride("2026-03-31T12:00:00Z")]
        XCTAssertEqual(progress(inputs), progress([one]))
        XCTAssertEqual(progress(inputs).rides, 1)
    }

    func testHistoricalChallengesAwardOncePerPeriodAndSurviveRollover() {
        let jan = ride("2026-01-05T12:00:00Z", seconds: 14_400, metres: 20_000, climb: 500)
        let extra = ride("2026-01-05T15:00:00Z", seconds: 14_400, metres: 20_000, climb: 500)
        let feb = ride("2026-02-09T12:00:00Z", seconds: 14_400, metres: 20_000, climb: 500)
        XCTAssertEqual(progress([jan]).challengeXP, 35 + 80 + 60)
        XCTAssertEqual(progress([jan, extra]).challengeXP, 35 + 80 + 60)
        let old = progress([jan, extra, feb], now: "2026-02-09T18:00:00Z")
        XCTAssertEqual(old.challengeXP, 350)
        XCTAssertEqual(old.xp, old.rideXP + old.badgeXP + old.challengeXP)
        let later = progress([feb, extra, jan])
        XCTAssertEqual(later.xp, old.xp)
        XCTAssertEqual(later.level, old.level)
        XCTAssertEqual(later.weeklySeconds, 0)
        XCTAssertTrue(later.challenges.allSatisfy { !$0.earned })
    }

    func testPersonalGoalAdjustmentAndLivePreviewDoNotChangeXP() throws {
        let sessions = [ride("2026-01-05T12:00:00Z"), ride("2026-03-30T09:00:00Z")]
        let baseline = progress(sessions)
        let goal = try XCTUnwrap(baseline.challenges.first)
        XCTAssertEqual(goal.id, "week.time")
        XCTAssertEqual(goal.value, 30)
        XCTAssertEqual(goal.progressText, "30 / 90 min")
        XCTAssertEqual(goal.adding(15).progress, 0.5)
        XCTAssertTrue(goal.adding(60).earned)
        XCTAssertEqual(goal.adding(100).value, 90)
        XCTAssertEqual(goal.adding(.infinity), goal)
        let coast = try XCTUnwrap(baseline.challenges.first { $0.id == "week.coast" })
        XCTAssertEqual(coast.adding(9.99).progressText, "19.9 / 20 km")
        XCTAssertFalse(coast.adding(9.99).earned)
        XCTAssertEqual(coast.adding(10).progressText, "20 / 20 km")
        var changed = rider
        for minutes in [30, 180] {
            changed.weeklyMinutes = minutes
            let revised = Progression(rider: changed, history: sessions, now: date("2026-03-30T12:00:00Z"), timeZone: utc)
            XCTAssertEqual(revised.challenges.first?.earned, minutes == 30)
            XCTAssertEqual(revised.xp, baseline.xp)
        }
    }

    func testLocalMondayBoundaryAndDSTGraceWeek() throws {
        let berlin = try XCTUnwrap(TimeZone(identifier: "Europe/Berlin"))
        // These local Mondays are 167 hours apart because summer time starts.
        let rides = [ride("2026-03-22T23:30:00Z"), ride("2026-03-29T22:30:00Z")]
        let local = progress(rides, zone: berlin)
        XCTAssertEqual(local.streak, 2)
        XCTAssertEqual(local.weeklySeconds, 1800)
        XCTAssertEqual(progress(rides).weeklySeconds, 0)
        let grace = progress(rides, now: "2026-04-06T09:00:00Z", zone: berlin)
        XCTAssertEqual(grace.streak, 2)
        let gap = progress(rides, now: "2026-04-13T09:00:00Z", zone: berlin)
        XCTAssertEqual(gap.streak, 0)
        XCTAssertEqual(gap.bestStreak, 2)
        XCTAssertEqual(gap.badgeXP, local.badgeXP)
        XCTAssertEqual(gap.xp, local.xp)
    }

    func testOneWeekCanSpanTwoLocalMonthsAndTwoRidingDays() throws {
        let berlin = try XCTUnwrap(TimeZone(identifier: "Europe/Berlin"))
        let sessions = [ride("2026-03-31T21:40:00Z", climb: 150), ride("2026-03-31T22:15:00Z", climb: 100)]
        let result = progress(sessions, now: "2026-04-01T10:00:00Z", zone: berlin)
        XCTAssertEqual(result.weeklySeconds, 3600)
        XCTAssertEqual(result.weeklyDistance, 20_000)
        XCTAssertEqual(result.weeklyAscent, 250)
        XCTAssertEqual(result.challenges.first { $0.id == "month.climb" }?.value, 100)
        XCTAssertEqual(result.challenges.first { $0.id == "week.days" }?.earned, true)
        XCTAssertEqual(result.challengeXP, 35 + 25)
    }

    func testLegacyAndExplicitWorkoutMetadataAndBests() {
        let legacy = ride("2026-03-01T09:00:00Z", title: "Short hills")
        var custom = ride("2026-03-03T09:00:00Z", seconds: 2300, metres: 15_000, climb: 160)
        custom.mode = Mode.workout.rawValue
        custom.customWorkout = true
        custom.workoutCompleted = false
        let test = ride("2026-03-10T09:00:00Z", title: Mode.twenty.rawValue, ftp: 240)
        let free = ride("2026-03-20T09:00:00Z")
        let before = progress([legacy, custom, test, free])
        XCTAssertEqual(before.challenges.first { $0.id == "month.custom" }?.value, 1)
        custom.workoutCompleted = true
        let after = progress([legacy, custom, test, free])
        XCTAssertEqual(after.challengeXP - before.challengeXP, 50)
        XCTAssertEqual(after.badges.first { $0.id == "variety.3" }?.earned, true)
        XCTAssertEqual(after.bestFTP, 240)
        XCTAssertEqual(after.peakWatts, 325)
        XCTAssertEqual(after.longestSeconds, 2300)
        XCTAssertEqual(after.longestDistance, 15_000)
        XCTAssertEqual(after.mostAscent, 160)
        XCTAssertEqual(after.seconds, 7700)
        XCTAssertEqual(after.distance, 45_000)
    }

    func testAllLifetimeBadgesRemainReachableOnceEach() {
        let end = date("2026-03-30T09:00:00Z")
        var sessions: [RideSummary] = []
        for index in 0..<100 {
            let mode: Mode = index == 0 ? .ramp : index <= 10 ? .workout : .free
            let summary = RideSummary(
                date: end.addingTimeInterval(-Double(index * 86400)),
                riderID: rider.id, title: mode.rawValue,
                duration: 7200, distance: 50_000, ascent: 100, average: 170, peak: 205,
                kilojoules: 1224, ftp: mode == .ramp ? 200 : nil, input: RideInput.bluetooth.rawValue,
                mode: mode.rawValue, workoutCompleted: mode == .workout, customWorkout: mode == .workout
            )
            sessions.append(summary)
        }
        for slot in WinterPlan.sessions.indices {
            var winter = ride("2025-01-01T12:00:00Z", seconds: WinterPlan.seconds)
            winter.date = WinterPlan.date(slot: slot, year: 2025, calendar: WinterPlan.calendar(utc))
            winter.mode = Mode.workout.rawValue
            winter.workoutCompleted = true
            winter.customWorkout = false
            winter.workoutID = WinterPlan.sessions[slot].id
            sessions.append(winter)
        }
        let result = progress(sessions)
        XCTAssertTrue(result.badges.allSatisfy(\.earned))
        XCTAssertEqual(result.badgeXP, result.badges.reduce(0) { $0 + $1.xp })
        XCTAssertEqual(progress(Array(sessions.reversed()) + sessions), result)
        XCTAssertGreaterThanOrEqual(result.fraction(), 0)
        XCTAssertLessThan(result.fraction(), 1)
    }
}
