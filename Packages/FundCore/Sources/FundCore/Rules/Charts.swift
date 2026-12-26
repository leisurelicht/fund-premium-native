import Foundation

/// 坐标轴上的最大 / 中间 / 最小刻度与起 / 中 / 末日期。
public struct ChartAxis: Equatable, Sendable {
    public let max: Double
    public let min: Double
    public let maxText: String
    public let midText: String
    public let minText: String
    public let startDate: String
    public let midDate: String
    public let endDate: String

    public var mid: Double { (max + min) / 2 }

    init(min: Double, max: Double, dates: [String], format: (Double) -> String) {
        self.min = min
        self.max = max
        maxText = format(max)
        midText = format((max + min) / 2)
        minText = format(min)
        startDate = FundFormat.shortDate(dates.first ?? "")
        midDate = FundFormat.shortDate(dates.isEmpty ? "" : dates[dates.count / 2])
        endDate = FundFormat.shortDate(dates.last ?? "")
    }
}

/// 列表页「溢价中位数」迷你趋势图：最近 60 个有效点。
public struct TrendChart: Equatable, Sendable {
    public struct Bar: Equatable, Identifiable, Sendable {
        public let id: Int
        public let isUp: Bool
        /// 占绘图区高度的比例（0...1）。
        public let height: Double
        public let isLast: Bool
    }

    public static let emptyRangeText = "近60日 -- ~ --"

    public let bars: [Bar]
    /// 含负值时零轴居中，否则从底部起算。
    public let isCentered: Bool
    public let currentText: String
    public let currentTone: ChangeTone
    public let rangeText: String

    /// 没有有效点时返回 nil，界面显示占位。
    public init?(points: [TrendPoint]) {
        let values = points.sorted { $0.date < $1.date }.suffix(60).map(\.median)
        guard let last = values.last, let low = values.min(), let high = values.max() else { return nil }

        let centered = low < 0
        let maxAbs = Swift.max(1, values.map(abs).max() ?? 1)
        let scale = centered ? 46.0 : 92.0
        bars = values.enumerated().map { index, value in
            Bar(
                id: index,
                isUp: value >= 0,
                height: Swift.max(3, abs(value) / maxAbs * scale + 2) / 100,
                isLast: index == values.count - 1
            )
        }
        isCentered = centered
        currentText = FundFormat.percent(last)
        currentTone = ChangeTone(last)
        rangeText = "近60日 \(FundFormat.plainPercent(low, digits: 1)) ~ \(FundFormat.plainPercent(high, digits: 1))"
    }
}

/// 详情页「溢折率走势」：最近 90 个有效点。
public struct PremiumChart: Equatable, Sendable {
    public struct Bar: Equatable, Identifiable, Sendable {
        public let id: Int
        public let date: String
        public let value: Double
        /// 绘制用的值：极小值保留最低可见高度。
        public let drawnValue: Double
        public let isLast: Bool
        public var isUp: Bool { value >= 0 }
    }

    public let bars: [Bar]
    public let asOfDate: String
    public let axis: ChartAxis
    public let latestText: String
    public let latestTone: ChangeTone
    public let averageText: String
    public let rangeText: String

    public init?(points: [PremiumPoint], now: Date = Date()) {
        let today = ShanghaiTime.day(now)
        let recent = points
            .compactMap { point -> (date: String, value: Double)? in
                guard let value = point.premium, value.isFinite,
                      point.date <= today, ShanghaiTime.snapshotDay(point.date) != nil else { return nil }
                return (point.date, value)
            }
            .sorted { $0.date < $1.date }
            .suffix(90)
        guard let end = recent.last else { return nil }
        asOfDate = end.date
        let values = recent.map(\.value)
        guard let last = values.last, let low = values.min(), let high = values.max() else { return nil }

        var axisMin = 0.0
        var axisMax = 0.0
        if low >= 0 {
            axisMax = high * 1.12
        } else if high <= 0 {
            axisMin = low * 1.12
        } else {
            let padding = (high - low) * 0.12
            axisMin = low - padding
            axisMax = high + padding
        }
        if axisMax - axisMin < 0.01 { axisMax = axisMin + 0.01 }

        // 有限的高低点在计算跨度、留白或合计时仍可能溢出。
        let span = axisMax - axisMin
        let sum = values.reduce(0, +)
        guard axisMin.isFinite, axisMax.isFinite, span.isFinite, span > 0,
              (axisMin + axisMax).isFinite, sum.isFinite else { return nil }
        let minimumHeight = span * 0.004
        bars = recent.enumerated().map { index, item in
            let magnitude = Swift.max(abs(item.value), minimumHeight)
            return Bar(
                id: index,
                date: item.date,
                value: item.value,
                drawnValue: item.value >= 0 ? magnitude : -magnitude,
                isLast: index == values.count - 1
            )
        }
        axis = ChartAxis(min: axisMin, max: axisMax, dates: recent.map(\.date)) {
            FundFormat.plainPercent($0)
        }
        latestText = FundFormat.percent(last)
        latestTone = ChangeTone(last)
        averageText = FundFormat.percent(sum / Double(values.count))
        rangeText = "\(FundFormat.plainPercent(low)) ~ \(FundFormat.plainPercent(high))"
    }
}

/// 详情页「价格走势」：最近 60 个有效交易日的蜡烛图与均线。
public struct PriceChart: Equatable, Sendable {
    public struct Candle: Equatable, Identifiable, Sendable {
        public let id: Int
        public let date: String
        public let low: Double
        public let high: Double
        public let bodyLow: Double
        public let bodyHigh: Double
        public let isUp: Bool
    }

    public let candles: [Candle]
    public let asOfDate: String
    public let axis: ChartAxis
    public let latestText: String
    public let latestTone: ChangeTone
    public let rangeText: String
    public let ma5Text: String
    public let ma10Text: String
    public let ma20Text: String

    public init?(klines: [Kline], now: Date = Date()) {
        let today = ShanghaiTime.day(now)
        let valid = klines.filter { row in
            [row.open, row.close, row.high, row.low].allSatisfy { $0.isFinite && $0 > 0 }
                && row.low <= Swift.min(row.open, row.close)
                && row.high >= Swift.max(row.open, row.close)
                && row.date <= today && ShanghaiTime.snapshotDay(row.date) != nil
        }.sorted { $0.date < $1.date }
        let recent = valid.suffix(60)
        guard let last = recent.last, let low = recent.map(\.low).min(),
              let high = recent.map(\.high).max() else { return nil }
        asOfDate = last.date
        let latest = last.close

        let span = high - low
        let padding = span > 0 ? span * 0.06 : high * 0.01
        let axisMin = Swift.max(0, low - padding)
        let axisMax = high + padding
        guard axisMin.isFinite, axisMax.isFinite, axisMin < axisMax,
              (axisMin + axisMax).isFinite else { return nil }
        let minimumBody = (axisMax - axisMin) * 0.005

        candles = recent.enumerated().map { index, item in
            let open = item.open
            let bodyHigh = Swift.max(open, item.close)
            return Candle(
                id: index,
                date: item.date,
                low: item.low,
                high: item.high,
                bodyLow: Swift.min(Swift.min(open, item.close), bodyHigh - minimumBody),
                bodyHigh: bodyHigh,
                isUp: item.close >= open
            )
        }
        axis = ChartAxis(min: axisMin, max: axisMax, dates: recent.map(\.date)) { FundFormat.price($0) }

        let closes = valid.map(\.close)
        let previous = closes.dropLast().last ?? latest
        latestText = FundFormat.price(latest)
        latestTone = ChangeTone(latest - previous)
        rangeText = "\(FundFormat.price(low)) ~ \(FundFormat.price(high))"
        ma5Text = FundFormat.price(FundMath.movingAverage(closes, period: 5))
        ma10Text = FundFormat.price(FundMath.movingAverage(closes, period: 10))
        ma20Text = FundFormat.price(FundMath.movingAverage(closes, period: 20))
    }
}
