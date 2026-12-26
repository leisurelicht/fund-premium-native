import Foundation

/// 所有交易日与交易时段判断都使用北京时间，不依赖设备时区。
public enum ShanghaiTime {
    public static let timeZone = TimeZone(identifier: "Asia/Shanghai") ?? TimeZone(secondsFromGMT: 8 * 3600)!

    private static var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        return calendar
    }

    /// 周一至周五 09:30–11:30、13:00–15:00。与源项目一致，按分钟比较，
    /// 因此 11:30 与 15:00 这一分钟内仍算交易中。不识别法定节假日。
    public static func isTradingHours(_ date: Date) -> Bool {
        let parts = calendar.dateComponents([.weekday, .hour, .minute], from: date)
        guard let weekday = parts.weekday, let hour = parts.hour, let minute = parts.minute,
              (2...6).contains(weekday) else { return false }
        let time = hour * 100 + minute
        return (930...1130).contains(time) || (1300...1500).contains(time)
    }

    /// yyyy-MM-dd
    public static func day(_ date: Date) -> String {
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        return "\(parts.year ?? 0)-\(FundFormat.pad(parts.month ?? 0))-\(FundFormat.pad(parts.day ?? 0))"
    }

    static func oneYearBefore(_ date: Date) -> String {
        day(calendar.date(byAdding: .year, value: -1, to: date) ?? date)
    }
}
