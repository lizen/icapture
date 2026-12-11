import XCTest

final class VerificationPassTests: XCTestCase {
    private let firstPass = "<<KIND:sql>>\nSELECT 1\nWHERE u.level = 1"
    private let reference = "SELECT 1\nWHERE u.1evel = 1"
    private let fixed = "<<KIND:sql>>\nSELECT 1\nWHERE u.1evel = 1"

    // MARK: - targets

    func testTargetsPointAtDisagreeingLookAlike() {
        let targets = VerificationPass.targets(firstPassRaw: firstPass, reference: reference)
        XCTAssertEqual(targets, [.init(line: 2, column: 9, text: "l", excerpt: "WHERE u.⟦l⟧evel = 1")])
    }

    func testNoTargetsWhenReadersAgree() {
        XCTAssertEqual(VerificationPass.targets(firstPassRaw: firstPass, reference: "SELECT 1\nWHERE u.level = 1"), [])
    }

    func testNoTargetsForNonLookAlikeDifferences() {
        XCTAssertEqual(VerificationPass.targets(firstPassRaw: "<<KIND:other>>\ncat", reference: "cut"), [])
    }

    func testExcerptIsTrimmedAroundTheSpot() {
        let line = String(repeating: "a", count: 30) + "O" + String(repeating: "b", count: 30)
        let targets = VerificationPass.targets(firstPassRaw: "<<KIND:other>>\n" + line,
                                               reference: line.replacingOccurrences(of: "O", with: "0"))
        XCTAssertEqual(targets.count, 1)
        XCTAssertEqual(targets.first?.column, 31)
        XCTAssertEqual(targets.first?.excerpt,
                       String(repeating: "a", count: 20) + "⟦O⟧" + String(repeating: "b", count: 20))
    }

    func testTooManyTargetsSkipsTheCheck() {
        func pair(_ count: Int) -> (String, String) {
            (Array(repeating: "la", count: count).joined(separator: " "),
             Array(repeating: "1a", count: count).joined(separator: " "))
        }
        let (atLimit, atLimitReference) = pair(VerificationPass.maxTargets)
        XCTAssertEqual(VerificationPass.targets(firstPassRaw: "<<KIND:other>>\n" + atLimit, reference: atLimitReference).count,
                       VerificationPass.maxTargets)
        let (over, overReference) = pair(VerificationPass.maxTargets + 1)
        XCTAssertEqual(VerificationPass.targets(firstPassRaw: "<<KIND:other>>\n" + over, reference: overReference), [])
    }

    // MARK: - accepts

    private var targets: [VerificationPass.Target] {
        VerificationPass.targets(firstPassRaw: firstPass, reference: reference)
    }

    func testAcceptsSmallFixOnTargetLine() {
        XCTAssertTrue(VerificationPass.accepts(firstPassRaw: firstPass, revisedRaw: fixed, targets: targets))
    }

    func testAcceptsUnchangedRevision() {
        XCTAssertTrue(VerificationPass.accepts(firstPassRaw: firstPass, revisedRaw: firstPass, targets: targets))
    }

    func testRejectsChangeOnLineWithoutTarget() {
        let revised = "<<KIND:sql>>\nSELECT 2\nWHERE u.1evel = 1"
        XCTAssertFalse(VerificationPass.accepts(firstPassRaw: firstPass, revisedRaw: revised, targets: targets))
    }

    func testRejectsIndentationChangeOnLineWithoutTarget() {
        let revised = "<<KIND:sql>>\n  SELECT 1\nWHERE u.1evel = 1"
        XCTAssertFalse(VerificationPass.accepts(firstPassRaw: firstPass, revisedRaw: revised, targets: targets))
    }

    func testRejectsDifferentLineCount() {
        let revised = "<<KIND:sql>>\nSELECT 1 WHERE u.1evel = 1"
        XCTAssertFalse(VerificationPass.accepts(firstPassRaw: firstPass, revisedRaw: revised, targets: targets))
    }

    func testRejectsRewriteOfTargetLine() {
        let revised = "<<KIND:sql>>\nSELECT 1\nWHERE customer.status = 1"
        XCTAssertFalse(VerificationPass.accepts(firstPassRaw: firstPass, revisedRaw: revised, targets: targets))
    }

    func testRejectsEmptyRevision() {
        XCTAssertFalse(VerificationPass.accepts(firstPassRaw: firstPass, revisedRaw: "<<KIND:sql>>\n", targets: targets))
    }

    func testIgnoresTrailingNewlineDifference() {
        XCTAssertTrue(VerificationPass.accepts(firstPassRaw: firstPass, revisedRaw: fixed + "\n", targets: targets))
    }

    // MARK: - prompt

    func testVerifyInstructionListsEachTarget() {
        let instruction = RecognitionPrompt.verifyInstruction(targets: targets)
        XCTAssertTrue(instruction.contains(#"- line 2, column 9: "l" in "WHERE u.⟦l⟧evel = 1""#), instruction)
        XCTAssertTrue(instruction.contains("KIND tag line first"))
    }

    // MARK: - run

    private func run(
        reference: OCRReference?,
        recheck: (String) async throws -> String
    ) async throws -> (events: [RecognitionEvent], instructions: [String]) {
        let (stream, continuation) = AsyncThrowingStream<RecognitionEvent, Error>.makeStream()
        var instructions: [String] = []
        try await VerificationPass.run(firstPassRaw: firstPass, reference: reference, into: continuation) { instruction in
            instructions.append(instruction)
            return try await recheck(instruction)
        }
        continuation.finish()
        return (try await collect(stream), instructions)
    }

    func testRunEmitsVerifyingThenAcceptedRevision() async throws {
        let reference = reference
        let fixed = fixed
        let result = try await run(reference: { reference }) { _ in fixed }
        XCTAssertEqual(result.events, [.verifying, .revisedText(fixed)])
        XCTAssertEqual(result.instructions.count, 1)
    }

    func testRunWithoutReferenceDoesNothing() async throws {
        let result = try await run(reference: nil) { _ in XCTFail("호출되면 안 된다"); return "" }
        XCTAssertEqual(result.events, [])
    }

    func testRunWithFailedOCRDoesNothing() async throws {
        let result = try await run(reference: { nil }) { _ in XCTFail("호출되면 안 된다"); return "" }
        XCTAssertEqual(result.events, [])
    }

    func testRunWithoutDisagreementDoesNothing() async throws {
        let result = try await run(reference: { "SELECT 1\nWHERE u.level = 1" }) { _ in XCTFail("호출되면 안 된다"); return "" }
        XCTAssertEqual(result.events, [])
    }

    func testRunKeepsFirstPassWhenRecheckFails() async throws {
        let reference = reference
        let result = try await run(reference: { reference }) { _ in throw RecognitionError.http(status: 529, message: "overloaded") }
        XCTAssertEqual(result.events, [.verifying])
    }

    func testRunDropsRejectedRevision() async throws {
        let reference = reference
        let result = try await run(reference: { reference }) { _ in "<<KIND:sql>>\nsomething else entirely" }
        XCTAssertEqual(result.events, [.verifying])
    }

    func testRunRethrowsCancellation() async {
        let reference = reference
        do {
            _ = try await run(reference: { reference }) { _ in throw URLError(.cancelled) }
            XCTFail("취소가 다시 던져져야 한다")
        } catch {
            XCTAssertTrue(error is CancellationError, "\(error)")
        }
    }
}
