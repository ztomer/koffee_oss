import Foundation

/// What the menu bar shows, computed once: the tank's level now, the bedtime projection, and the
/// risk judged on that projection. The popover's headline level is `shownMg`, the level the risk
/// was judged on, so a High risk never sits beside a level that is not high (KO.LEVELRISKCONTRA).
struct MenuBarStatus: Equatable {
    let currentMg: Double
    let bedtimeMg: Double
    let risk: RiskLevel

    init(currentMg: Double, bedtimeMg: Double, limit: Double) {
        self.currentMg = currentMg
        self.bedtimeMg = bedtimeMg
        self.risk = Self.risk(forMg: bedtimeMg, limit: limit)
    }

    static let empty = MenuBarStatus(currentMg: 0, bedtimeMg: 0, limit: CaffeineConstants.defaultBedtimeMg)

    /// The level the risk is a judgement of: the projected level at bedtime.
    var shownMg: Double { bedtimeMg }

    static func risk(forMg mg: Double, limit: Double) -> RiskLevel {
        if mg > limit * 1.5 { return .critical }
        if mg > limit { return .high }
        if mg > limit * 0.5 { return .medium }
        return .low
    }
}
