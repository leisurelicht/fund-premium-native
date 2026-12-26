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
    public let iopvText: String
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
        premium = FundMath.premium(price: quote?.price, nav: quote?.iopv)
        priceText = FundFormat.price(price)
        changeText = FundFormat.percent(changePct)
        changeTone = ChangeTone(changePct)
        premiumText = FundFormat.percent(premium)
        premiumTone = PremiumTone(premium)
        iopvText = FundFormat.price(quote?.iopv)
        amountText = FundFormat.amount(wan: quote?.amountWan)
        trackingErrorText = meta.index.hasBenchmark
            ? (trackingError ?? FundFormat.placeholder)
            : TrackingErrorText.noBenchmark
        feeText = fee ?? FundFormat.placeholder
        self.subscription = subscription
    }
}
