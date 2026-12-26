/// 列表卡片展示数据。格式化全部在这里完成，界面只取值。
public struct FundCard: Equatable, Identifiable, Sendable {
    public let meta: EtfMeta
    public let price: Double?
    public let premium: Double?
    public let changePct: Double?
    public let priceText: String
    public let changeText: String
    public let changeTone: ChangeTone
    public let premiumText: String
    public let premiumTone: PremiumTone
    public let referenceText: String
    public let referenceLabel: String
    public let quoteTimeText: String
    public let amountText: String
    public let trackingErrorText: String
    public let feeText: String
    public let subscription: SubscriptionStatus?

    public var id: String { meta.code }

    public init(
        meta: EtfMeta,
        quote: Quote?,
        subscription: SubscriptionStatus? = nil,
        trackingError: String? = nil,
        fee: String? = nil
    ) {
        self.meta = meta
        price = quote?.price
        changePct = quote?.changePct
        let reference = quote?.reference
        premium = FundMath.premium(price: price, nav: reference?.value)
        priceText = FundFormat.price(price)
        changeText = FundFormat.percent(changePct)
        changeTone = ChangeTone(changePct)
        premiumText = FundFormat.percent(premium)
        premiumTone = PremiumTone(premium)
        referenceText = FundFormat.price(reference?.value)
        referenceLabel = reference?.label ?? "参考净值"
        quoteTimeText = quote == nil ? "暂无行情" : quote?.timestamp.map { "行情 " + $0 } ?? "行情时间未知"
        amountText = FundFormat.amount(wan: quote?.amountWan)
        trackingErrorText = meta.index.hasBenchmark
            ? (trackingError ?? FundFormat.placeholder)
            : TrackingErrorText.noBenchmark
        feeText = fee ?? FundFormat.placeholder
        self.subscription = subscription
    }
}
