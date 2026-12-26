/// 首次按溢折率升序定序，后续刷新沿用该顺序，新基金追加到末尾。
struct PremiumOrder {
    private var codes: [String]?

    mutating func apply(to cards: [FundCard]) -> [FundCard] {
        guard let saved = codes else {
            // 缺失溢折率排最后；标准库排序是稳定的，同值保持代码池顺序。
            let sorted = cards.sorted { ($0.premium ?? .infinity) < ($1.premium ?? .infinity) }
            codes = sorted.map(\.id)
            return sorted
        }
        var position: [String: Int] = [:]
        for (index, code) in saved.enumerated() { position[code] = index }
        codes = saved + cards.map(\.id).filter { position[$0] == nil }
        return cards.sorted { (position[$0.id] ?? .max) < (position[$1.id] ?? .max) }
    }
}
