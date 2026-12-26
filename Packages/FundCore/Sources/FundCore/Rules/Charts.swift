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
    public let axis: ChartAxis
    public let latestText: String
    public let latestTone: ChangeTone
    public let averageText: String
    public let rangeText: String

    public init?(points: [PremiumPoint]) {
        let recent = points
            .compactMap { point in point.premium.map { (date: point.date, value: $0) } }
            .sorted { $0.date < $1.date }
            .suffix(90)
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

        let minimumHeight = (axisMax - axisMin) * 0.004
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
        averageText = FundFormat.percent(values.reduce(0, +) / Double(values.count))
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
    public let axis: ChartAxis
    public let latestText: String
    public let latestTone: ChangeTone
    public let rangeText: String
    public let ma5Text: String
    public let ma10Text: String
    public let ma20Text: String

    public init?(klines: [Kline]) {
        let valid = klines.filter { $0.close > 0 }.sorted { $0.date < $1.date }
        let recent = valid.suffix(60)
        // 个别字段缺失（解析为 0）时用收盘价代替，避免蜡烛画出图外。
        let lows = recent.map { $0.low > 0 ? $0.low : $0.close }
        let highs = recent.map { $0.high > 0 ? $0.high : $0.close }
        guard let latest = valid.last?.close, let low = lows.min(), let high = highs.max() else { return nil }

        let span = high - low
        let padding = span > 0 ? span * 0.06 : high * 0.01
        let axisMin = Swift.max(0, low - padding)
        let axisMax = high + padding
        let minimumBody = (axisMax - axisMin) * 0.005

        candles = recent.enumerated().map { index, item in
            let open = item.open > 0 ? item.open : item.close
            let bodyHigh = Swift.max(open, item.close)
            return Candle(
                id: index,
                date: item.date,
                low: lows[index],
                high: highs[index],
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
