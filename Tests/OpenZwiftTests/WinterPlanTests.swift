import XCTest
@testable import OpenZwift

final class WinterPlanTests: XCTestCase {
    let rider = Rider()
    let zone = TimeZone(identifier: "Europe/Berlin")!
    var calendar: Calendar { WinterPlan.calendar(zone) }

    func testCalendarAndWorkload() throws {
        XCTAssertEqual(WinterPlan.sessions.count, 52)
        XCTAssertEqual(WinterPlan.slots.count, 52)
        XCTAssertEqual(WinterPlan.phases.count, 13)
        for year in [2027, 2028] {
            var last: Date?
            for (slot, session) in WinterPlan.sessions.enumerated() {
                let date = WinterPlan.date(slot: slot, year: year, calendar: calendar)
                XCTAssertEqual(WinterPlan.week(at: date, calendar: calendar), slot / 4)
                if let last {
                    let days = try XCTUnwrap(calendar.dateComponents([.day], from: last, to: date).day)
                    XCTAssertTrue((1...3).contains(days))
                    if days == 1 { XCTAssertEqual(WinterPlan.sessions[slot - 1].focus, .recovery) }
                }
                last = date
                XCTAssertTrue(session.workout.valid)
                XCTAssertEqual(session.workout.duration, 2700, session.workout.name)
                if [3, 7, 11].contains(slot / 4) {
                    XCTAssertTrue(session.workout.blocks.allSatisfy { $0.percent <= 65 })
                }
            }
            XCTAssertEqual(last, calendar.date(from: DateComponents(year: year, month: 4, day: 1)))
            XCTAssertNil(WinterPlan.week(at: calendar.date(byAdding: .day, value: 1, to: last!)!, calendar: calendar))
        }
    }

    private func activity(_ slot: Int, year: Int = 2027, actual: Int? = nil, source: RideInput = .bluetooth,
                          owner: UUID? = nil, duration: Int = 2700) -> RideSummary {
        let start = WinterPlan.date(slot: actual ?? slot, year: year, calendar: calendar)
        let session = WinterPlan.sessions[slot]
        return RideSummary(date: start.addingTimeInterval(Double(duration)), fitStartedAt: start,
                           riderID: owner ?? rider.id, title: session.workout.name, duration: duration,
                           distance: 18_000, ascent: 20, average: 180, peak: 300, kilojoules: 420, ftp: nil,
                           input: source.rawValue, mode: Mode.workout.rawValue, workoutCompleted: true,
                           workoutID: session.id, customWorkout: false)
    }

    private func progress(_ rides: [RideSummary], year: Int = 2029) -> Progression {
        let now = calendar.date(from: DateComponents(year: year, month: 1, day: 1))!
        return Progression(rider: rider, history: rides, now: now, timeZone: zone)
    }

    func testAllThirteenWeeksRequiredInOneSeasonAndAwardedOnce() throws {
        var skipped = activity(3)
        skipped.workoutCompleted = false
        var edited = activity(3)
        edited.customWorkout = true
        var legacy = activity(3)
        legacy.workoutID = nil
        var duplicate = activity(3)
        let first = activity(0)
        duplicate.id = first.id
        duplicate.fitStartedAt = first.fitStartedAt
        duplicate.date = first.date.addingTimeInterval(-1)
        let partial = [first, activity(1), activity(2), activity(0), activity(3, source: .demo),
                       skipped, edited, legacy, duplicate, activity(3, duration: 2699), activity(3, owner: UUID()),
                       activity(3, actual: 4), activity(3, year: 2028), activity(7), activity(3, year: 2030)]
        let before = progress(partial)
        XCTAssertEqual(before.winter.bestSeason, 0)
        XCTAssertFalse(before.collected.contains { $0.id == WinterPlan.badgeID })
        let week = progress(partial + [activity(3)])
        XCTAssertEqual(week.winter.bestSeason, 1)
        XCTAssertFalse(week.collected.contains { $0.id == WinterPlan.badgeID })

        let all = (0..<52).map { activity($0) }
        let missing = progress(Array(all.dropLast()) + [activity(51, year: 2028)])
        XCTAssertEqual(missing.winter.bestSeason, 12)
        XCTAssertEqual(missing.winter.weeks(in: 2028), 0)
        XCTAssertFalse(missing.collected.contains { $0.id == WinterPlan.badgeID })
        let after = progress(all)
        let badge = try XCTUnwrap(after.collected.first { $0.id == WinterPlan.badgeID })
        XCTAssertEqual(badge.name, "Winter Madness")
        XCTAssertEqual(after.badgeXP - missing.badgeXP, badge.xp)
        XCTAssertEqual(after.winter.completed[2027]?.count, 52)
        XCTAssertEqual(after.winter.bestSeason, 13)
        XCTAssertEqual(progress(all + all).collected.filter { $0.id == WinterPlan.badgeID }.count, 1)
        XCTAssertEqual(progress(all + (0..<52).map { activity($0, year: 2028) }).winter.bestSeason, 13)
    }

    func testIdentityPersistsThroughRecoveryAndCopiesDoNotCount() throws {
        let plan = WinterPlan.sessions[0].workout
        var ride = Ride(rider: rider, source: .bluetooth, mode: .workout, workout: plan)
        let sample = SensorSample(watts: 185, rpm: 82)
        ride.advance(seconds: 600, sample: sample)
        let header = try JSONEncoder().encode(ride.recoveryHeader(startedAt: Date()))
        let backup = RideRecovery(id: UUID(), header: try JSONDecoder().decode(RideRecovery.Header.self, from: header),
                                  state: ride.recoveryState, points: ride.points, fixes: [], revision: 1)
        var resumed = try backup.restore().ride
        resumed.advance(seconds: 2100, sample: sample)
        let summary = try JSONDecoder().decode(RideSummary.self, from: JSONEncoder().encode(resumed.summary))
        XCTAssertEqual(summary.workoutID, plan.id)
        XCTAssertEqual(summary.workoutCompleted, true)
        XCTAssertEqual(summary.customWorkout, false)
        var edited = plan
        edited.blocks[0].percent = 40
        XCTAssertNil(Ride(rider: rider, source: .bluetooth, mode: .workout, workout: edited).summary.workoutID)
        ride.skip()
        ride.advance(seconds: 2700, sample: sample)
        XCTAssertEqual(ride.summary.workoutCompleted, false)
    }
}
