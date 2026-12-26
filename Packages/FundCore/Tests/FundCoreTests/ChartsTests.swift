import XCTest
@testable import FundCore

final class ChartsTests: XCTestCase {
    private func premiums(_ values: [Double?]) -> [PremiumPoint] {
        zip(Fixture.days(from: "2026-01-01", count: values.count), values).map {
            PremiumPoint(date: $0, premium: $1, closePrice: nil, nav: nil, iopv: nil)
        }
    }

    private func trend(_ values: [Double]) -> [TrendPoint] {
        zip(Fixture.days(from: "2026-01-01", count: values.count), values).map {
            TrendPoint(date: $0, median: $1, sample: 1)
        }
    }

    func testTrendPositiveOnly() throws {
        let chart = try XCTUnwrap(TrendChart(points: trend([1, 2, 4]).reversed()))
        XCTAssertFalse(chart.isCentered)
        XCTAssertEqual(chart.bars.map(\.height), [0.25, 0.48, 0.94])
        XCTAssertEqual(chart.currentText, "+4.00%")
        XCTAssertEqual(chart.rangeText, "近60日 1.0% ~ 4.0%")
        XCTAssertEqual(chart.bars.map(\.isLast), [false, false, true])
    }

    func testTrendWithNegativesAndLimit() throws {
        let chart = try XCTUnwrap(TrendChart(points: trend(Array(repeating: 9, count: 30) + Array(repeating: -0.5, count: 60))))
        XCTAssertEqual(chart.bars.count, 60)
        XCTAssertTrue(chart.isCentered)
        XCTAssertEqual(chart.bars[0].height, 0.25)
        XCTAssertFalse(chart.bars[0].isUp)
        XCTAssertEqual(chart.currentTone, .down)
        XCTAssertNil(TrendChart(points: []))
    }

    func testPremiumChartRejectsOverflowBeforeRendering() throws {
        for values: [Double?] in [[-1e308, 1e308], [-8e307, 8e307], [.greatestFiniteMagnitude],
                                  [1e308, 1e308], [.nan, .infinity]] {
            XCTAssertNil(PremiumChart(points: premiums(values)))
        }
        let chart = try XCTUnwrap(PremiumChart(points: premiums([.nan, 1.5, -.infinity])))
        XCTAssertEqual(chart.bars.count, 1)
        XCTAssertTrue(chart.axis.min.isFinite && chart.axis.max.isFinite)
        XCTAssertLessThan(chart.axis.min, chart.axis.max)
    }

    func testPremiumChartMixed() throws {
        let chart = try XCTUnwrap(PremiumChart(points: premiums([nil, -1, 3, 0])))
        XCTAssertEqual(chart.bars.map(\.value), [-1, 3, 0])
        XCTAssertEqual(chart.axis.max, 3.48, accuracy: 1e-9)
        XCTAssertEqual(chart.axis.min, -1.48, accuracy: 1e-9)
        XCTAssertEqual([chart.axis.maxText, chart.axis.midText, chart.axis.minText], ["3.48%", "1.00%", "-1.48%"])
        XCTAssertEqual([chart.axis.startDate, chart.axis.midDate, chart.axis.endDate], ["01/02", "01/03", "01/04"])
        XCTAssertEqual(chart.latestText, "+0.00%")
        XCTAssertEqual(chart.averageText, "+0.67%")
        XCTAssertEqual(chart.rangeText, "-1.00% ~ 3.00%")
        XCTAssertGreaterThan(chart.bars[2].drawnValue, 0, "0 值保留最低可见高度")
    }

    func testPremiumChartOneSidedAxisAndLimit() throws {
        let positive = try XCTUnwrap(PremiumChart(points: premiums((1...100).map(Double.init))))
        XCTAssertEqual(positive.bars.count, 90)
        XCTAssertEqual(positive.bars.first?.value, 11)
        XCTAssertEqual(positive.axis.min, 0)
        XCTAssertEqual(positive.axis.max, 112, accuracy: 1e-9)
        let negative = try XCTUnwrap(PremiumChart(points: premiums([-1, -2])))
        XCTAssertEqual(negative.axis.max, 0)
        XCTAssertEqual(negative.axis.min, -2.24, accuracy: 1e-9)
        let zero = try XCTUnwrap(PremiumChart(points: premiums([0, 0])))
        XCTAssertGreaterThan(zero.axis.max, zero.axis.min)
        XCTAssertNil(PremiumChart(points: premiums([nil, nil])))
    }

    func testPriceChart() throws {
        let klines = Fixture.days(from: "2026-01-01", count: 70).enumerated().map { index, date in
            let close = 1 + Double(index) / 100
            return Kline(date: date, open: close - 0.01, close: close, high: close + 0.02, low: close - 0.02, volume: 1)
        }
        let invalid = Kline(date: "2026-12-31", open: 0, close: 0, high: 0, low: 0, volume: 0)
        let chart = try XCTUnwrap(PriceChart(klines: (klines + [invalid]).reversed()))
        XCTAssertEqual(chart.candles.count, 60)
        XCTAssertTrue(chart.candles.allSatisfy(\.isUp))
        XCTAssertEqual(chart.latestText, "1.690")
        XCTAssertEqual(chart.latestTone, .up)
        XCTAssertEqual(chart.rangeText, "1.080 ~ 1.710")
        XCTAssertEqual(chart.ma5Text, "1.670")
        XCTAssertEqual(chart.ma10Text, "1.645")
        XCTAssertEqual(chart.ma20Text, "1.595")
        XCTAssertEqual(chart.axis.max, 1.71 + 0.63 * 0.06, accuracy: 1e-9)
    }

    func testPriceChartRejectsInvalidOHLCAndUnsafeAxes() throws {
        func row(_ open: Double, _ close: Double, _ high: Double, _ low: Double) -> Kline {
            Kline(date: "2026-01-05", open: open, close: close, high: high, low: low, volume: 1)
        }
        let invalid = [row(2, 2, 1, 3), row(4, 2, 3, 1), row(2, 0.5, 3, 1),
                       row(.nan, 2, 3, 1), row(2, 2, .infinity, 1), row(2, 2, 3, 0)]
        for item in invalid { XCTAssertNil(PriceChart(klines: [item])) }
        XCTAssertNil(PriceChart(klines: [row(2, 2, .greatestFiniteMagnitude, 1)]))
        let chart = try XCTUnwrap(PriceChart(klines: invalid + [row(2, 2, 2, 2)]))
        XCTAssertEqual(chart.candles.count, 1)
        XCTAssertTrue(chart.axis.min.isFinite && chart.axis.max.isFinite)
        XCTAssertLessThan(chart.axis.min, chart.axis.max)
        XCTAssertLessThan(chart.candles[0].bodyLow, chart.candles[0].bodyHigh, "十字星保留最小实体")
    }

    func testPriceChartShortAndDamagedData() throws {
        let chart = try XCTUnwrap(PriceChart(klines: [
            Kline(date: "2026-01-05", open: 2, close: 1.9, high: 2.1, low: 1.8, volume: 1),
            Kline(date: "2026-01-06", open: 0, close: 1.9, high: 0, low: 0, volume: 1),
        ]))
        XCTAssertFalse(chart.candles[0].isUp)
        XCTAssertEqual(chart.candles.count, 1)
        XCTAssertEqual(chart.asOfDate, "2026-01-05")
        XCTAssertEqual(chart.latestTone, .flat)
        XCTAssertEqual(chart.ma5Text, "--")
        XCTAssertNil(PriceChart(klines: []))
    }
}
