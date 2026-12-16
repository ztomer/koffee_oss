import XCTest
@testable import Koffee

/// The choices Settings offers, by the names it shows, and the limit each one sets.
@MainActor
final class SettingsOptionsTests: XCTestCase {
    func test_sensitivity_offers_three_levels_each_with_its_bedtime_limit() {
        let limits = Dictionary(uniqueKeysWithValues: Sensitivity.allCases.map { ($0.displayName, $0.safeCaffeineAtBedtime) })
        XCTAssertEqual(limits, ["Low": 100, "Medium": 50, "High": 25])
    }

    func test_metabolism_offers_three_speeds() {
        XCTAssertEqual(Set(MetabolismRate.allCases.map(\.displayName)), ["Slow", "Medium", "Fast"])
    }

    func test_caffeine_is_the_only_compound_at_95_mg_and_a_five_hour_half_life() {
        XCTAssertEqual(NootropicCompound.allCases, [.caffeine])
        XCTAssertEqual(NootropicCompound.caffeine.optimalDoseMg, 95)
        XCTAssertEqual(NootropicCompound.caffeine.halfLifeHours, 5)
    }
}
