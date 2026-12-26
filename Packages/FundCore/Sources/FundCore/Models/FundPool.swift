/// 境内跟踪美股指数的 ETF 代码池，逐条取自源项目 `miniprogram/utils/fund-data.ts`。
public enum FundPool {
    public static let all: [EtfMeta] = [
        EtfMeta(code: "513100", market: .sh, index: .nasdaq100, name: "纳指ETF", company: "国泰", fullName: "国泰纳斯达克100ETF"),
        EtfMeta(code: "159501", market: .sz, index: .nasdaq100, name: "纳斯达克100ETF", company: "嘉实", fullName: "嘉实纳斯达克100ETF"),
        EtfMeta(code: "513300", market: .sh, index: .nasdaq100, name: "纳斯达克ETF", company: "华夏", fullName: "华夏纳斯达克100ETF"),
        EtfMeta(code: "159941", market: .sz, index: .nasdaq100, name: "纳指ETF", company: "广发", fullName: "广发纳斯达克100ETF"),
        EtfMeta(code: "159659", market: .sz, index: .nasdaq100, name: "纳斯达克100ETF", company: "招商", fullName: "招商纳斯达克100ETF"),
        EtfMeta(code: "159660", market: .sz, index: .nasdaq100, name: "纳斯达克100ETF", company: "汇添富", fullName: "汇添富纳斯达克100ETF"),
        EtfMeta(code: "159696", market: .sz, index: .nasdaq100, name: "纳斯达克100ETF", company: "易方达", fullName: "易方达纳斯达克100ETF"),
        EtfMeta(code: "513110", market: .sh, index: .nasdaq100, name: "纳斯达克100ETF", company: "华泰柏瑞", fullName: "华泰柏瑞纳斯达克100ETF"),
        EtfMeta(code: "159513", market: .sz, index: .nasdaq100, name: "纳斯达克100ETF", company: "大成", fullName: "大成纳斯达克100ETF"),
        EtfMeta(code: "159632", market: .sz, index: .nasdaq100, name: "纳斯达克100ETF", company: "华安", fullName: "华安纳斯达克100ETF"),
        EtfMeta(code: "513390", market: .sh, index: .nasdaq100, name: "纳斯达克100ETF", company: "博时", fullName: "博时纳斯达克100ETF"),
        EtfMeta(code: "513870", market: .sh, index: .nasdaq100, name: "纳斯达克100ETF", company: "富国", fullName: "富国纳斯达克100ETF"),

        EtfMeta(code: "513500", market: .sh, index: .sp500, name: "标普500ETF", company: "博时", fullName: "博时标普500ETF"),
        EtfMeta(code: "159612", market: .sz, index: .sp500, name: "标普500ETF", company: "国泰", fullName: "国泰标普500ETF"),
        EtfMeta(code: "159655", market: .sz, index: .sp500, name: "标普500ETF", company: "华夏", fullName: "华夏标普500ETF"),
        EtfMeta(code: "513650", market: .sh, index: .sp500, name: "标普500ETF", company: "南方", fullName: "南方标普500ETF"),

        EtfMeta(code: "513850", market: .sh, index: .us50, name: "美国50ETF", company: "易方达", fullName: "易方达MSCI美国50ETF"),
        EtfMeta(code: "159577", market: .sz, index: .us50, name: "美国50ETF", company: "汇添富", fullName: "汇添富MSCI美国50ETF"),

        EtfMeta(code: "513400", market: .sh, index: .dowJones, name: "道琼斯ETF", company: "鹏华", fullName: "鹏华道琼斯ETF"),
    ]

    /// 美国50 没有可用基准，不参与跟踪误差计算。
    public static let tracked: [EtfMeta] = all.filter { $0.index.hasBenchmark }

    private static let byIndex = Dictionary(grouping: all, by: \.index)
    private static let byCode = Dictionary(uniqueKeysWithValues: all.map { ($0.code, $0) })

    public static func funds(in index: IndexSlug) -> [EtfMeta] {
        byIndex[index] ?? []
    }

    public static func find(_ code: String) -> EtfMeta? {
        byCode[code]
    }
}
