import Foundation

// 上游是非官方接口，字段可能缺失或改变类型。以下解码逐字段容错：
// 单个字段或单行异常只影响自身，不会让整个响应失败。

private struct Lossy<Value: Decodable>: Decodable {
    let value: Value?

    init(from decoder: Decoder) throws {
        value = try? Value(from: decoder)
    }
}

private extension KeyedDecodingContainer {
    func optional<T: Decodable>(_ key: Key, as type: T.Type = T.self) -> T? {
        (try? decodeIfPresent(T.self, forKey: key)) ?? nil
    }

    func list<T: Decodable>(_ key: Key, of type: T.Type = T.self) -> [T]? {
        optional(key, as: [Lossy<T>].self)?.compactMap(\.value)
    }
}

/// QDII Lens 的 `{ "data": [...] }`。
struct ListPayload<Item: Decodable>: Decodable {
    let data: [Item]?

    private enum CodingKeys: CodingKey { case data }

    init(from decoder: Decoder) throws {
        data = try decoder.container(keyedBy: CodingKeys.self).list(.data)
    }
}

/// QDII Lens 的 `{ "data": {...} }`。
struct ObjectPayload<Item: Decodable>: Decodable {
    let data: Item?

    private enum CodingKeys: CodingKey { case data }

    init(from decoder: Decoder) throws {
        data = try decoder.container(keyedBy: CodingKeys.self).optional(.data)
    }
}

struct RankingRow: Decodable {
    private struct Ref: Decodable {
        let code: String?

        private enum CodingKeys: CodingKey { case code }

        init(from decoder: Decoder) throws {
            code = try decoder.container(keyedBy: CodingKeys.self).optional(.code)
        }
    }

    private struct Rule: Decodable {
        let action: String?
        let status: String?

        private enum CodingKeys: CodingKey { case action, status }

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            action = container.optional(.action)
            status = container.optional(.status)
        }
    }

    let code: String
    let rules: [SubscriptionRule]

    private enum CodingKeys: CodingKey { case fund, quote, rules }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let candidates = [
            container.optional(.fund, as: Ref.self)?.code,
            container.optional(.quote, as: Ref.self)?.code,
        ]
        code = candidates.compactMap { $0 }.first { !$0.isEmpty } ?? ""
        rules = (container.list(.rules, of: Rule.self) ?? [])
            .map { SubscriptionRule(action: $0.action, status: $0.status) }
    }
}

struct FundQuoteRow: Decodable {
    let code: String?
    let quote: FundQuote

    private enum CodingKeys: String, CodingKey {
        case code
        case marketPrice = "market_price"
        case nav, iopv
        case priceChangePct = "price_change_pct"
        case indicativePremiumPct = "indicative_premium_pct"
        case officialNavPremiumPct = "official_nav_premium_pct"
        case prevClose = "prev_close"
        case turnoverCny = "turnover_cny"
        case tradingDate = "trading_date"
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        // 兼容不回传代码的旧响应。提供了代码时，类型异常或空值不能视为缺省。
        code = container.contains(.code) ? try container.decode(String.self, forKey: .code) : nil
        func positive(_ key: CodingKeys) -> Double? {
            guard let value = container.optional(key, as: Double.self), value.isFinite, value > 0 else { return nil }
            return value
        }
        quote = FundQuote(
            marketPrice: positive(.marketPrice),
            nav: positive(.nav),
            iopv: positive(.iopv),
            priceChangePct: container.optional(.priceChangePct),
            indicativePremiumPct: container.optional(.indicativePremiumPct),
            officialNavPremiumPct: container.optional(.officialNavPremiumPct),
            prevClose: positive(.prevClose),
            turnoverCny: container.optional(.turnoverCny),
            tradingDate: container.optional(.tradingDate)
        )
    }
}

struct NavRow: Decodable {
    let point: NavPoint?

    private enum CodingKeys: String, CodingKey {
        case date = "valuation_date"
        case nav
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        guard let date: String = container.optional(.date), let nav: Double = container.optional(.nav) else {
            point = nil
            return
        }
        point = NavPoint(date: date, nav: nav)
    }
}

struct PremiumRow: Decodable {
    let point: PremiumPoint?

    private enum CodingKeys: String, CodingKey {
        case date = "trading_date"
        case indicative = "indicative_premium_pct"
        case official = "official_nav_premium_pct"
        case closePrice = "close_price"
        case nav, iopv
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        guard let date: String = container.optional(.date) else {
            point = nil
            return
        }
        point = PremiumPoint(
            date: date,
            premium: container.optional(.indicative) ?? container.optional(.official),
            closePrice: container.optional(.closePrice),
            nav: container.optional(.nav),
            iopv: container.optional(.iopv)
        )
    }
}

struct TrendRow: Decodable {
    let point: TrendPoint?

    private enum CodingKeys: String, CodingKey {
        case date = "trading_date"
        case indicative = "median_indicative_premium_pct"
        case official = "median_official_nav_premium_pct"
        case sampleSize = "sample_size"
        case officialSampleSize = "official_sample_size"
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        guard let date: String = container.optional(.date),
              let median: Double = container.optional(.indicative) ?? container.optional(.official) else {
            point = nil
            return
        }
        let samples: [Int?] = [container.optional(.sampleSize), container.optional(.officialSampleSize)]
        point = TrendPoint(
            date: date,
            median: median,
            sample: samples.compactMap { $0 }.first { $0 != 0 } ?? 0
        )
    }
}

struct BenchmarkBody: Decodable {
    struct Row: Decodable {
        let point: ClosePoint?

        private enum CodingKeys: String, CodingKey {
            case date = "trading_date"
            case close
        }

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            guard let date: String = container.optional(.date),
                  let close: Double = container.optional(.close), close > 0 else {
                point = nil
                return
            }
            point = ClosePoint(date: date, close: close)
        }
    }

    let points: [Row]

    private enum CodingKeys: CodingKey { case points }

    init(from decoder: Decoder) throws {
        points = try decoder.container(keyedBy: CodingKeys.self).list(.points) ?? []
    }
}

struct FundDetailBody: Decodable {
    struct Fund: Decodable {
        struct Fee: Decodable {
            let ratePct: Double?

            private enum CodingKeys: String, CodingKey { case ratePct = "rate_pct" }

            init(from decoder: Decoder) throws {
                ratePct = try decoder.container(keyedBy: CodingKeys.self).optional(.ratePct)
            }
        }

        let fees: [Fee]

        private enum CodingKeys: CodingKey { case fees }

        init(from decoder: Decoder) throws {
            fees = try decoder.container(keyedBy: CodingKeys.self).list(.fees) ?? []
        }
    }

    let fund: Fund?

    private enum CodingKeys: CodingKey { case fund }

    init(from decoder: Decoder) throws {
        fund = try decoder.container(keyedBy: CodingKeys.self).optional(.fund)
    }
}

/// 腾讯日 K：`{ code: 0, data: { sh513100: { qfqday: [[...]] } } }`
struct KlinePayload: Decodable {
    struct Node: Decodable {
        let rows: [[Cell]]

        private enum CodingKeys: CodingKey { case qfqday, day }

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            rows = container.list(.qfqday) ?? container.list(.day) ?? []
        }
    }

    /// 行内元素通常是字符串，也可能是数字，除权日末尾还会附带对象。
    struct Cell: Decodable {
        let text: String

        init(from decoder: Decoder) throws {
            let container = try decoder.singleValueContainer()
            if let string = try? container.decode(String.self) {
                text = string
            } else if let number = try? container.decode(Double.self) {
                text = String(number)
            } else {
                text = ""
            }
        }
    }

    let code: Int?
    let nodes: [String: Node]

    private enum CodingKeys: CodingKey { case code, data }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        code = container.optional(.code)
        let raw: [String: Lossy<Node>] = container.optional(.data) ?? [:]
        nodes = raw.compactMapValues(\.value)
    }
}

extension Kline {
    init(cells: [KlinePayload.Cell]) {
        func number(_ index: Int) -> Double {
            cells.indices.contains(index) ? QuoteParser.leadingNumber(cells[index].text) ?? 0 : 0
        }
        self.init(
            date: cells.first?.text ?? "",
            open: number(1),
            close: number(2),
            high: number(3),
            low: number(4),
            volume: number(5)
        )
    }
}
