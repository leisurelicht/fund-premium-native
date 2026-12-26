import Foundation

public enum TrackingErrorText {
    public static let insufficient = "数据不足"
    public static let noBenchmark = "无基准"
}

public enum FundMath {
    static let tradingDaysPerYear = 242.0
    static let minimumSamples = 20

    /// 溢折率 =（最新价 - 参考净值）/ 参考净值 × 100
    public static func premium(price: Double?, nav: Double?) -> Double? {
        guard let price, let nav, nav != 0 else { return nil }
        return (price - nav) / nav * 100
    }

    /// 年化跟踪误差（小数，0.0123 即 1.23%）。
    ///
    /// std(ETF 净值日收益率 - 基准指数日收益率) × sqrt(242)，样本方差除以 n-1。
    /// 跳过净值未更新日，避免 QDII T+1 公布造成的假性偏离。
    public static func trackingError(nav: [NavPoint], benchmark: [ClosePoint], now: Date) -> Double? {
        guard nav.count >= minimumSamples, benchmark.count >= minimumSamples else { return nil }
        let cutoff = ShanghaiTime.oneYearBefore(now)

        var closes: [String: Double] = [:]
        for point in benchmark where point.close > 0 && point.date >= cutoff {
            closes[point.date] = point.close
        }
        let sorted = nav
            .filter { $0.nav > 0 && $0.date >= cutoff }
            .sorted { $0.date < $1.date }

        var diffs: [Double] = []
        for (previous, current) in zip(sorted, sorted.dropFirst()) {
            let navReturn = (current.nav - previous.nav) / previous.nav
            if abs(navReturn) < 1e-6 { continue }
            guard let from = closes[previous.date], let to = closes[current.date] else { continue }
            diffs.append(navReturn - (to - from) / from)
        }
        guard diffs.count >= minimumSamples else { return nil }

        let mean = diffs.reduce(0, +) / Double(diffs.count)
        let squares = diffs.reduce(0) { $0 + ($1 - mean) * ($1 - mean) }
        return (squares / Double(diffs.count - 1)).squareRoot() * tradingDaysPerYear.squareRoot()
    }

    public static func trackingErrorText(_ value: Double?) -> String {
        guard let value, value.isFinite else { return TrackingErrorText.insufficient }
        return FundFormat.plainPercent(value * 100)
    }

    public static func movingAverage(_ values: [Double], period: Int) -> Double? {
        guard period > 0, values.count >= period else { return nil }
        return values.suffix(period).reduce(0, +) / Double(period)
    }

    /// 取第一条 action 含 "create" 的规则。
    public static func subscriptionStatus(from rules: [SubscriptionRule]) -> SubscriptionStatus? {
        rules.first { ($0.action ?? "").contains("create") }?
            .status
            .flatMap(SubscriptionStatus.init(rawValue:))
    }
}
