import XCTest
@testable import Koffee
import Combine

/// KO.LEVELRISKCONTRA: the menubar popover drawn from `Fixture.overBedtimeLimit` at noon showed
/// "Current Level 0mg" beside "Risk High". The fixture is possible (the 200mg dose is logged for
/// 15:00, so at noon the tank is empty and the bedtime projection is over the limit); the view was
/// the defect: it showed the tank's level and the bedtime projection's risk, two sources. The level
/// the popover shows beside the risk is now the one the risk is judged on, from one computed value.
@MainActor
final class MenuBarStatusAgreementTests: XCTestCase {
    override func tearDown() {
        DateHelper.pinnedNow = nil
        super.tearDown()
    }

    func test_over_bedtime_fixture_shows_the_level_that_makes_its_risk() throws {
        DateHelper.pinnedNow = RenderHarness.defaultInstant
        let fixture = try RenderHarness.Fixture.overBedtimeLimit()
        let manager = MenuBarManager()
        manager.bind(appState: fixture.state)

        let judged = expectation(description: "the status reaches a non-low risk")
        judged.assertForOverFulfill = false
        let token = manager.$status.sink { if $0.risk != .low { judged.fulfill() } }
        wait(for: [judged], timeout: 3.0)
        token.cancel()

        let status = manager.status
        let limit = fixture.state.safeCaffeineLimit
        XCTAssertEqual(status.risk, .high, "the fixture is over its bedtime limit, not by 1.5x")
        XCTAssertGreaterThan(status.shownMg, limit, "a High risk shown beside a level under the limit")
        XCTAssertEqual(
            MenuBarStatus.risk(forMg: status.shownMg, limit: limit), status.risk,
            "the risk was not judged on the level shown beside it"
        )
        XCTAssertEqual(status.shownMg, fixture.state.caffeineAtBedtime, accuracy: 0.001)
        XCTAssertEqual(status.currentMg, 0, accuracy: 0.001, "noon is before the fixture's 15:00 dose")
    }

    func test_risk_bands_are_one_function_of_the_shown_level() {
        XCTAssertEqual(MenuBarStatus.risk(forMg: 10, limit: 50), .low)
        XCTAssertEqual(MenuBarStatus.risk(forMg: 30, limit: 50), .medium)
        XCTAssertEqual(MenuBarStatus.risk(forMg: 60, limit: 50), .high)
        XCTAssertEqual(MenuBarStatus.risk(forMg: 80, limit: 50), .critical)
        let s = MenuBarStatus(currentMg: 5, bedtimeMg: 80, limit: 50)
        XCTAssertEqual(s.shownMg, 80)
        XCTAssertEqual(s.risk, .critical)
    }
}
