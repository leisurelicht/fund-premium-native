# 涨了吗 · 原生版

查看跟踪美股指数的境内 ETF 的溢折率、行情与基金信息。从微信小程序[「工具箱」](https://github.com/leisurelicht/toolbox)的「涨了吗」功能提取并重做为两个互相独立的原生 App：

- **FundPremiumMac**：状态栏常驻图标，点击弹出 Popover，不占 Dock。
- **FundPremiumiOS**：iPhone 与 iPad 通用，按窗口的实际可用宽度切换单栏或双栏，不判断机型和方向。

全部使用 Swift、SwiftUI 与 Apple 系统框架，没有第三方依赖、后端、密钥或登录。

## 环境要求

| | |
|---|---|
| 最低系统 | macOS 14、iOS 17 / iPadOS 17 |
| 开发工具 | Xcode 16 或更新版本 |

## 打开、构建、运行

直接打开 `FundPremium.xcodeproj`，选择 scheme 后运行。命令行：

```sh
# 单元测试
swift test --package-path Packages/FundCore

# 联网测试：访问真实接口，核对上游格式是否仍与解析规则一致
FUND_LIVE_TESTS=1 swift test --package-path Packages/FundCore --filter LiveAPITests

# 构建
xcodebuild -project FundPremium.xcodeproj -scheme FundPremiumMac -destination "platform=macOS" build
xcodebuild -project FundPremium.xcodeproj -scheme FundPremiumiOS -destination "generic/platform=iOS Simulator" build

# 在 iPhone 与 iPad 模拟器上跑单元测试（设备名以 `xcrun simctl list devices` 为准）
xcodebuild -project FundPremium.xcodeproj -scheme FundPremiumiOS \
  -destination "platform=iOS Simulator,name=<iPhone 名称>" \
  -destination "platform=iOS Simulator,name=<iPad 名称>" test
```

**签名**：macOS 版使用本机临时签名（Sign to Run Locally），开箱即可运行；启用了 App Sandbox，权限只有 `com.apple.security.network.client`。iOS 模拟器无需签名；装到真机时，在 target 的 Signing & Capabilities 中选择自己的 Team，并把 `com.example.fundpremium.ios` 换成自己的 Bundle ID。

工程由 [XcodeGen](https://github.com/yonaskolb/XcodeGen) 2.44.1 根据 `project.yml` 生成，生成结果已一并提交。只有改动 `project.yml` 后才需要运行 `xcodegen generate`。

## 仓库结构

```
FundPremium.xcodeproj     两个 App target 与 scheme
project.yml               XcodeGen 配置
Apps/macOS                状态栏图标、Popover、弹窗内导航
Apps/iOS                  按尺寸类别与可用宽度切换的单栏 / 双栏布局
Packages/FundCore         纯 Swift 业务核心与单元测试
  Models/                 基金池、行情、卡片与详情的展示模型
  Rules/                  溢折率、跟踪误差、格式化、配色分类、排序、交易时段、图表计算
  Networking/             请求、GB18030 文本解析、容错 JSON 解码、错误映射
  Stores/                 @MainActor @Observable 的列表、详情与根模型
Packages/FundUI           两端共用的 SwiftUI 视图、图表与配色
```

## 架构与数据流

```
URLSession → FundAPI（解析）→ Rules（计算）→ FundListStore / FundDetailStore → FundUI → 两个 App
```

- 业务规则只在 `FundCore` 实现一次；视图只读取已格式化的文字与配色语义。
- 行情决定页面状态。趋势、申购状态、费率、跟踪误差各自加载，失败只影响对应位置。
- `FundAppModel` 根据「App 是否激活」与「列表是否可见」启停轮询。停止时取消所有进行中的请求。
- 同一 store 同时只有一个行情请求在途，手动刷新会并入已有请求。
- 详情的行情、两张走势图、费率、跟踪误差并发请求，先到先显示。

## 单栏与双栏（iPhone、iPad、iPhone Duo）

- 水平尺寸类别为 regular，且扣除左右安全区和列表栏后详情栏仍有至少 320 pt 时用双栏，否则用单栏导航。
- 窗口宽度小于 1000 pt 时列表栏取一半宽度（280 ~ 480 pt），折叠屏的折痕落在分栏线上；更宽时固定 380 pt。
- 两种布局共用同一导航状态，旋转、分屏、折叠时当前基金不变。
- iPhone Duo 目前只做了代码适配：它的模拟器需要 Xcode 27.1，本项目用 Xcode 26.6 构建，**没有在 Duo 真机或 Duo 模拟器上运行过**。

## 数据源

| 用途 | 接口 | 使用的字段 |
|---|---|---|
| 实时行情（一次请求全部基金） | `qt.gtimg.cn/q=sh513100,…` | GB18030 文本，`~` 分隔；1 名称、2 代码、3 最新价、4 昨收、5 开盘、30 时间、31 涨跌额、32 涨跌幅、33 最高、34 最低、37 成交额（万）、38 换手率；最后一个 `CNY` 前第 4 位为 IOPV、前第 1 位为 NAV |
| 日 K | `web.ifzq.gtimg.cn/appstock/app/fqkline/get` | `data[symbol].qfqday`，没有则 `day`；`[日期, 开, 收, 高, 低, 量]` |
| 申购状态 | `qdiilens.com/v1/rankings/premiums?index=` | `fund.code` / `quote.code`、`rules[].action/status` |
| 报价快照 | `/funds/{code}/quote` | `code`（返回时核对）、`trading_date`、`market_price`、`nav`、`iopv`、`price_change_pct`、`indicative_premium_pct`、`prev_close`、`turnover_cny` |
| 净值历史 | `/funds/{code}/nav-history` | `valuation_date`、`nav` |
| 溢价历史 | `/funds/{code}/premium-history?range=1y` | `indicative_premium_pct`，缺失时 `official_nav_premium_pct` |
| 溢价中位数趋势 | `/indices/{slug}/premium-trend?days=90` | `median_indicative_premium_pct`，缺失时 `median_official_nav_premium_pct` |
| 指数基准 | `/indices/{slug}/benchmark` | `points[].trading_date/close` |
| 费率 | `/funds/{code}` | `fund.fees[].rate_pct` 之和，明细为空或有任一项无效时显示 `--`，可手动刷新重试 |

所有请求 15 秒超时；HTTP 非 200 或结构异常视为失败。

## 业务规则摘要

- 溢折率 =（最新价 − 参考净值）/ 参考净值 × 100；IOPV 缺失或 ≤ 0.5 时取同一来源的有效 NAV。界面标明所用类型，两者均无效时显示 `--`。
- 费率只累加完整返回的非负数值，明细全部为零时显示 `0.00%`，大于零但小于 0.01% 时显示 `<0.01%`。
- 日 K 只采用日期有效、开高低收为有限正数且开盘和收盘都在高低区间内的记录。均线按有效记录计算，图表显示最后一条有效记录的日期。
- 涨跌红涨绿跌。溢折率 > 0.5% 红、0 ~ 0.5% 橙、< −0.5% 绿、其余中性。
- 排序：每个指数首次按溢折率升序，缺失排最后；之后保持该顺序，新基金追加到末尾。
- 跟踪误差 = std(净值日收益率 − 基准日收益率) × √242，样本方差，近一年，至少 20 个有效样本；按「上海日期 + 基金代码」缓存。美国50 显示「无基准」。
- 交易时段：北京时间周一至周五 09:30–11:30、13:00–15:00，列表每 5 秒刷新一次。

## 与源码、需求的差异

| 项目 | 处理 |
|---|---|
| 0 ~ 0.5% 溢价的颜色 | 需求写「中性」，源码为橙色。按源码 |
| 均线 MA5 / MA10 / MA20 | 源码只显示最新数值，不画均线。按源码 |
| 交易时段的时区 | 源码用设备时区，需求要求北京时间。按需求 |
| 详情页行情来源 | 源码优先用 QDII Lens 快照，但盘中快照是上一交易日收盘数据，会与列表的价格不一致。优先展示腾讯报价，缺失字段不跨来源补算。仅在没有可用腾讯报价时请求快照，标明来源与交易日 |
| 重新打开弹窗 / 回到前台 | 源码 30 秒内不重复拉取，需求要求立即刷新。按需求；从详情返回列表仍沿用 30 秒规则 |
| 申购状态某个指数失败 | 源码会丢弃全部指数的结果，这里只影响该指数 |
| 辅助数据重试 | 源码失败后本次运行不再重试；这里手动刷新或跨天时重试，跨天也会重新拉取趋势与费率（状态栏 App 会连续运行多日） |
| 详情刷新时图表接口失败 | 价格和溢折率走势分别保留上次有效图表，标明刷新失败与截至日期。无旧图时显示占位。两张图均排除晚于上海当前日期的数据 |
| 自动刷新失败 | 源码静默，这里在状态行显示「刷新失败，点击重试」 |

## 已知限制

- 腾讯行情取不到时，详情页会用 QDII Lens 快照代替，盘中可能是上一交易日收盘价。
- 列表与详情各自刷新，盘中两边的价格可能有几秒的先后差。
- 超大字体（辅助功能字号）下，走势图的坐标刻度只放大到 AX1，以免挤掉图表；其余文字随系统设置放大。
- **日 K 接口有访问频率防护。** 短时间连续请求时，腾讯会返回 HTTP 501 拦截页。App 每次打开或刷新详情只请求一次；被拦截、无可用数据或返回的截至日期倒退时，保留已有价格图并标明刷新失败和截至日期。没有旧图时显示占位，可稍后手动刷新，不做任何绕过。
- 这些都是第三方或非官方接口，随时可能限流、改字段或停用。
- 没有交易所节假日日历，工作日节假日仍可能轮询。状态行只说明自动刷新安排和获取时间，不判断是否开市。
- 腾讯行情时间取字段 30，按北京时间显示。报价时间不代表 IOPV 估值时间或 NAV 归属日。无法解析时标明未知，时间未变化也不保证行情实时。
- 列表按基金、详情按来源分别记录已接受的腾讯行情时间或快照交易日。首次没有时间时标明未知，已有有效时间后拒绝时间未知或更早的同源报价。批量缺报时显示占位并保留时间记录。
- 快照返回代码时必须与请求一致。未返回代码时沿用单基金请求路径，无法独立核对身份。价格和净值要求完整、有限且为正，非正昨收和开高低显示 `--`。
- 源仓库没有附带开源许可证（`package.json` 的 license 为空）。自用以外的公开发布前，请先征得原作者许可。

## 验收结果（以下为首次提交的历史记录，截图早于本轮调整）

已执行（Linux，Swift 6.1.3）：

- [x] 用同一批真实响应分别运行源小程序的 TypeScript 与 `FundCore`，逐字段比对 19 张卡片、4 个趋势图、19 个溢价图、8 个价格图和 8000 组格式化结果，差异为 0（其余 11 只基金的日 K 当时被上述 501 拦截，没有参与比对）。这次比对早于「详情页行情来源」的改动

已执行（2026-12-24 至 25，macOS 26.5.2，Xcode 26.6 / 17F113，Swift 6.3.3，iOS 26.5 模拟器）：

- [x] `swift test`：76 项中 71 项通过、5 项联网测试按设计跳过；单独运行联网测试，5 项通过。同样的 76 项在 iPad Pro 13 模拟器上结果相同
- [x] `FundPremiumMac` 的 Release 构建与 `FundPremiumiOS` 的模拟器构建（含图标资源）成功，没有来自本工程源码的警告
- [x] macOS 弹窗：用检查程序直接编译 `StatusItemController` 与 `PopoverRootView`，35 项行为检查全部通过，包括快速连点、右键「打开并刷新」、Esc、⌘Q、⌘R、切换 App 时关闭、返回后立刻打开另一只基金、连续开关 12 次
- [x] iPhone 17e 模拟器：启动、四个指数切换、下拉刷新、列表与详情往返（连续 12 次）、两种走势图、旋转、深色模式、最大辅助功能字号、断网提示与重试（在 App 副本中模拟断网，没有改动系统网络）
- [x] iPhone 17 Pro Max、iPad mini、iPad Pro 11 模拟器：横屏或双栏下点选基金、两侧价格一致；横竖屏连续来回 6 次，列表恢复、当前基金不变、行情继续刷新
- [x] iPad Pro 13 模拟器：横竖屏双栏、点选基金、两侧价格一致
- [x] iPhone Duo **近似检查**：在 iPad 模拟器中把界面限制为 951×669、669×951（右侧留 84 pt 与不留各一次）、466×678、678×466，切换尺寸时布局正确、当前基金不变。这些尺寸来自非官方资料，**不等于 Duo 实测**

截图说明（`docs/screenshots/`）：

- `iphone17e-*`、`iphone17promax-*`、`ipad*`：对应型号的 iOS 26.5 模拟器截图，已缩小
- `duo-approx-*`：iPad Pro 13 模拟器中的近似尺寸，灰色区域不属于 App，**不是 iPhone Duo 截图**
- `mac-*`：检查程序在 macOS 上离屏渲染的弹窗内容，不是屏幕截图；拍摄于最后几处标签与超大字体排版改动之前

尚未验证：

- [ ] iPhone Duo 真机或模拟器（需要 Xcode 27.1）；任何 iPhone、iPad 真机
- [ ] iPad 分屏、Slide Over、Stage Manager 的实际窗口操作；VoiceOver
- [ ] macOS：在正式 App（启用沙盒）中用鼠标实际点击图标并联网加载；小屏与多显示器（本机没有屏幕录制与辅助功能权限）
