import XCTest
@testable import Koffee
import GRDB
import Combine
import SwiftUI

@MainActor
final class QueryServiceTests: XCTestCase {

    var db: DatabaseQueue!
    var doseRepo: DoseRepository!
    var queryService: QueryService!

    override func setUp() async throws {
        db = try DatabaseQueue()
        try DatabaseManager.makeMigrator().migrate(db)
        doseRepo = DoseRepository(db: db)
        queryService = QueryService(doseRepo: doseRepo)
    }

    func testSummaryForToday() throws {
        try doseRepo.add(timestamp: Date(), caffeineMg: 95.0, beverageName: "Coffee")
        try doseRepo.add(timestamp: Date(), caffeineMg: 50.0, beverageName: "Tea")

        let summary = queryService.summaryForDate(Date())
        XCTAssertEqual(summary.doseCount, 2)
        XCTAssertEqual(summary.totalCaffeineMg, 145.0)
    }

    override func tearDown() {
        DateHelper.pinnedNow = nil
        super.tearDown()
    }

    /// Today at `hour:minute` on the calendar the repository filters days by.
    private func today(_ hour: Int, _ minute: Int) -> Date {
        Calendar.current.date(bySettingHour: hour, minute: minute, second: 0, of: Date())!
    }

    /// Two doses an hour apart sum along the day's curve, whenever in the day the curve is read. The
    /// clock is pinned at noon and at 23:30 (KO.TESTSRED): the suite ran red every evening after 23:00
    /// because the second dose went in at "now + 1 h", which is tomorrow by then.
    func testCaffeineCurve() throws {
        try assertCaffeineCurve(readAt: today(12, 0))
    }

    func testCaffeineCurve_readLateInTheEvening() throws {
        try assertCaffeineCurve(readAt: today(23, 30))
    }

    private func assertCaffeineCurve(readAt instant: Date, line: UInt = #line) throws {
        DateHelper.pinnedNow = instant
        // The doses sit at fixed hours of the pinned day, never at an offset from the instant: "now + 1 h"
        // leaves the day for the last hour of every evening.
        let morning = Calendar.current.date(bySettingHour: 9, minute: 0, second: 0, of: DateHelper.now)!
        try doseRepo.add(timestamp: morning, caffeineMg: 95.0, beverageName: "Coffee")
        try doseRepo.add(timestamp: morning.addingTimeInterval(3600), caffeineMg: 50.0, beverageName: "Tea")

        let curve = queryService.caffeineCurveForDay(DateHelper.now)
        XCTAssertEqual(curve.count, 2, line: line)
        guard curve.count == 2 else { return }
        XCTAssertEqual(curve[0].cumulativeMg, 95.0, line: line)
        XCTAssertEqual(curve[1].cumulativeMg, 145.0, line: line)
    }

    func testSummaryForEmptyDay() {
        let summary = queryService.summaryForDate(Date())
        XCTAssertEqual(summary.totalCaffeineMg, 0)
        XCTAssertEqual(summary.doseCount, 0)
    }

    func testSummaryForYesterday() throws {
        let yesterday = Calendar.current.date(byAdding: .day, value: -1, to: Date())!
        try db.write { db in
            try DoseModel(timestamp: yesterday, caffeineMg: 200.0, beverageName: "Espresso").insert(db)
        }

        let summary = queryService.summaryForDate(yesterday)
        XCTAssertEqual(summary.totalCaffeineMg, 200.0)
        XCTAssertEqual(summary.doseCount, 1)

        let todaySummary = queryService.summaryForDate(Date())
        XCTAssertEqual(todaySummary.totalCaffeineMg, 0)
    }
}
