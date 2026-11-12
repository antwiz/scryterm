import Foundation
import Testing

@testable import TTYApp

struct RowWaveTests {
    @Test func theWavesCrestsReachTheChangesExtentAndNoFurther() {
        let rect = CGRect(x: 10, y: 0, width: 200, height: 20)
        let wave = RowWave(rect: rect, fill: 0.25, time: 0)
        let extent = rect.minX + rect.width * 0.5
        let reach = (0..<200).map { step -> Int in
            let time = Double(step) * 0.05
            return (0..<wave.rows).map { wave.blocks(row: $0, at: time) }.max()!
        }
        #expect(wave.rows == 10)
        #expect(abs(wave.base + CGFloat(RowWave.reach) * RowWave.pixel - extent) <= 1)
        #expect(reach.allSatisfy { $0 >= 1 && $0 <= RowWave.reach + 1 })
        // It moves: the edge is not the same shape from moment to moment.
        let shapes = Set(
            (0..<20).map { step in
                (0..<wave.rows).map { wave.blocks(row: $0, at: Double(step) * 0.1) }
            })
        #expect(shapes.count > 10)
    }

    @Test func sparksAreTheSameForTheSameMomentAndStayNearTheirRow() {
        let rect = CGRect(x: 0, y: 40, width: 240, height: 20)
        let wave = RowWave(rect: rect, fill: 0.6, time: 1234.5)
        let once = Spark.live(seed: "Sources/Render/Canvas.swift", wave: wave)
        let again = Spark.live(seed: "Sources/Render/Canvas.swift", wave: wave)
        let other = Spark.live(seed: "Sources/CLI/Options.swift", wave: wave)
        #expect(!once.isEmpty)
        #expect(once.map(\.origin) == again.map(\.origin))
        #expect(once.map(\.origin) != other.map(\.origin))
        for spark in once {
            #expect(spark.origin.x >= wave.base)
            #expect(spark.origin.y >= rect.minY - 3 && spark.origin.y + spark.size <= rect.maxY + 3)
            #expect(spark.alpha > 0 && spark.alpha <= 1)
        }
    }
}
