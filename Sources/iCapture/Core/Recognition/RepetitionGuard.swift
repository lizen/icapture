/// Finds a block of lines that a model keeps writing over and over at the end of its output and cuts it back to one copy.
/// Vision models decoding greedily (temperature 0) can fall into such a loop near the end of a screenshot, usually where
/// two similar paragraphs sit next to each other, and then repeat the same paragraph until `max_tokens` runs out.
///
/// Works on whole lines: a "unit" is the last 1…`maxUnitLines` complete lines, and a loop is that unit repeated
/// back to back at least `minCopies` times. Only the first copy is kept.
enum RepetitionGuard {
    enum Strictness: Sendable {
        /// While the response streams in or after it ends normally. Only long units count, so that a screenshot that really shows
        /// the same short line several times (identical log lines, empty table rows, `NULL` cells) is never cut.
        case normal
        /// After the response hit `max_tokens`. A screenshot's text does not normally get that long, so short units count too.
        case truncated
    }

    static let maxUnitLines = 40
    static let minCopies = 3
    /// Letters and digits a unit needs, per strictness.
    static let normalMinAlphanumerics = 80
    static let truncatedMinAlphanumerics = 4

    /// Returns `raw` cut right after the first copy of a trailing loop, with trailing whitespace removed, or nil when there is none.
    /// With `isFinal` false the last line is treated as still being written and is left out of the comparison (and dropped from the result).
    static func trimmedLoop(in raw: String, strictness: Strictness = .normal, isFinal: Bool) -> String? {
        let lines = raw.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)
        // When the response ended, every line is complete. `split` gives a trailing empty element after a final newline; drop it so it
        // doesn't break the alignment of the units.
        var completeCount = isFinal ? lines.count : lines.count - 1
        if isFinal, lines.last?.isEmpty == true { completeCount -= 1 }
        guard completeCount >= minCopies else { return nil }
        let minAlphanumerics = strictness == .normal ? normalMinAlphanumerics : truncatedMinAlphanumerics

        var keepCount: Int?
        for unitLength in 1...min(maxUnitLines, completeCount / minCopies) {
            let unit = lines[(completeCount - unitLength)..<completeCount]
            // Ten copies of a short line would pass the letter count as one "long" unit. The shorter unit is checked on its own.
            guard !isRepetitive(unit) else { continue }
            let alphanumerics = unit.reduce(0) { sum, line in
                sum + line.reduce(0) { $1.isLetter || $1.isNumber ? $0 + 1 : $0 }
            }
            guard alphanumerics >= minAlphanumerics else { continue }

            var copies = 1
            while completeCount - (copies + 1) * unitLength >= 0,
                  lines[(completeCount - (copies + 1) * unitLength)..<(completeCount - copies * unitLength)].elementsEqual(unit) {
                copies += 1
            }
            guard copies >= minCopies else { continue }
            // Lines up to and including the first copy. Different unit lengths can describe the same loop (one paragraph, or two
            // copies of it); keep the shortest result.
            let end = completeCount - (copies - 1) * unitLength
            keepCount = min(keepCount ?? end, end)
        }

        guard let keepCount else { return nil }
        var result = lines[..<keepCount].joined(separator: "\n")
        while result.last?.isWhitespace == true { result.removeLast() }
        return result
    }

    /// Whether `unit` is itself a shorter block of lines repeated, such as the same line ten times.
    private static func isRepetitive(_ unit: ArraySlice<Substring>) -> Bool {
        let count = unit.count
        return (1..<max(count, 1)).contains { period in
            count % period == 0 && unit.indices.dropFirst(period).allSatisfy { unit[$0] == unit[$0 - period] }
        }
    }
}
