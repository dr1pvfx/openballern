import Foundation
import XCTest
@testable import OpenZwift

final class AnalyticsTests: XCTestCase {
    private func sample(_ second: Int, watts: Int = 150, distance: Double = 0) -> RidePoint {
        RidePoint(second: second, watts: watts, cadence: nil, heart: nil, distance: distance,
                  speed: 0, grade: 0, gear: 8, erg: nil)
    }

    func testRollingPowerUsesCompleteWindowsIncludingCoasting() {
        let points = (1...1205).map { sample($0, watts: $0 <= 1200 ? 100 : 500) }
        let result = RideAnalytics(points: points)
        XCTAssertEqual(result.best5s, 500)
        XCTAssertEqual(result.best1min, 133)
        XCTAssertEqual(result.best5min, 107)
        XCTAssertEqual(result.best20min, 102)

        let sprint = RideAnalytics(points: (1...5).map { sample($0, watts: $0 == 5 ? 500 : 0) })
        XCTAssertEqual(sprint.best5s, 100)
        XCTAssertNil(sprint.best1min)
        XCTAssertNil(sprint.bestLap)
        let gap = [1, 2, 4, 5, 6].map { sample($0) }
        XCTAssertNil(RideAnalytics(points: gap).best5s)
        XCTAssertNil(RideAnalytics(points: []).best5s)
    }

    func testCourseLapsInterpolateCrossingsAndIgnorePartialLaps() throws {
        let points = (1...1301).map { second in
            let distance = second <= 801 ? second * 10 - 5 : 8005 + (second - 801) * 16
            return sample(second, distance: Double(distance))
        }
        let first = RideAnalytics(points: Array(points.prefix(900)))
        XCTAssertEqual(first.laps, 1)
        XCTAssertEqual(try XCTUnwrap(first.bestLap), 800.5, accuracy: 0.0001)
        let both = RideAnalytics(points: points)
        XCTAssertEqual(both.laps, 2)
        XCTAssertEqual(try XCTUnwrap(both.bestLap), 500.1875, accuracy: 0.0001)
        let saved = try JSONEncoder().encode(both)
        XCTAssertEqual(try JSONDecoder().decode(RideAnalytics.self, from: saved), both)
    }

    private let rider = UUID()
    private func summary(_ date: Date, seconds: Int = 600, watts: Int = 100, meters: Double = 4500,
                         riderID: UUID? = nil, source: RideInput = .bluetooth) -> RideSummary {
        RideSummary(date: date, riderID: riderID ?? rider, title: "Test", duration: seconds, distance: meters,
                    ascent: 20, average: watts, peak: 320, kilojoules: watts * seconds / 1000, ftp: nil,
                    input: source.rawValue)
    }

    func testCaloriesUseRiderWorkAndKeepLivePrecisionThroughSave() throws {
        var ride = Ride(rider: Rider(), source: .bluetooth, mode: .free)
        XCTAssertEqual(ride.estimatedCalories, 0)
        ride.advance(seconds: 30, sample: SensorSample(watts: 190))
        ride.advance(seconds: 60, sample: SensorSample(watts: 0))
        XCTAssertEqual(ride.estimatedCalories, 6)
        let saved = try JSONEncoder().encode(ride.summary)
        let restored = try JSONDecoder().decode(RideSummary.self, from: saved)
        XCTAssertEqual(restored.kilojoules, 6) // 5,700 J rounds to 6 kJ, which alone would give 7 kcal.
        XCTAssertEqual(restored.estimatedCalories, ride.estimatedCalories)
        let stats = RiderStats(history: [restored], riderID: ride.rider.id, period: .all)
        XCTAssertEqual(stats.totals.estimatedCalories, ride.estimatedCalories)
        XCTAssertEqual(stats.buckets.last?.totals.estimatedCalories, ride.estimatedCalories)
    }

    func testRiderFilterDeduplicationWeightedPowerAndSeparateLaps() throws {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let saved = try JSONEncoder().encode(summary(now))
        let first = try JSONDecoder().decode(RideSummary.self, from: saved)
        XCTAssertNil(first.analytics)
        XCTAssertNil(first.joules)
        XCTAssertEqual(first.estimatedCalories, 65)
        let data = RiderStats(history: [
            first, first, summary(now, seconds: 1800, watts: 200, meters: 12500),
            summary(now, source: .demo), summary(now, riderID: UUID()), summary(now.addingTimeInterval(1)),
            summary(now, seconds: 0), summary(now, watts: 0, meters: 0)
        ], riderID: rider, period: .week, now: now)
        XCTAssertEqual(data.totals.count, 2)
        XCTAssertEqual(data.activeDays, 1)
        XCTAssertEqual(data.totals.seconds, 2400)
        XCTAssertEqual(data.totals.average, 175)
        XCTAssertEqual(data.totals.work, 420)
        XCTAssertEqual(data.totals.estimatedCalories, 456)
        XCTAssertEqual(data.totals.meters, 17000)
        XCTAssertEqual(data.totals.laps, 1) // never join partial laps from two rides
    }

    func testCalendarDaysAndPreviousPeriodAcrossClockChange() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(identifier: "Europe/Berlin"))
        let now = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 3, day: 31, hour: 12)))
        let start = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 3, day: 25)))
        let history = [summary(start), summary(start.addingTimeInterval(-1)), summary(now)]
        let week = RiderStats(history: history, riderID: rider, period: .week, now: now, calendar: calendar)
        XCTAssertEqual(week.totals.count, 2)
        XCTAssertEqual(week.previous.count, 1)
        XCTAssertEqual(week.totals.estimatedCalories, 130)
        XCTAssertEqual(week.previous.estimatedCalories, 65)
        XCTAssertEqual(week.buckets.count, 7)
        XCTAssertEqual(week.buckets.first?.start, start)
        XCTAssertEqual(week.buckets.first?.totals.count, 1)
        XCTAssertEqual(week.buckets.first?.totals.estimatedCalories, 65)
        XCTAssertEqual(week.buckets[1].totals.estimatedCalories, 0)
        XCTAssertEqual(week.buckets.last?.totals.count, 1)
        let month = RiderStats(history: history, riderID: rider, period: .month, now: now, calendar: calendar)
        XCTAssertEqual(month.activeDays, 3)
        XCTAssertEqual(month.buckets.count, 30)
    }

    func testLongHistoriesFitTheChartAndKeepEveryRide() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let history = (0..<80).map { summary(now.addingTimeInterval(Double(-$0 * 200 * 86400))) }
        let data = RiderStats(history: history, riderID: rider, period: .all, now: now)
        XCTAssertLessThanOrEqual(data.buckets.count, 31)
        XCTAssertEqual(data.totals.count, 80)
        XCTAssertEqual(data.buckets.reduce(0) { $0 + $1.totals.count }, 80)
    }
}
