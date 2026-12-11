import XCTest

final class RepetitionGuardTests: XCTestCase {
    /// About 100 letters, long enough to count as a loop while streaming.
    private let paragraph = "The script supports only one body file. So the script sends a single file's content as the body of the email."

    func testCutsTrailingParagraphLoopToOneCopy() {
        let raw = "<<KIND:other>>\nIntro line\n\n" + String(repeating: paragraph + "\n\n", count: 4) + "The scr"
        XCTAssertEqual(RepetitionGuard.trimmedLoop(in: raw, isFinal: false), "<<KIND:other>>\nIntro line\n\n" + paragraph)
    }

    func testCutsLoopOfSeveralLines() {
        let block = "SELECT customer_id, order_date, total FROM orders o\nWHERE o.status = 'SHIPPED' AND o.region = 'SEOUL' ORDER BY total DESC\n"
        let raw = "<<KIND:sql>>\n-- head\n" + String(repeating: block, count: 3)
        XCTAssertEqual(RepetitionGuard.trimmedLoop(in: raw, isFinal: true), "<<KIND:sql>>\n-- head\n" + block.dropLast())
    }

    func testTwoCopiesAreNotALoop() {
        let raw = "x\n" + paragraph + "\n" + paragraph + "\n"
        XCTAssertNil(RepetitionGuard.trimmedLoop(in: raw, isFinal: true))
    }

    func testLoopInTheMiddleIsLeftAlone() {
        let raw = String(repeating: paragraph + "\n", count: 3) + "A different last line\n"
        XCTAssertNil(RepetitionGuard.trimmedLoop(in: raw, isFinal: true))
    }

    func testShortRepeatedLinesAreKeptUnlessTruncated() {
        let raw = "<<KIND:table>>\n| id | value |\n|---|---|\n" + String(repeating: "| NULL | NULL |\n", count: 6)
        XCTAssertNil(RepetitionGuard.trimmedLoop(in: raw, isFinal: true))
        XCTAssertNil(RepetitionGuard.trimmedLoop(in: raw, isFinal: false))
        XCTAssertEqual(
            RepetitionGuard.trimmedLoop(in: raw + "| NU", strictness: .truncated, isFinal: false),
            "<<KIND:table>>\n| id | value |\n|---|---|\n| NULL | NULL |")
    }

    func testManyCopiesOfAShortLineDoNotAddUpToALongUnit() {
        let raw = "<<KIND:log>>\nERROR boot\n" + String(repeating: "WARN retry\n", count: 30)
        XCTAssertNil(RepetitionGuard.trimmedLoop(in: raw, isFinal: true))
        XCTAssertEqual(RepetitionGuard.trimmedLoop(in: raw + "WA", strictness: .truncated, isFinal: false), "<<KIND:log>>\nERROR boot\nWARN retry")
    }

    func testBlankAndPunctuationOnlyLinesNeverCount() {
        let raw = "abc\n" + String(repeating: "}\n\n---\n", count: 10)
        XCTAssertNil(RepetitionGuard.trimmedLoop(in: raw, strictness: .truncated, isFinal: true))
    }

    func testUnfinishedLastLineIsIgnoredWhileStreaming() {
        // Only two complete copies so far; the third is still being written.
        let raw = paragraph + "\n" + paragraph + "\n" + paragraph
        XCTAssertNil(RepetitionGuard.trimmedLoop(in: raw, isFinal: false))
        XCTAssertEqual(RepetitionGuard.trimmedLoop(in: raw, isFinal: true), paragraph)
    }

    func testShortTextIsSafe() {
        for raw in ["", "a", "a\n", "a\nb", "\n\n\n"] {
            XCTAssertNil(RepetitionGuard.trimmedLoop(in: raw, strictness: .truncated, isFinal: true), raw.debugDescription)
            XCTAssertNil(RepetitionGuard.trimmedLoop(in: raw, isFinal: false), raw.debugDescription)
        }
    }
}
