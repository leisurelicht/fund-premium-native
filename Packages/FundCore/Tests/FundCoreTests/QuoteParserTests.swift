import Foundation
import XCTest
@testable import FundCore

final class QuoteParserTests: XCTestCase {
    func testDecodesGB18030AndMapsFields() throws {
        let data = Fixture.gb18030(Fixture.quoteLine())
        XCTAssertNil(String(data: data, encoding: .utf8), "样例必须是非 UTF-8 编码才有意义")

        let quotes = QuoteParser.parse(try XCTUnwrap(QuoteParser.decode(data)))
        XCTAssertEqual(quotes, [
            Quote(
                code: "513100", name: "纳指ETF", price: 2.142, prevClose: 2.12, open: 2.13,
                change: 0.022, changePct: 1.04, high: 2.15, low: 2.118, amountWan: 35210,
                turnover: 3.21, iopv: 2.05, nav: 2.04, time: "20260105150003"
            ),
        ])
    }

    /// 直接用已知的 GBK 字节核对编码常量，而不是自编自解。
    func testEncodingConstantMatchesKnownBytes() {
        XCTAssertEqual(QuoteParser.decode(Data([0xC4, 0xC9, 0xD6, 0xB8])), "纳指")
    }

    func testParsesMultipleLinesAndDropsShortOrEmptyOnes() {
        let text = Fixture.quoteLine(code: "513100")
            + "v_pv_none_match=\"1\";\n"
            + "v_sh000000=\"\";\n"
            + Fixture.quoteLine(code: "513500", fieldCount: 39)
            + Fixture.quoteLine(code: "159501")
        XCTAssertEqual(QuoteParser.parse(text).map(\.code), ["513100", "159501"])
        XCTAssertTrue(QuoteParser.parse("").isEmpty)
        XCTAssertTrue(QuoteParser.parse("<html>;a=b;</html>").isEmpty)
    }

    func testIOPVFallsBackToNAV() {
        for invalid in ["", "0.5", "0", "abc"] {
            let quote = QuoteParser.parse(Fixture.quoteLine(iopv: invalid)).first
            XCTAssertNil(quote?.iopv)
            XCTAssertEqual(quote?.reference.label, "净值 NAV")
            XCTAssertEqual(quote?.reference.value, 2.04, "IOPV=\(invalid)")
        }
        XCTAssertEqual(QuoteParser.parse(Fixture.quoteLine(iopv: "0.51")).first?.iopv, 0.51)
    }

    func testMissingCurrencyOrNumbersBecomeNil() {
        let quote = QuoteParser.parse(Fixture.quoteLine(price: "", fieldCount: 40)).first
        XCTAssertNotNil(quote)
        XCTAssertNil(quote?.price)
        XCTAssertNil(quote?.iopv)
        XCTAssertNil(quote?.nav)
    }

    func testQuoteTimeAndInvalidValues() throws {
        let line = Fixture.quoteLine(price: "1e999", iopv: "0", nav: "-1")
        let quote = try XCTUnwrap(QuoteParser.parse(line).first)
        XCTAssertNil(quote.price)
        XCTAssertNil(quote.reference.value)
        XCTAssertEqual(quote.timestamp, "2026-01-05 15:00:03")
        for time in ["", "20260230150000", "20260105250000", "not-a-time"] {
            XCTAssertNil(ShanghaiTime.quoteTimestamp(time))
        }
        XCTAssertNil(ShanghaiTime.snapshotDay("2026-02-29"))
        XCTAssertTrue(QuoteParser.parse(String(line.dropLast(3))).isEmpty)
    }

    func testPricesRequireWholePositiveNumbersButAmountsAllowSuffixes() throws {
        for raw in ["2.05bad", "0", "-1", "1e999", "2.0.1", "2e"] {
            let row = Fixture.quoteLine(price: raw, iopv: raw, nav: raw, amountWan: "123万")
            let quote = try XCTUnwrap(QuoteParser.parse(row).first)
            XCTAssertNil(quote.price)
            XCTAssertNil(quote.iopv)
            XCTAssertNil(quote.nav)
            XCTAssertEqual(quote.amountWan, 123)
        }
    }

    func testLeadingNumberMatchesParseFloat() {
        XCTAssertEqual(QuoteParser.leadingNumber(" 12.5abc"), 12.5)
        XCTAssertEqual(QuoteParser.leadingNumber("-.5"), -0.5)
        XCTAssertEqual(QuoteParser.leadingNumber("3."), 3)
        XCTAssertEqual(QuoteParser.leadingNumber("1e3"), 1000)
        for text in ["", "-", "abc", "nan"] { XCTAssertNil(QuoteParser.leadingNumber(text)) }
    }
}
