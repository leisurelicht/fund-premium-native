import Foundation

public enum FundFormat {
    public static let placeholder = "--"
    public static let clockPlaceholder = "--:--:--"

    /// 带符号、两位小数的百分比：+1.23% / -0.50%。
    public static func percent(_ value: Double?) -> String {
        guard let value, value.isFinite else { return placeholder }
        return (value >= 0 ? "+" : "") + fixed(value, 2) + "%"
    }

    /// 不带正号的百分比，用于费率、换手率、坐标轴。
    public static func plainPercent(_ value: Double?, digits: Int = 2) -> String {
        guard let value, value.isFinite else { return placeholder }
        return fixed(value, digits) + "%"
    }

    static func fee(_ value: Double?) -> String {
        guard let value, value.isFinite, value >= 0 else { return placeholder }
        if value > 0 && value < 0.01 { return "<0.01%" }
        return plainPercent(value)
    }

    public static func price(_ value: Double?) -> String {
        guard let value, value.isFinite else { return placeholder }
        return fixed(value, 3)
    }

    /// 成交额，入参单位为万元。
    public static func amount(wan: Double?) -> String {
        guard let wan, wan.isFinite else { return placeholder }
        if wan >= 10000 { return fixed(wan / 10000, 2) + "亿" }
        if wan >= 1 { return fixed(wan, 0) + "万" }
        if wan == 0 { return "0" }
        return placeholder
    }

    /// `2026-01-05` → `01/05`。
    public static func shortDate(_ date: String) -> String {
        guard date.count >= 10 else { return date.isEmpty ? placeholder : date }
        let chars = Array(date)
        return String(chars[5..<7]) + "/" + String(chars[8..<10])
    }

    /// HH:mm:ss。默认使用设备时区，与源项目一致。
    public static func clock(_ date: Date, timeZone: TimeZone = .current) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let parts = calendar.dateComponents([.hour, .minute, .second], from: date)
        return [parts.hour, parts.minute, parts.second]
            .map { pad($0 ?? 0) }
            .joined(separator: ":")
    }

    static func pad(_ value: Int) -> String {
        value < 10 ? "0\(value)" : "\(value)"
    }

    /// 与 JavaScript `Number.toFixed` 一致：恰好处于中点时远离零舍入，
    /// 而 printf 会舍入到偶数（2.5 → "2"）。
    static func fixed(_ value: Double, _ digits: Int) -> String {
        let scale = pow(10, Double(digits))
        let magnitude = abs(value)
        let scaled = magnitude * scale
        var rounded = magnitude
        let isExactTie = scaled - scaled.rounded(.down) == 0.5
            && (-scaled).addingProduct(magnitude, scale) == 0
        if isExactTie { rounded = scaled.rounded(.up) / scale }
        let text = String(format: "%.\(digits)f", rounded)
        return value < 0 ? "-" + text : text
    }
}
