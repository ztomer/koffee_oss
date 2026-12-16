import XCTest
@testable import Koffee

/// KO.RENDERSTDOUT. A render is a command a script runs (`tools/capture_ui.sh`), and its only
/// product is the PNG. It used to narrate the app's own trace on the console as it drew -
/// `caffeineAtBedtime = ...`, `planRepo.$items received: ...`, about forty lines a surface - so a
/// capture log was mostly the app talking to itself and a real refusal was hard to find in it.
///
/// The test runs the real executable the way the capture script does, as its own process, because
/// the console is a property of the process: an in-process check would be reading the test runner's
/// streams, which Xcode decorates. The environment is built from nothing, so neither the test
/// injection nor Xcode's activity mirroring (which copies unified logging onto stderr) reaches it.
final class RenderConsoleTests: XCTestCase {

    private struct Console {
        let status: Int32
        let stdout: String
        let stderr: String
    }

    private func render(_ surface: String) async throws -> Console {
        let app = try XCTUnwrap(Bundle.main.executableURL, "the test host has no executable")
        let process = Process()
        process.executableURL = app
        process.environment = [
            "KOFFEE_RENDER": surface,
            // The PNG is the subject of the other harness tests, not this one: nothing reaches disk.
            "KOFFEE_RENDER_OUT": "/dev/null",
            "HOME": NSHomeDirectory(),
            "PATH": "/usr/bin:/bin",
            // Under the gate's `-enableCodeCoverage YES` the child is instrumented and, at exit,
            // writes `default.profraw` into its working directory - `/`, read-only - and says so on
            // stderr. Its counters are not this test's subject: /dev/null takes them, writes nothing.
            "LLVM_PROFILE_FILE": "/dev/null"
        ]
        process.standardInput = FileHandle.nullDevice
        let out = Pipe()
        let err = Pipe()
        process.standardOutput = out
        process.standardError = err
        try process.run()

        // Drained while the child runs, so a chatty render cannot fill a pipe and stall itself:
        // stderr on a detached task that hands its bytes back as a value (no shared mutable capture),
        // stdout here. Each read ends when the child closes its end, at exit.
        let errHandle = err.fileHandleForReading
        let errRead = Task.detached { errHandle.readDataToEndOfFile() }
        let outData = out.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        let errData = await errRead.value

        return Console(
            status: process.terminationStatus,
            stdout: String(bytes: outData, encoding: .utf8) ?? "<not UTF-8: \(outData.count) bytes>",
            stderr: String(bytes: errData, encoding: .utf8) ?? "<not UTF-8: \(errData.count) bytes>"
        )
    }

    /// The item's line: a render that succeeds says nothing, on either stream, and leaves the trace file
    /// the user's own app keeps alone (KO.DEBUGLOGDISK).
    func test_a_render_writes_nothing_to_the_console_or_the_trace_file() async throws {
        let before = try? FileManager.default.attributesOfItem(atPath: "/tmp/koffee.log")[.size] as? Int
        for surface in RenderHarness.Surface.allCases {
            let console = try await render(surface.rawValue)
            XCTAssertEqual(console.status, 0, "\(surface.rawValue) did not render: \(console.stderr)")
            XCTAssertEqual(console.stdout, "", "\(surface.rawValue) wrote to stdout")
            XCTAssertEqual(console.stderr, "", "\(surface.rawValue) wrote to stderr")
        }
        // Read past the old end, and for a render's own line: a live Koffee may be writing there too.
        let trace = FileManager.default.contents(atPath: "/tmp/koffee.log") ?? Data()
        let added = String(bytes: trace.dropFirst(before ?? 0), encoding: .utf8) ?? ""
        XCTAssertFalse(added.contains("koffee-render: wrote"), "a render appended to the app's trace file")
    }

    /// The other half, which is also what proves the instrument can see a stream at all: a render
    /// that cannot be answered still says why, on stderr, and exits non-zero.
    func test_a_refused_render_still_says_why() async throws {
        let console = try await render("not-a-surface")
        XCTAssertEqual(console.status, 1)
        XCTAssertEqual(console.stdout, "")
        XCTAssertTrue(console.stderr.contains("no surface named 'not-a-surface'"), console.stderr)
    }
}
