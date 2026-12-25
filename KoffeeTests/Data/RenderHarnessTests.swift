import XCTest
import LiquidContainer
@testable import Koffee

/// G4 (Phase 0c). The harness exists so a visual change can be seen at native pixels without
/// launching the app over the user's live data — which is exactly how the launch path's data loss
/// (L1) was found. These are its own gates: a surface it cannot draw, a render that is not
/// reproducible, and a picture with nothing in it all fail here, rather than being discovered later
/// as a bad screenshot.
@MainActor
final class RenderHarnessTests: XCTestCase {

    /// The size a surface is drawn at, from the harness; the smallest window has the toolbar on top.
    private func nativePixels(of surface: RenderHarness.Surface) -> (wide: Int, high: Int) {
        guard surface == .smallestWindow else { return (2000, 1440) }
        return (Int(WindowGeometry.smallest.width) * 2, Int(WindowGeometry.smallest.height + 52) * 2)
    }

    /// Each surface's first picture at the default instant, drawn once for the whole class: a render takes
    /// most of a second, and every check below that is about one picture reads this one.
    private static var firstPictures: [RenderHarness.Surface: Data] = [:]

    private func firstPicture(of surface: RenderHarness.Surface) throws -> Data {
        if let drawn = Self.firstPictures[surface] { return drawn }
        let drawn = try png(of: surface, at: RenderHarness.defaultInstant)
        Self.firstPictures[surface] = drawn
        return drawn
    }

    /// The second render sees the same process the first did.
    ///
    /// When two renders differ, the failure says *where*: a picture that varies only in the clock's
    /// own readout is a different problem from one that varies all over, and the region is what
    /// tells them apart.
    func test_two_renders_of_a_surface_are_the_same_bytes() throws {
        for surface in RenderHarness.Surface.allCases {
            let first = try firstPicture(of: surface)
            let second = try png(of: surface, at: RenderHarness.defaultInstant)
            XCTAssertEqual(
                first, second,
                "\(surface.rawValue) is not reproducible: \(difference(between: first, and: second))"
            )
        }
    }

    /// The region two renders disagree in, for the failure message above.
    private func difference(between first: Data, and second: Data) -> String {
        guard
            let before = NSBitmapImageRep(data: first).flatMap(Pixels.init),
            let after = NSBitmapImageRep(data: second).flatMap(Pixels.init)
        else { return "one of them is not a PNG" }
        guard before.wide == after.wide, before.high == after.high else { return "they differ in size" }

        let changed = before.rgba.indices.filter { before.rgba[$0] != after.rgba[$0] }
        guard !changed.isEmpty else { return "every pixel agrees, so only the PNG encoding differs" }
        let columns = changed.map { $0 % before.wide }, rows = changed.map { $0 / before.wide }
        return "\(changed.count) px of \(before.wide)×\(before.high) differ, "
            + "within x \(columns.min()!)–\(columns.max()!), y \(rows.min()!)–\(rows.max()!)"
    }

    /// Native pixels, not points: the whole point of the screenshot is to see what the user sees on
    /// the display they have. And something in them: a file that exists but is one flat colour would
    /// satisfy a "did a PNG appear" check while showing the reader nothing.
    func test_every_surface_in_the_catalog_draws_a_picture_at_native_pixels() throws {
        for surface in RenderHarness.Surface.allCases {
            let picture = try XCTUnwrap(
                NSBitmapImageRep(data: try firstPicture(of: surface)).flatMap(Pixels.init),
                "\(surface.rawValue) did not produce a PNG"
            )
            XCTAssertEqual(picture.wide, nativePixels(of: surface).wide, "\(surface.rawValue) is not at 2x")
            XCTAssertEqual(picture.high, nativePixels(of: surface).high, "\(surface.rawValue) is not at 2x")
            XCTAssertGreaterThanOrEqual(Set(picture.rgba).count, 20, "\(surface.rawValue) rendered as a flat image")
        }
    }

    /// The instrument above, on pictures whose answer is known: a width that is not a multiple of the
    /// bitmap's row alignment must not read its padding as colours.
    func test_a_flat_image_reads_as_one_colour_and_one_changed_pixel_as_two() throws {
        let image = try XCTUnwrap(NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: 13, pixelsHigh: 5, bitsPerSample: 8, samplesPerPixel: 4,
            hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 64, bitsPerPixel: 32
        ))
        for x in 0..<13 { for y in 0..<5 { image.setColor(NSColor(deviceRed: 1, green: 0.5, blue: 0, alpha: 1), atX: x, y: y) } }
        let flat = try XCTUnwrap(Pixels(image))
        XCTAssertEqual(flat.rgba.count, 65)
        XCTAssertEqual(Set(flat.rgba).count, 1)
        let before = try XCTUnwrap(image.representation(using: .png, properties: [:]))
        image.setColor(NSColor(deviceRed: 0, green: 0, blue: 1, alpha: 1), atX: 12, y: 3)
        XCTAssertEqual(Set(try XCTUnwrap(Pixels(image)).rgba).count, 2)
        let after = try XCTUnwrap(image.representation(using: .png, properties: [:]))
        XCTAssertEqual(difference(between: before, and: after), "1 px of 13×5 differ, within x 12–12, y 3–3")
    }

    /// The script contract: a name outside the catalog is refused, so a typo in a command line is a
    /// non-zero exit rather than a picture of something else. No name at all is the app's own path.
    func test_the_catalog_refuses_a_surface_it_cannot_draw() {
        XCTAssertEqual(RenderHarness.run(surface: "not-a-surface"), 1)
        XCTAssertEqual(RenderHarness.run(surface: nil), 0)
    }

    // MARK: - The clock

    /// The same two halves as the bubble seed, for the clock: a pinned instant reproduces the picture,
    /// and a different one does not — without the second half the first would pass just as well if the
    /// render ignored the pin and drew the wall clock.
    ///
    /// The two instants straddle the dashboard fixture's own dose, which it logs eight hours after its
    /// 07:00 wake: at 12:00 that 200mg is still ahead of the clock, at 16:00 it is in the tank.
    func test_the_pinned_clock_is_what_decides_the_picture() throws {
        let day = RenderHarness.defaultInstant
        let ahead = try XCTUnwrap(RenderHarness.instant(from: "12:00", on: day))
        let behind = try XCTUnwrap(RenderHarness.instant(from: "16:00", on: day))

        XCTAssertNotEqual(
            try png(of: .dashboard, at: ahead), try png(of: .dashboard, at: behind),
            "the render ignored the pinned clock: 12:00 and 16:00 drew the same picture"
        )
        // And drawing at another instant leaves nothing behind for the next picture.
        let first = try firstPicture(of: .dashboard)
        let again = try png(of: .dashboard, at: day)
        XCTAssertEqual(
            first, again, "a pinned instant is not reproducible: \(difference(between: first, and: again))"
        )
    }

    /// The script contract for the other variable: a time that is not a time is refused rather than
    /// quietly becoming noon, so `KOFFEE_RENDER_AT=16h` cannot pass as an evening screenshot.
    func test_a_render_at_that_is_not_a_time_is_refused() {
        let day = DateHelper.calendar.startOfDay(for: RenderHarness.defaultInstant)

        XCTAssertNil(RenderHarness.instant(from: "25:00", on: day))
        XCTAssertNil(RenderHarness.instant(from: "12", on: day))
        XCTAssertNil(RenderHarness.instant(from: "noon", on: day))
        XCTAssertNil(RenderHarness.instant(from: "16:70", on: day))
        XCTAssertEqual(
            RenderHarness.instant(from: "16:30", on: day),
            day.addingTimeInterval(16 * 3600 + 30 * 60)
        )

        guard case .failure = RenderHarness.resolveInstant("sixteen") else {
            return XCTFail("a bad KOFFEE_RENDER_AT resolved instead of failing")
        }
        guard case .success(let defaulted) = RenderHarness.resolveInstant(nil) else {
            return XCTFail("no KOFFEE_RENDER_AT should resolve to the default instant")
        }
        XCTAssertEqual(defaulted, RenderHarness.defaultInstant)
    }

    // MARK: - The bubble layout

    /// The dashboard's bubbles are the one thing in a render that comes from the system's entropy, so
    /// the seed is what makes them the same picture twice. These are the two halves of that claim: the
    /// same seed reproduces the layout, and a different seed does not — without the second half, the
    /// first would pass just as well if the generator ignored the generator it was handed.
    func test_a_seeded_bubble_layout_is_the_same_layout_twice() {
        let first = dashboardBubbles(count: 30, seed: RenderHarness.bubbleSeed)
        let second = dashboardBubbles(count: 30, seed: RenderHarness.bubbleSeed)

        XCTAssertEqual(fingerprint(first), fingerprint(second))
    }

    func test_the_seed_is_what_decides_the_layout() {
        let seeded = dashboardBubbles(count: 30, seed: RenderHarness.bubbleSeed)
        let other = dashboardBubbles(count: 30, seed: RenderHarness.bubbleSeed &+ 1)

        XCTAssertNotEqual(fingerprint(seeded), fingerprint(other))
    }

    /// No seed is the app's own path, which still draws from the system — the same count, in range.
    func test_without_a_seed_the_layout_is_drawn_from_the_system() {
        let bubbles = dashboardBubbles(count: 30, seed: nil)

        XCTAssertEqual(bubbles.count, 30)
        XCTAssertTrue(bubbles.allSatisfy { $0.x >= 20 && $0.baseY >= 20 && $0.size >= 4 })
    }

    private func fingerprint(_ bubbles: [BubbleState]) -> [String] {
        bubbles.map { "\($0.x)|\($0.baseY)|\($0.size)" }
    }

    // MARK: - Helpers

    private func png(of surface: RenderHarness.Surface, at instant: Date) throws -> Data {
        let representation = try RenderHarness.render(surface, at: instant)
        return try XCTUnwrap(representation.representation(using: .png, properties: [:]))
    }

    /// Every pixel of a picture as one number each, read by one draw into a buffer of known layout.
    private struct Pixels {
        let wide: Int, high: Int
        let rgba: [UInt32]

        init?(_ representation: NSBitmapImageRep) {
            guard let image = representation.cgImage, let space = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
            let wide = image.width, high = image.height
            var pixels = [UInt32](repeating: 0, count: wide * high)
            let drawn = pixels.withUnsafeMutableBytes { buffer -> Bool in
                guard let context = CGContext(
                    data: buffer.baseAddress, width: wide, height: high, bitsPerComponent: 8, bytesPerRow: wide * 4,
                    space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
                ) else { return false }
                context.draw(image, in: CGRect(x: 0, y: 0, width: wide, height: high))
                return true
            }
            guard drawn else { return nil }
            (self.wide, self.high, rgba) = (wide, high, pixels)
        }
    }
}
