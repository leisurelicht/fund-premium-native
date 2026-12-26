import Foundation

/// 腾讯批量行情文本：`v_sh513100="1~名称~513100~2.142~...";`
public enum QuoteParser {
    static let minimumFieldCount = 40

    /// GB18030，等价于 CFStringConvertEncodingToNSStringEncoding(GB_18030_2000)。
    static let encoding: UInt = 0x8000_0632

    /// 使用 NSString 解码：Linux 版 Foundation 的 `String(data:encoding:)` 不支持 GB18030。
    public static func decode(_ data: Data) -> String? {
        NSString(data: data, encoding: encoding).map { String($0) }
    }

    public static func parse(_ text: String) -> [Quote] {
        text.split(separator: ";").compactMap { line in
            guard let equals = line.firstIndex(of: "=") else { return nil }
            let value = line[line.index(after: equals)...].trimmingCharacters(in: .whitespacesAndNewlines)
            guard value.count >= 2, value.first == "\"", value.last == "\"" else { return nil }
            let fields = value.dropFirst().dropLast()
                .split(separator: "~", omittingEmptySubsequences: false)
                .map(String.init)
            return fields.count >= minimumFieldCount ? quote(from: fields) : nil
        }
    }

    private static func quote(from fields: [String]) -> Quote {
        func number(_ index: Int) -> Double? { leadingNumber(fields[index]) }

        func positive(_ index: Int) -> Double? { positivePrice(fields[index]) }

        // IOPV 在最后一个 CNY 前第 4 位（盘中估值），NAV 在其前第 1 位（最新披露净值）。
        var iopv: Double?
        var nav: Double?
        if let currency = fields.lastIndex(of: "CNY") {
            if currency >= 4, let value = positive(currency - 4), value > 0.5 { iopv = value }
            if currency > 0 { nav = positive(currency - 1) }
        }

        return Quote(
            code: fields[2],
            name: fields[1],
            price: positive(3),
            prevClose: positive(4),
            open: positive(5),
            change: number(31),
            changePct: number(32),
            high: positive(33),
            low: positive(34),
            amountWan: number(37),
            turnover: number(38),
            iopv: iopv,
            nav: nav,
            time: fields[30]
        )
    }

    static func positivePrice(_ text: String) -> Double? {
        let raw = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard raw.wholeMatch(of: #/[+]?(?:[0-9]+\.?[0-9]*|\.[0-9]+)(?:[eE][+-]?[0-9]+)?/#) != nil,
              let value = Double(raw), value.isFinite, value > 0 else { return nil }
        return value
    }

    /// 与 JavaScript `parseFloat` 一致：读取开头的数字部分，没有则返回 nil。
    static func leadingNumber(_ text: String) -> Double? {
        let pattern = #/\s*([+-]?(?:[0-9]+\.?[0-9]*|\.[0-9]+)(?:[eE][+-]?[0-9]+)?)/#
        guard let match = text.prefixMatch(of: pattern) else { return nil }
        return Double(match.1).flatMap { $0.isFinite ? $0 : nil }
    }
}
