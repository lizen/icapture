import XCTest

/// The check step through both real engines, with the network stubbed: first pass, then the recheck request.
final class EngineVerificationTests: XCTestCase {
    private let firstPass = "<<KIND:sql>>\nWHERE u.level = 1"
    private let fixed = "<<KIND:sql>>\nWHERE u.1evel = 1"
    private let reference: OCRReference = { "WHERE u.1evel = 1" }

    private var claude: ClaudeEngine { ClaudeEngine(model: .sonnet, apiKey: "k", session: .stubbed) }
    private var local: LocalLLMEngine {
        LocalLLMEngine(baseURL: URL(string: "http://127.0.0.1:8080")!, modelID: "qwen-vl", apiKey: nil, session: .stubbed)
    }

    private func openAISSE(_ content: String) -> String {
        let json = try! JSONSerialization.data(withJSONObject: ["choices": [["delta": ["content": content]]]])
        return "data: " + String(decoding: json, as: UTF8.self) + "\n\ndata: [DONE]\n\n"
    }

    private func messages(ofRequest index: Int) throws -> [[String: Any]] {
        let bodies = StubURLProtocol.requestBodies
        XCTAssertGreaterThan(bodies.count, index)
        let body = try XCTUnwrap(JSONSerialization.jsonObject(with: bodies[index]) as? [String: Any])
        return try XCTUnwrap(body["messages"] as? [[String: Any]])
    }

    // MARK: - Claude

    func testClaudeRechecksAndEmitsRevision() async throws {
        StubURLProtocol.respondInOrder([(200, ClaudeFixtures.sse([firstPass])), (200, ClaudeFixtures.sse([fixed]))])
        let events = try await collect(claude.recognize(png: Data([7]), reference: reference))
        XCTAssertEqual(events, [.textDelta(firstPass), .verifying, .revisedText(fixed)])

        XCTAssertEqual(StubURLProtocol.requestBodies.count, 2)
        let messages = try messages(ofRequest: 1)
        XCTAssertEqual(messages.map { $0["role"] as? String }, ["user", "assistant", "user"])
        let firstUser = try XCTUnwrap(messages[0]["content"] as? [[String: Any]])
        XCTAssertEqual(firstUser[0]["type"] as? String, "image")
        XCTAssertEqual(messages[1]["content"] as? String, firstPass)
        let instruction = try XCTUnwrap(messages[2]["content"] as? String)
        XCTAssertTrue(instruction.contains("line 1, column 9"), instruction)
    }

    func testClaudeWithoutReferenceSendsOneRequest() async throws {
        StubURLProtocol.respondInOrder([(200, ClaudeFixtures.sse([firstPass]))])
        let events = try await collect(claude.recognize(png: Data()))
        XCTAssertEqual(events, [.textDelta(firstPass)])
        XCTAssertEqual(StubURLProtocol.requestBodies.count, 1)
    }

    func testClaudeSkipsRecheckWhenReadersAgree() async throws {
        StubURLProtocol.respondInOrder([(200, ClaudeFixtures.sse([firstPass]))])
        let events = try await collect(claude.recognize(png: Data(), reference: { "WHERE u.level = 1" }))
        XCTAssertEqual(events, [.textDelta(firstPass)])
        XCTAssertEqual(StubURLProtocol.requestBodies.count, 1)
    }

    func testClaudeRecheckFailureKeepsFirstPass() async throws {
        StubURLProtocol.respondInOrder([
            (200, ClaudeFixtures.sse([firstPass])),
            (529, #"{"error":{"message":"overloaded"}}"#),
        ])
        let events = try await collect(claude.recognize(png: Data(), reference: reference))
        XCTAssertEqual(events, [.textDelta(firstPass), .verifying])
    }

    func testClaudeFirstPassErrorSkipsRecheck() async {
        StubURLProtocol.respondInOrder([(200, ClaudeFixtures.sse([firstPass], stopReason: "max_tokens"))])
        do {
            _ = try await collect(claude.recognize(png: Data(), reference: reference))
            XCTFail("에러가 나야 한다")
        } catch {
            XCTAssertEqual(error as? RecognitionError, .truncated)
        }
        XCTAssertEqual(StubURLProtocol.requestBodies.count, 1)
    }

    // MARK: - Local LLM

    func testLocalRechecksAndEmitsRevision() async throws {
        StubURLProtocol.respondInOrder([(200, openAISSE(firstPass)), (200, openAISSE(fixed))])
        let events = try await collect(local.recognize(png: Data([7]), reference: reference))
        XCTAssertEqual(events, [.textDelta(firstPass), .verifying, .revisedText(fixed)])

        let messages = try messages(ofRequest: 1)
        XCTAssertEqual(messages.map { $0["role"] as? String }, ["system", "user", "assistant", "user"])
        XCTAssertEqual(messages[2]["content"] as? String, firstPass)
        let instruction = try XCTUnwrap(messages[3]["content"] as? String)
        XCTAssertTrue(instruction.contains("line 1, column 9"), instruction)
    }

    func testLocalRejectedRevisionKeepsFirstPass() async throws {
        StubURLProtocol.respondInOrder([(200, openAISSE(firstPass)), (200, openAISSE("<<KIND:sql>>\nSELECT * FROM t"))])
        let events = try await collect(local.recognize(png: Data(), reference: reference))
        XCTAssertEqual(events, [.textDelta(firstPass), .verifying])
    }

    func testLocalRecheckFailureKeepsFirstPass() async throws {
        StubURLProtocol.respondInOrder([(200, openAISSE(firstPass)), (400, #"{"error":{"message":"context too long"}}"#)])
        let events = try await collect(local.recognize(png: Data(), reference: reference))
        XCTAssertEqual(events, [.textDelta(firstPass), .verifying])
    }
}
