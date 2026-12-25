import SwiftUI
import Vision
import XCTest
@testable import Koffee

/// The window shrank until its tolerance alert had no words and its hours lay over each other, whatever
/// limits main.swift set on it (KO.SMALLESTWINDOW).
@MainActor
final class SmallestWindowTests: XCTestCase {

    /// A window as the app opens it: the placeholder first, then the view that replaces it.
    private func window(then view: some View) -> KoffeeWindow {
        let window = KoffeeWindow.forApp()
        window.show(LoadingPlaceholderView())
        layOut(window)
        window.show(view)
        layOut(window)
        addTeardownBlock { @MainActor in window.close() }
        return window
    }

    private func layOut(_ window: NSWindow) {
        window.contentView?.layoutSubtreeIfNeeded()
        RunLoop.current.run(until: Date().addingTimeInterval(0.1))
        window.contentView?.layoutSubtreeIfNeeded()
    }

    private func assertHoldsItsSize(_ window: NSWindow, _ what: String, line: UInt = #line) {
        window.setFrame(NSRect(x: 0, y: 0, width: 300, height: 300), display: false)
        layOut(window)
        XCTAssertEqual(window.contentLayoutRect.size, WindowGeometry.smallest, "\(what): set to 300 by 300", line: line)
        XCTAssertEqual(window.frame.size, window.minSize, "\(what): the limit a drag stops at", line: line)
        XCTAssertGreaterThanOrEqual(window.maxSize.width, window.minSize.width, what, line: line)
        XCTAssertGreaterThanOrEqual(window.maxSize.height, window.minSize.height, what, line: line)
    }

    func test_the_window_gets_no_smaller_than_the_stated_size() throws {
        let state = try RenderHarness.Fixture.fiveDaysRunning().state
        assertHoldsItsSize(
            window(then: MainSplitView(appState: state, sharedPhysicsEngine: SharedPhysicsEngine())), "the whole app"
        )
        // What the window holds once the sidebar and the inspector are away needs far less, and changes nothing.
        assertHoldsItsSize(window(then: Text("Koffee")), "a view that needs less")
    }

    /// The window the app itself opened when it launched as this test's host.
    func test_the_window_the_app_launched_with_has_the_limit() throws {
        let launched = try XCTUnwrap((NSApp.delegate as? AppDelegate)?.window)
        XCTAssertEqual(launched.minSize.width, WindowGeometry.smallest.width)
        XCTAssertGreaterThanOrEqual(launched.minSize.height, WindowGeometry.smallest.height)
    }

    func test_the_smallest_size_is_under_the_first_one_and_fits_a_small_screen() {
        let smallest = WindowGeometry.smallest, first = WindowGeometry.atFirstStart
        XCTAssertLessThan(smallest.width, first.width)
        XCTAssertLessThan(smallest.height, first.height)
        // A 13-inch MacBook at 1280 by 800, less a Dock at the side or below, the menu bar and the toolbar.
        XCTAssertLessThanOrEqual(smallest.width, 1280 - 80)
        XCTAssertLessThanOrEqual(smallest.height, 800 - 80 - 37 - 52)
    }

    // MARK: - What it says there

    /// Everything the dashboard says at the smallest size, read back off the picture.
    func test_every_word_can_be_read_at_the_smallest_size() throws {
        let picture = try RenderHarness.render(.smallestWindow)
        let lines = try words(in: XCTUnwrap(picture.cgImage))
        // Joined by the line, so a sentence below is whole only where the picture has it on one line.
        let text = lines.joined(separator: "\n")
        for sentence in [
            "Caffeine Tolerance Alert", "You've taken caffeine 5 days in a row. Consider a", "to prevent tolerance build-up",
            "If you take the planned coffee", "Sleep limit 50mg", "Over sleep limit", "Best focus", "Current Caffeine"
        ] {
            XCTAssertTrue(text.contains(sentence), "\(sentence) is not in: \(lines)")
        }
        // Each hour alone in its own reading: two that touch are read as one. The colon may be read as another mark.
        let hours = lines.compactMap { $0.wholeMatch(of: /([0-2][0-9])[^0-9]{1,2}00/).map { String($0.1) } }
        let everyOther = ["07", "09", "11", "13", "15", "17", "19", "21", "23", "01"]
        XCTAssertTrue(everyOther.allSatisfy(hours.contains), "the axis cannot be read: \(lines)")
    }

    private func words(in image: CGImage) throws -> [String] {
        let request = VNRecognizeTextRequest()
        // Milliseconds; the accurate one loads a model first, 38 s on a new build of the app.
        request.recognitionLevel = .fast
        request.usesLanguageCorrection = false
        request.recognitionLanguages = ["en-US"]
        try VNImageRequestHandler(cgImage: image).perform([request])
        return (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }
            .map { $0.replacingOccurrences(of: "\u{2019}", with: "'") }
    }

    /// Beside the tiles at the smallest width, no sentence of the banner takes a third line.
    func test_the_banner_keeps_each_sentence_to_two_lines() {
        let width = WindowGeometry.section.width - 2 * 16 - 16 - (2 * 80 + 8)
        let alert = ToleranceAlert(
            compound: "Caffeine", daysConsecutive: 128, since: .distantPast, recommendedCyclingDays: 4,
            message: "You've taken caffeine 128 days in a row. Consider a 1-day break to prevent tolerance build-up.",
            urgency: .high
        )
        let aLine = height(of: Text("Line").font(.system(size: 11)), width: width)
        for (name, shown, sentences) in [("alert", alert, 1), ("bedtime", nil, 2)] as [(String, ToleranceAlert?, CGFloat)] {
            let banner = DashboardOracleBanner(
                toleranceAlert: shown, title: "Over bedtime limit", icon: "moon.fill", color: .red,
                subtitle: oracleLine(
                    bedtimeMg: 128, limit: 50, thresholdName: Sensitivity.medium.bedtimeThresholdName
                ),
                forecast: "Caffeine-free at 06:09 Wed 30 Dec (under 1mg)."
            )
            XCTAssertLessThanOrEqual(
                height(of: banner, width: width), height(of: banner, width: 2000) + sentences * aLine + 1, name
            )
        }
    }

    private func height(of view: some View, width: CGFloat) -> CGFloat {
        NSHostingView(rootView: view.frame(width: width)).fittingSize.height
    }

    // MARK: - The hours

    /// At any width a chart can have, the labels stand clear of each other, and no closer step would do.
    func test_the_hours_under_the_chart_never_touch() {
        let label = NSAttributedString(string: "00:00", attributes: [.font: NSFont.systemFont(ofSize: 9)]).size().width
        XCTAssertGreaterThan(HourAxis.label, label + 4)
        for hours in stride(from: 12.0, through: 30, by: 0.5) {
            for width in stride(from: CGFloat(200), through: 1600, by: 10) {
                let step = HourAxis.step(hours: hours, chartWidth: width)
                let anHour = (width - HourAxis.amounts) / hours
                XCTAssertGreaterThan(CGFloat(step) * anHour, label + 1, "\(hours) hours in \(width)")
                if let closer = HourAxis.steps.last(where: { $0 < step }) {
                    XCTAssertLessThan(CGFloat(closer) * anHour, HourAxis.label, "\(hours) hours in \(width) every \(step)")
                }
            }
        }
        XCTAssertEqual(HourAxis.step(hours: 20, chartWidth: 900), 2)
        XCTAssertEqual(HourAxis.step(hours: 20, chartWidth: 280), 3)
        XCTAssertEqual(HourAxis.step(hours: 20, chartWidth: 200), 4)
        XCTAssertEqual(HourAxis.step(hours: 20, chartWidth: 150), 6)
    }
}
