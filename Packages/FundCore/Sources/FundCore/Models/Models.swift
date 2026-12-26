public enum Market: String, Codable, Sendable {
    case sh, sz
}

/// 四个指数 Tab。`rawValue` 即 QDII Lens 的 index slug。
public enum IndexSlug: String, Codable, CaseIterable, Identifiable, Sendable {
    case nasdaq100 = "nasdaq-100"
    case sp500 = "sp-500"
    case us50 = "us-50"
    case dowJones = "dow-jones"

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .nasdaq100: "纳指100"
        case .sp500: "标普500"
        case .us50: "美国50"
        case .dowJones: "道琼斯"
        }
    }

    /// QDII Lens 暂不提供美国50的对标基准。
    public var hasBenchmark: Bool { self != .us50 }
}

public struct EtfMeta: Codable, Hashable, Identifiable, Sendable {
    public let code: String
    public let market: Market
    public let index: IndexSlug
    public let name: String
    public let company: String
    public let fullName: String

    public var id: String { code }
    public var symbol: String { market.rawValue + code }
}

/// 腾讯实时行情。
public struct Quote: Codable, Equatable, Sendable {
    public var code: String
    public var name: String
    public var price: Double?
    public var prevClose: Double?
    public var open: Double?
    public var change: Double?
    public var changePct: Double?
    public var high: Double?
    public var low: Double?
    public var amountWan: Double?
    public var turnover: Double?
    /// 仅存盘中估值，披露净值单独保留。
    public var iopv: Double?
    public var nav: Double?
    public var time: String

    var reference: QuoteReference { QuoteReference(iopv: iopv, nav: nav) }
    var timestamp: String? { ShanghaiTime.quoteTimestamp(time) }
}

struct QuoteReference {
    let value: Double?
    let label: String

    init(iopv: Double?, nav: Double?) {
        if let iopv, iopv.isFinite, iopv > 0.5 {
            value = iopv
            label = "估值 IOPV"
        } else if let nav, nav.isFinite, nav > 0 {
            value = nav
            label = "净值 NAV"
        } else {
            value = nil
            label = "参考净值"
        }
    }
}

/// QDII Lens 单基金报价快照。
public struct FundQuote: Equatable, Sendable {
    public var marketPrice: Double?
    public var nav: Double?
    public var iopv: Double?
    public var priceChangePct: Double?
    public var indicativePremiumPct: Double?
    public var officialNavPremiumPct: Double?
    public var prevClose: Double?
    public var turnoverCny: Double?
    public var tradingDate: String?
}

public struct Kline: Codable, Equatable, Sendable {
    public var date: String
    public var open: Double
    public var close: Double
    public var high: Double
    public var low: Double
    public var volume: Double
}

public struct NavPoint: Codable, Equatable, Sendable {
    public var date: String
    public var nav: Double
}

public struct ClosePoint: Codable, Equatable, Sendable {
    public var date: String
    public var close: Double
}

public struct PremiumPoint: Codable, Equatable, Sendable {
    public var date: String
    public var premium: Double?
    public var closePrice: Double?
    public var nav: Double?
    public var iopv: Double?
}

public struct TrendPoint: Codable, Equatable, Sendable {
    public var date: String
    public var median: Double
    public var sample: Int
}

public struct SubscriptionRule: Equatable, Sendable {
    public var action: String?
    public var status: String?
}

public struct RankingItem: Equatable, Sendable {
    public var code: String
    public var rules: [SubscriptionRule]
}

/// 申购状态。未知状态没有对应文案，界面上不显示徽标。
public enum SubscriptionStatus: String, Codable, Sendable {
    case suspended, limited, open

    public var label: String {
        switch self {
        case .suspended: "暂停申购"
        case .limited: "限大额"
        case .open: "开放"
        }
    }
}
