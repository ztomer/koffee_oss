import XCTest
@testable import Koffee

/// L2 (Phase 0c). The test bundle's host IS the app (`project.yml` sets `TEST_HOST` to
/// `Koffee.app`), so this suite runs inside a process whose launch already opened
/// `DatabaseManager.shared`. If that singleton opened the user's real file, every `xcodebuild test`
/// — and therefore every push, since `tools/gate.sh --full` runs them — would read and write the
/// user's own database.
///
/// The measurement behind it: a single test run once moved a live profile's `wake_time` by a day.
@MainActor
final class DatabaseIsolationTests: XCTestCase {

    /// Both directions, so the guard cannot be met by moving the app's own database too: the app's is
    /// the user's file, derived here from the Application Support directory, and a scratch store has none.
    func test_only_the_app_itself_has_a_database_file_and_it_is_the_users() {
        let live = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Koffee/koffee.sqlite")
        XCTAssertEqual(DatabaseManager.databaseURL(scratch: false)?.standardizedFileURL.path, live.standardizedFileURL.path)
        XCTAssertNil(DatabaseManager.databaseURL(scratch: true))
    }

    /// The store this process really opened, asked of the database itself: it holds the app's schema and
    /// SQLite names no file behind it. Also pins that this process is recognised as a test host, so an
    /// `xcodebuild` variable that stopped matching fails here instead of re-pointing the suite at the
    /// user's file.
    func test_the_store_of_this_test_process_works_and_has_no_file() async throws {
        XCTAssertTrue(DatabaseManager.isTestingProcess)
        XCTAssertTrue(DatabaseManager.usesScratchDatabase)
        try await DatabaseManager.shared.open()
        let (file, tables) = try await DatabaseManager.shared.queue().read { db in
            (try String.fetchOne(db, sql: "SELECT file FROM pragma_database_list WHERE name = 'main'"),
             try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM sqlite_master WHERE type = 'table'") ?? 0)
        }
        XCTAssertEqual(file, "", "the suite's store is a file on disk")
        XCTAssertGreaterThan(tables, 0, "the scratch store opened but the migrator created no tables")
    }

    /// The trace file is the app's too, at one path for the whole machine: a test's trace goes to the
    /// system log only (KO.DEBUGLOGDISK).
    func test_this_test_process_leaves_the_apps_trace_file_alone() {
        let marker = "trace from a test \(UUID().uuidString)"
        debugLog(marker)
        let trace = FileManager.default.contents(atPath: "/tmp/koffee.log") ?? Data()
        XCTAssertNil(trace.range(of: Data(marker.utf8)), "a test appended to the app's trace file")
    }

    /// No other code may keep a file at a fixed path in /tmp: such a file is shared by every copy of the
    /// app, and the tank once read and rewrote a whole log there as it drew.
    func test_the_trace_file_is_the_only_fixed_temporary_path_in_the_code() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        var files = 0
        var named: [String] = []
        for directory in ["Koffee", "LiquidContainer/Sources"] {
            let walk = try XCTUnwrap(FileManager.default.enumerator(
                at: root.appendingPathComponent(directory), includingPropertiesForKeys: nil
            ))
            for case let file as URL in walk where file.pathExtension == "swift" {
                files += 1
                let lines = try String(contentsOf: file, encoding: .utf8).components(separatedBy: .newlines)
                named += lines.filter { $0.contains("\"/tmp/") || $0.contains("\"/private/tmp/") }
                    .map { "\(file.lastPathComponent): \($0.trimmingCharacters(in: .whitespaces))" }
            }
        }
        XCTAssertGreaterThan(files, 40, "the scan did not see the sources")
        XCTAssertEqual(named.count, 1, named.joined(separator: "\n"))
        XCTAssertEqual(named.first?.hasPrefix("main.swift: let debugLogURL"), true, "\(named)")
    }
}
