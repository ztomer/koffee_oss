import XCTest
@testable import Koffee

/// The one projection behind every "at bedtime" figure (toolbar, dashboard, history).
@MainActor
final class BedtimeProjectionTests: XCTestCase {
    private func at(_ hour: Int, _ minute: Int = 0) -> Date {
        DateHelper.date(bySettingHour: hour, minute: minute, second: 0, of: RenderHarness.defaultInstant)!
    }

    func test_the_projection_is_the_charts_own_level_at_bedtime_and_slower_metabolism_leaves_more() {
        let doses = [(at(9), 95.0)]
        func projected(_ metabolism: MetabolismRate) -> Double {
            projectBedtimeCaffeine(doses: doses, wakeTime: at(7), sleepTime: at(23), metabolism: metabolism)
        }
        XCTAssertEqual(projected(.medium), calculateCaffeineLevel(doses: doses, at: at(23)), accuracy: 0.001)
        XCTAssertEqual(projected(.medium), 95 * pow(0.5, 14.0 / 5), accuracy: 0.001)
        XCTAssertGreaterThan(projected(.slow), projected(.medium))
        XCTAssertGreaterThan(projected(.medium), projected(.fast))
    }

    /// A night shift: awake from 23:00, asleep at 06:00 the next day.
    func test_a_bedtime_before_the_wake_time_is_the_next_days() {
        let projected = projectBedtimeCaffeine(
            doses: [(at(23, 30), 95)], wakeTime: at(23), sleepTime: at(6), metabolism: .medium
        )
        XCTAssertEqual(projected, 95 * pow(0.5, 6.5 / 5), accuracy: 0.001)
    }
}
