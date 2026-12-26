/// 涨跌颜色语义。A 股习惯：红涨绿跌。
public enum ChangeTone: Equatable, Sendable {
    case up, down, flat

    public init(_ value: Double?) {
        guard let value, value != 0 else { self = .flat; return }
        self = value > 0 ? .up : (value < 0 ? .down : .flat)
    }
}

/// 溢折率颜色语义，与源项目 `getPremiumClass` 一致。
public enum PremiumTone: Equatable, Sendable {
    /// > 0.5%，高溢价告警（红）
    case high
    /// 0 ~ 0.5%，轻微溢价（橙）
    case mild
    /// < -0.5%，折价（绿）
    case discount
    case flat

    public init(_ value: Double?) {
        guard let value else { self = .flat; return }
        if value > 0.5 {
            self = .high
        } else if value > 0 {
            self = .mild
        } else if value < -0.5 {
            self = .discount
        } else {
            self = .flat
        }
    }
}
