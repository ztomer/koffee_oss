import XCTest
@testable import LiquidContainer

/// The tank's liquid: how its layers stack and how its surface moves.
@MainActor
final class LiquidSurfaceTests: XCTestCase {
    /// The surface across a 400-point tank, sampled at eleven points.
    private func surface(_ engine: LiquidPhysicsEngine, layer: Int = 0) -> [CGFloat] {
        stride(from: 0, through: 400, by: 40).map { engine.layerSurfaceHeight(x: $0, width: 400, layerIndex: layer) }
    }

    private func spread(_ heights: [CGFloat]) -> CGFloat { heights.max()! - heights.min()! }

    private func run(_ engine: LiquidPhysicsEngine, steps: Int) {
        for _ in 0..<steps { engine.step(deltaTime: 0.016) }
    }

    /// The arithmetic the view draws with: no gap and no overlap, from the surface to the bottom of the tank.
    func test_the_layers_of_every_drink_fill_the_liquid_from_its_surface_to_the_bottom() {
        let drinks: [LiquidLayerConfiguration] = [.espresso, .dripCoffee, .latte, .coldBrew, .americano]
        for drink in drinks {
            for fill in [0.05, 0.3, 0.5, 0.95] as [CGFloat] {
                let liquidHeight = 600 * fill, surfaceY = 600 - liquidHeight
                let bands = drink.bands(surfaceY: surfaceY, liquidHeight: liquidHeight)
                XCTAssertEqual(bands.count, drink.layers.count)
                XCTAssertEqual(bands.first?.topY, surfaceY)
                XCTAssertEqual(bands.last?.bottomY ?? 0, 600, accuracy: 0.001)
                XCTAssertEqual(bands.dropFirst().map(\.topY), bands.dropLast().map(\.bottomY))
                for (band, layer) in zip(bands, drink.layers) {
                    XCTAssertGreaterThan(band.bottomY, band.topY, "\(layer.name) has no height at \(fill)")
                }
            }
        }
    }

    func test_the_surface_tilts_when_the_tank_is_pushed_and_stays_near_its_level() {
        let engine = LiquidPhysicsEngine(waveCount: 3)
        run(engine, steps: 20)
        let still = spread(surface(engine))
        engine.containerAccelX = 5
        run(engine, steps: 10)
        let pushed = surface(engine)
        XCTAssertGreaterThan(spread(pushed), still + 5)
        XCTAssertTrue(pushed.allSatisfy { abs($0) < 30 + spread(pushed) }, "the surface left its level: \(pushed)")
        XCTAssertLessThan(pushed.min()!, 0, "no side of a tilted surface falls")
        XCTAssertGreaterThan(pushed.max()!, 0, "no side of a tilted surface rises")
    }

    /// How far the surface is from a straight line, at its sharpest bend.
    private func bend(_ heights: [CGFloat]) -> CGFloat {
        heights.indices.dropFirst().dropLast().map { abs(heights[$0 - 1] - 2 * heights[$0] + heights[$0 + 1]) }.max()!
    }

    /// A slosh is waves, not only a tilt: it bends the surface well past its resting ripple.
    func test_a_slosh_bends_the_surface_and_advances_the_simulation_clock() {
        let engine = LiquidPhysicsEngine(waveCount: 3), resting = LiquidPhysicsEngine(waveCount: 3)
        let before = engine.internalTime
        engine.addSloshImpulse()
        run(engine, steps: 10)
        run(resting, steps: 10)
        XCTAssertEqual(engine.internalTime - before, 0.16, accuracy: 0.001)
        XCTAssertGreaterThan(bend(surface(engine)), 3 * bend(surface(resting)), "\(surface(engine)) against \(surface(resting))")
    }

    func test_each_layer_keeps_its_own_damping_and_delay() {
        let engine = LiquidPhysicsEngine(waveCount: 3)
        engine.configureLayers(count: 3, dampingFactors: [0.97, 0.88, 0.78], phaseDelays: [0.0, 0.15, 0.40])
        XCTAssertEqual(engine.layerStates.map(\.waveDamping), [0.97, 0.88, 0.78])
        XCTAssertEqual(engine.layerStates.map(\.phaseDelay), [0.0, 0.15, 0.40])
    }
}
