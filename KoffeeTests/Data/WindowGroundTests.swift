import SwiftUI
import XCTest
@testable import Koffee

/// The window was clear, so the wallpaper stood behind the dashboard's words, and the harness drew them on a
/// ground of its own, so no picture showed it (KO.CLEARWINDOW).
@MainActor
final class WindowGroundTests: XCTestCase {

    func test_the_window_the_app_builds_is_opaque_with_the_systems_background() throws {
        let launched = try XCTUnwrap((NSApp.delegate as? AppDelegate)?.window)
        let built = KoffeeWindow.forApp()
        built.show(LoadingPlaceholderView())
        defer { built.close() }
        for window in [launched, built] {
            XCTAssertTrue(window.isOpaque)
            XCTAssertEqual(window.backgroundColor, .windowBackgroundColor)
        }
    }

    /// Every word of the window at the smallest size and of the wide dashboard, light and dark. At 08:40 the
    /// tank is full behind all of it, at noon it is low, so a card that let it through would show in one.
    func test_every_word_of_the_dashboard_stands_out_from_what_is_behind_it() throws {
        let day = RenderHarness.defaultInstant
        for (surface, time) in [(RenderHarness.Surface.smallestWindow, "08:40"), (.smallestWindow, "12:00"), (.dashboard, "15:10")] {
            for dark in [false, true] {
                let instant = try XCTUnwrap(RenderHarness.instant(from: time, on: day))
                let picture = try RenderHarness.render(surface, at: instant, dark: dark)
                // The system draws its sidebar itself, and leaves it blank here.
                let from = surface == .smallestWindow ? WindowGeometry.sidebar.usual : 0
                let words = try ReadWord.all(in: picture).filter { $0.box.minX >= from }
                try assertReadable(words, atLeast: 20, "\(surface.rawValue) at \(time), \(dark ? "dark" : "light")")
            }
        }
    }

    /// The plan's rows, each on the colour of its state.
    func test_a_row_of_the_plan_can_be_read_in_every_state() throws {
        let entry = ProtocolTimelineEntry(
            id: UUID(), scheduledTime: RenderHarness.defaultInstant, type: .beverage, title: "Brewed Coffee",
            subtitle: "95mg caffeine", explanation: "", isSuggestion: true, isLogged: false, source: .planItem("cup")
        )
        for dark in [false, true] {
            for (state, taken, skipped, selected) in [
                ("planned", false, false, false), ("taken", true, false, false),
                ("skipped", false, true, false), ("selected", false, false, true)
            ] {
                let row = TimelineEntryView(
                    entry: entry, isCompleted: taken, isSkipped: skipped, isSelected: selected,
                    onTap: {}, onApprove: {}, onSkip: {}, onDisapprove: {}, onCancel: {}
                )
                let picture = try RenderHarness.draw(row, size: NSSize(width: WindowGeometry.inspector, height: 52), dark: dark)
                try assertReadable(ReadWord.all(in: picture), atLeast: 2, "\(state), \(dark ? "dark" : "light")")
            }
        }
    }

    /// Ink makes the colours of the bedtime states equally dark, so each state has a sign of its own.
    func test_each_bedtime_state_has_its_own_sign() {
        XCTAssertEqual(
            [10.0, 25, 26, 50, 51].map { bedtimeSymbol(bedtimeMg: $0, limit: 50) },
            ["moon.fill", "moon.fill", "eye.fill", "eye.fill", "exclamationmark.triangle.fill"]
        )
    }

    /// The instrument, on words whose answer is known: grey 119 on white is 4.48 and black is 21.
    func test_the_contrast_is_read_off_the_picture() throws {
        for (white, expected) in [(CGFloat(0), 21.0), (119.0 / 255, 4.48), (0.8, 1.61)] {
            let word = Text("Caffeine").font(.system(size: 20, weight: .bold)).foregroundStyle(Color(white: white))
                .frame(width: 200, height: 60).background(.white)
            let read = try ReadWord.all(in: RenderHarness.draw(word, size: NSSize(width: 200, height: 60), dark: false))
            XCTAssertEqual(read.map(\.text), ["Caffeine"])
            XCTAssertEqual(try XCTUnwrap(read.first).contrast, expected, accuracy: 0.1)
        }
    }

    private func assertReadable(_ words: [ReadWord], atLeast: Int, _ what: String, line: UInt = #line) throws {
        let read = words.filter { $0.text.count > 2 }
        XCTAssertGreaterThanOrEqual(read.count, atLeast, "\(what): too few words were read: \(read.map(\.text))", line: line)
        for word in read where word.contrast < 4.5 {
            XCTFail("\(what): \"\(word.text)\" is at \(String(format: "%.2f", word.contrast)) to 1", line: line)
        }
    }
}
