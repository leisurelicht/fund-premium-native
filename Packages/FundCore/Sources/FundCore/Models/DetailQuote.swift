/// 详情页行情展示数据。腾讯实时行情优先，缺失的字段回退 QDII Lens 快照；
/// 开高低与换手率只来自腾讯。
///
/// 源项目 `applyQuote` 的优先级相反，但快照在盘中给的是上一交易日收盘数据，
/// 会让同一只基金在列表与详情中显示不同的价格和涨跌幅。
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
    public let iopvText: String
    public let amountText: String
    public let turnoverText: String

    public init(realtime: Quote?, snapshot: FundQuote?) {
        let price = realtime?.price ?? snapshot?.marketPrice
        let iopv = realtime?.iopv ?? snapshot?.iopv
        let changePct = realtime?.changePct ?? snapshot?.priceChangePct
        let premium = FundMath.premium(price: price, nav: iopv) ?? snapshot?.indicativePremiumPct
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
        iopvText = FundFormat.price(iopv)
        amountText = FundFormat.amount(wan: amountWan)
        turnoverText = FundFormat.plainPercent(realtime?.turnover)
    }
}
