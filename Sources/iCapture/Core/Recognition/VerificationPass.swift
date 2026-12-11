import Foundation

/// The check step that both engines run after their first pass.
/// Where Apple Vision read a look-alike character differently (`ConfusionMarker`), the model gets the image again
/// with that list and rechecks only those characters. The revision is used only when it stays close to the first pass.
enum VerificationPass {
    /// One spot to recheck. `line` and `column` are 1-based, counted in characters, in the transcription body (the KIND tag line not counted).
    struct Target: Equatable, Sendable {
        let line: Int
        let column: Int
        /// The character(s) the first pass wrote at this spot.
        let text: String
        /// The surrounding part of the line with the spot wrapped in ⟦ ⟧.
        let excerpt: String
    }

    /// More spots than this usually means Vision misread the whole capture, so a recheck would mostly be noise.
    static let maxTargets = 30
    /// Characters kept on each side of a spot in `Target.excerpt`.
    static let excerptRadius = 20

    /// The spots to recheck in the first pass. Empty when nothing disagrees or there are too many spots.
    static func targets(firstPassRaw: String, reference: String) -> [Target] {
        let first = KindTagParser.parseComplete(firstPassRaw)
        let ranges = ConfusionMarker.marks(candidate: first.body, reference: reference, kind: first.kind)
        guard !ranges.isEmpty, ranges.count <= maxTargets else { return [] }
        return ranges.compactMap { target(in: first.body, at: $0) }
    }

    /// Whether a revision is safe to show: same line count, lines without a target unchanged (indentation included),
    /// and only a few characters changed. A model that rewrites more than it was asked to is more likely to have broken something than fixed it.
    static func accepts(firstPassRaw: String, revisedRaw: String, targets: [Target]) -> Bool {
        let first = KindTagParser.parseComplete(firstPassRaw).body
        let revised = KindTagParser.parseComplete(revisedRaw).body
        let firstLines = lines(first)
        let revisedLines = lines(revised)
        guard !revised.isEmpty, firstLines.count == revisedLines.count else { return false }
        let targetLines = Set(targets.map(\.line))
        for (index, line) in firstLines.enumerated() where !targetLines.contains(index + 1) {
            if line != revisedLines[index] { return false }
        }
        let added = TextDiff.changedRanges(from: first, to: revised).reduce(0) { $0 + $1.length }
        let removed = TextDiff.changedRanges(from: revised, to: first).reduce(0) { $0 + $1.length }
        let budget = max(4, targets.count * 2)
        return added <= budget && removed <= budget
    }

    /// Runs the check step after a finished first pass. Emits `.verifying`, then `.revisedText` when the revision is accepted.
    /// A failed recheck keeps the first pass and ends quietly. Only cancellation is rethrown.
    /// `recheck` sends the follow-up request with the given instruction and returns the full raw reply.
    static func run(
        firstPassRaw: String,
        reference: OCRReference?,
        into continuation: AsyncThrowingStream<RecognitionEvent, Error>.Continuation,
        recheck: (_ instruction: String) async throws -> String
    ) async throws {
        guard let reference, let referenceText = await reference() else { return }
        try Task.checkCancellation()
        let targets = targets(firstPassRaw: firstPassRaw, reference: referenceText)
        guard !targets.isEmpty else { return }

        continuation.yield(.verifying)
        let revisedRaw: String
        do {
            revisedRaw = try await recheck(RecognitionPrompt.verifyInstruction(targets: targets))
        } catch {
            try Task.checkCancellation()
            if (error as? URLError)?.code == .cancelled || error is CancellationError { throw CancellationError() }
            return
        }
        try Task.checkCancellation()
        if accepts(firstPassRaw: firstPassRaw, revisedRaw: revisedRaw, targets: targets) {
            continuation.yield(.revisedText(revisedRaw))
        }
    }

    private static func target(in body: String, at range: NSRange) -> Target? {
        guard let swiftRange = Range(range, in: body) else { return nil }
        let lineStart = body[..<swiftRange.lowerBound].lastIndex(of: "\n").map { body.index(after: $0) } ?? body.startIndex
        let lineEnd = body[swiftRange.upperBound...].firstIndex(of: "\n") ?? body.endIndex
        let line = body[..<swiftRange.lowerBound].reduce(1) { $1 == "\n" ? $0 + 1 : $0 }
        let column = body.distance(from: lineStart, to: swiftRange.lowerBound) + 1

        let before = body[lineStart..<swiftRange.lowerBound].suffix(excerptRadius)
        let after = body[swiftRange.upperBound..<lineEnd].prefix(excerptRadius)
        let text = String(body[swiftRange])
        return Target(line: line, column: column, text: text, excerpt: "\(before)⟦\(text)⟧\(after)")
    }

    /// Lines of a body, ignoring trailing empty lines.
    private static func lines(_ body: String) -> [Substring] {
        var lines = body.split(separator: "\n", omittingEmptySubsequences: false)
        while lines.last?.isEmpty == true { lines.removeLast() }
        return lines
    }
}
