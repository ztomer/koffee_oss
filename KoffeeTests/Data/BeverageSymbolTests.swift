import XCTest
import AppKit
@testable import Koffee

/// The picture beside each drink.
@MainActor
final class BeverageSymbolTests: XCTestCase {
    func testBeverageSymbolNameMapsByCategory() {
        func symbol(for category: String) -> String {
            BeverageModel(name: "X", caffeineMg: 10, category: category, icon: category).symbolName
        }
        XCTAssertEqual(symbol(for: "Coffee"), "cup.and.saucer.fill")
        XCTAssertEqual(symbol(for: "Tea"), "leaf.fill")
        XCTAssertEqual(symbol(for: "Energy"), "bolt.fill")
        XCTAssertEqual(symbol(for: "Other"), "mug.fill")
        XCTAssertEqual(symbol(for: "coffee"), "cup.and.saucer.fill", "Mapping is case-insensitive")
    }

    func testBeverageSymbolsExistInSFSymbols() {
        // Guards against mapping to a symbol name that renders as blank.
        let categories = ["Coffee", "Tea", "Energy", "Other", "Weird"]
        for category in categories {
            let name = BeverageModel(name: "X", caffeineMg: 10, category: category, icon: category).symbolName
            XCTAssertNotNil(NSImage(systemSymbolName: name, accessibilityDescription: nil), "\(name) must resolve in SF Symbols")
        }
    }
}
