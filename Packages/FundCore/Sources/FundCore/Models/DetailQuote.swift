/// 一次只展示一个来源的报价，避免用上一交易日快照补算盘中溢折率。
public struct DetailQuote: Equatable, Sendable {
    public let priceText: String
    public let changeText: String
    public let changeTone: ChangeTone
    public let premiumText: String
    public let premiumTone: PremiumTone
    public let openText: String
    public let highText: String
    public let lowText: String
    public let prevCloseText: String
    public let referenceText: String
    public let referenceLabel: String
    public let sourceText: String
    public let amountText: String
    public let turnoverText: String

    public init(realtime: Quote?, snapshot: FundQuote?) {
        let snapshot = realtime == nil ? snapshot : nil
        if let realtime {
            sourceText = "腾讯行情 · " + (realtime.timestamp.map { $0 + " 北京时间" } ?? "时间未知")
        } else {
            sourceText = "QDII Lens 快照 · " + (ShanghaiTime.snapshotDay(snapshot?.tradingDate) ?? "日期未知")
        }
        let price = realtime?.price ?? snapshot?.marketPrice
        let reference = realtime?.reference ?? QuoteReference(iopv: snapshot?.iopv, nav: snapshot?.nav)
        let changePct = realtime?.changePct ?? snapshot?.priceChangePct
        let premium = FundMath.premium(price: price, nav: reference.value)
        let amountWan = realtime?.amountWan ?? snapshot?.turnoverCny.map { $0 / 10000 }

        priceText = FundFormat.price(price)
        changeText = FundFormat.percent(changePct)
        changeTone = ChangeTone(changePct)
        premiumText = FundFormat.percent(premium)
        premiumTone = PremiumTone(premium)
        openText = FundFormat.price(realtime?.open)
        highText = FundFormat.price(realtime?.high)
        lowText = FundFormat.price(realtime?.low)
        prevCloseText = FundFormat.price(realtime?.prevClose ?? snapshot?.prevClose)
        referenceText = FundFormat.price(reference.value)
        referenceLabel = reference.label
        amountText = FundFormat.amount(wan: amountWan)
        turnoverText = FundFormat.plainPercent(realtime?.turnover)
    }
}
