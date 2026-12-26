import Foundation

public struct DeterministicOutput: Equatable, Sendable {
    public var text: String
    public var fillersRemoved: Int
    public var dictionaryHits: Int
    public var snippetUsed: String?

    public init(
        text: String,
        fillersRemoved: Int = 0,
        dictionaryHits: Int = 0,
        snippetUsed: String? = nil
    ) {
        self.text = text
        self.fillersRemoved = fillersRemoved
        self.dictionaryHits = dictionaryHits
        self.snippetUsed = snippetUsed
    }
}

public enum DeterministicTextProcessor {
    private static let latinFillerWords: Set<String> = [
        "um", "uh", "erm", "hmm", "ah"
    ]

    private static let devanagariFillers: [String] = [
        "अ-अ-अ", "अ-अ", "उम्म"
    ]

    private static let snippetCommandPrefixes: [String] = [
        "insert snippet ",
        "expand snippet ",
        "use snippet ",
        "insert ",
        "expand ",
        "snippet ",
        "paste "
    ]

    private static let periodGuardPrecedingWords: Set<String> = [
        "a", "an", "the", "this", "that", "same", "time", "grace", "trial",
        "waiting", "pay", "billing", "notice", "first", "second", "third",
        "fourth", "last", "next", "long", "short", "entire", "whole", "brief",
        "testing", "review", "cooling", "lock", "hold", "busy", "peak", "off",
        "quiet", "slow", "growth", "recovery", "training", "study", "work",
        "class", "math", "english", "science", "history", "each", "every",
        "per", "during", "over", "for", "within", "one", "two", "three"
    ]

    private static let commaGuardPrecedingWords: Set<String> = [
        "a", "an", "the", "missing", "extra", "trailing", "leading", "oxford",
        "add", "remove", "delete", "put", "with", "without"
    ]

    private static let trailingScratchPhrases: [String] = [
        "scratch that",
        "delete that",
        "forget that",
        "never mind that"
    ]

    // MARK: - Main Pipeline

    public static func process(
        text: String,
        dictionary: [DictionaryEntry],
        snippets: [SnippetEntry],
        context: AppContextSnapshot,
        stripFillers: Bool,
        autoPunctuate: Bool,
        clipboardText: String? = nil
    ) -> DeterministicOutput {
        let initial = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !initial.isEmpty else {
            return DeterministicOutput(text: "")
        }

        // 1. Snippet voice trigger expansion (instant return, 0ms LLM)
        if let expanded = matchAndExpandSnippet(
            input: initial,
            snippets: snippets,
            context: context,
            clipboardText: clipboardText
        ) {
            return DeterministicOutput(
                text: expanded.text,
                fillersRemoved: 0,
                dictionaryHits: 0,
                snippetUsed: expanded.trigger
            )
        }

        var working = initial

        // 2. Self-correction phrase handling
        working = applySelfCorrections(working)

        // 3. Filler stripping (Unicode-safe word boundaries)
        var fillersRemoved = 0
        if stripFillers {
            let stripped = removeFillers(working)
            working = stripped.text
            fillersRemoved = stripped.count
        }

        // 4. Spoken punctuation
        if autoPunctuate {
            working = applySpokenPunctuation(working)
        }

        // 5. Custom dictionary replacements (longest-first, Unicode-safe, non-overlapping)
        let dictResult = applyDictionary(working, entries: dictionary)
        working = dictResult.text

        // 6. Missing space after punctuation & whitespace/capitalization cleanup
        working = normalizeWhitespaceAndCapitalization(working)

        return DeterministicOutput(
            text: working,
            fillersRemoved: fillersRemoved,
            dictionaryHits: dictResult.hits,
            snippetUsed: nil
        )
    }

    // MARK: - Style Resolution

    public static func resolveStyleProfile(
        for context: AppContextSnapshot,
        profiles: [StyleProfile]
    ) -> StyleProfile {
        let enabled = profiles.filter { $0.isEnabled }
        let bundleLower = context.bundleID.lowercased()
        let appLower = context.appName.lowercased()

        // Prefer explicit bundle ID match first
        if !bundleLower.isEmpty,
           let bundleMatch = enabled.first(where: { profile in
               !profile.isDefault && profile.matchBundleIDs.contains {
                   !$0.isEmpty && bundleLower.contains($0.lowercased())
               }
           }) {
            return bundleMatch
        }

        // Then keyword match
        if !bundleLower.isEmpty || !appLower.isEmpty,
           let keywordMatch = enabled.first(where: { profile in
               !profile.isDefault && profile.matches(bundleID: context.bundleID, appName: context.appName)
           }) {
            return keywordMatch
        }

        if let defaultProfile = enabled.first(where: { $0.isDefault }) {
            return defaultProfile
        }

        if let first = profiles.first {
            return first
        }

        return StyleProfile(name: "Natural", isDefault: true)
    }

    // MARK: - Whisper Initial Prompt

    private static let contextStopWords: Set<String> = [
        "untitled", "chrome", "safari", "firefox", "brave", "window", "document", "new", "tab",
        "the", "this", "that", "with", "from", "for", "and", "but", "not", "you", "your",
        "have", "has", "had", "was", "were", "are", "can", "will", "just", "like", "what",
        "when", "where", "how", "why", "who", "all", "one", "two", "home", "settings", "file",
        "edit", "view", "help", "inbox", "messages", "notes", "search", "open", "close", "save"
    ]

    /// Extracts high-signal proper nouns and code/file identifiers from the active window title,
    /// selected text, and trailing surrounding text so Whisper gets project-specific words right.
    public static func extractContextTerms(from context: AppContextSnapshot, maxTerms: Int = 6) -> [String] {
        guard maxTerms > 0 else { return [] }
        let surroundingTail = context.surroundingText.count > 600
            ? String(context.surroundingText.suffix(600))
            : context.surroundingText
        let sources = [context.windowTitle, context.selectedText, surroundingTail]

        var seen = Set<String>()
        var results: [String] = []

        let trimSet = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "_-.")).inverted
        for source in sources where !source.isEmpty {
            let rawTokens = source.split { $0.isWhitespace || $0.isNewline || "/\\()[]{},:;\"'`<>|!?@#$%^&*+=~".contains($0) }
            for raw in rawTokens {
                let cleaned = raw.trimmingCharacters(in: trimSet)
                guard cleaned.count >= 3, cleaned.count <= 32 else { continue }
                let lower = cleaned.lowercased()
                guard !contextStopWords.contains(lower), !seen.contains(lower) else { continue }
                guard cleaned.contains(where: { $0.isLetter }) else { continue }

                let isCamelOrPascal = cleaned.dropFirst().contains(where: { $0.isUppercase && $0.isASCII })
                let isCodeOrFile = cleaned.contains("_") || cleaned.contains("-") || (cleaned.contains(".") && !cleaned.hasSuffix(".") && !cleaned.hasPrefix("."))
                let isCapitalizedDomain = cleaned.first?.isUppercase == true && cleaned.first?.isASCII == true && cleaned.count >= 4

                if isCamelOrPascal || isCodeOrFile || isCapitalizedDomain {
                    seen.insert(lower)
                    results.append(cleaned)
                    if results.count >= maxTerms {
                        return results
                    }
                }
            }
        }
        return results
    }

    public static func buildWhisperPrompt(
        from dictionary: [DictionaryEntry],
        context: AppContextSnapshot,
        language: DictationLanguage = .englishIN
    ) -> String {
        let maxLen = 195
        let sorted = dictionary
            .filter { !$0.replacement.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            .sorted {
                if $0.isStarred != $1.isStarred { return $0.isStarred && !$1.isStarred }
                if $0.frequencyUsed != $1.frequencyUsed { return $0.frequencyUsed > $1.frequencyUsed }
                return $0.replacement.count < $1.replacement.count
            }

        var seen = Set<String>()
        var terms: [String] = []
        var total = 0

        func appendTerm(_ raw: String) {
            let term = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            let key = term.lowercased()
            guard !term.isEmpty, !seen.contains(key) else { return }
            let addedLen = term.count + (terms.isEmpty ? 0 : 2)
            guard total + addedLen <= 155 else { return }
            seen.insert(key)
            terms.append(term)
            total += addedLen
        }

        if language == .hinglish {
            for cue in ["Haanji", "bhai", "theek hai", "koi baat nahi", "Hinglish"] {
                appendTerm(cue)
            }
        }

        for entry in sorted {
            appendTerm(entry.replacement)
        }

        // Feed active-screen identifiers & proper nouns after starred/dictionary terms.
        for ctxTerm in extractContextTerms(from: context, maxTerms: 6) {
            appendTerm(ctxTerm)
        }

        // Default brand & technical vocabulary so proper nouns stay crisp on Indian English / Hinglish.
        for defaultTerm in ["Hinglish", "WiperFlow", "Wispr Flow", "latency", "accuracy", "Windows", "fn key", "macOS", "Apple Silicon", "GitHub", "Swift"] {
            appendTerm(defaultTerm)
        }

        var prompt = terms.joined(separator: ", ")
        let app = context.appName.trimmingCharacters(in: .whitespacesAndNewlines)
        if !app.isEmpty {
            let suffix = prompt.isEmpty ? "App: \(app)." : ". App: \(app)."
            if prompt.count + suffix.count <= maxLen {
                prompt += suffix
            }
        }
        return String(prompt.prefix(maxLen))
    }

    // MARK: - Auto-Learned Dictionary Suggestion

    public static func suggestCorrection(
        raw: String,
        edited: String
    ) -> (phrase: String, replacement: String)? {
        let rawTokens = tokenizeForDiff(raw)
        let editedTokens = tokenizeForDiff(edited)

        guard rawTokens.count == editedTokens.count, !rawTokens.isEmpty else {
            return nil
        }

        var diffIndex: Int? = nil
        for i in 0..<rawTokens.count {
            if rawTokens[i] != editedTokens[i] {
                if diffIndex != nil {
                    return nil // More than one word changed
                }
                diffIndex = i
            }
        }

        guard let idx = diffIndex else { return nil }
        let phrase = rawTokens[idx]
        let replacement = editedTokens[idx]

        guard phrase.count >= 2, replacement.count >= 2 else { return nil }
        guard !phrase.allSatisfy({ $0.isNumber }), !replacement.allSatisfy({ $0.isNumber }) else {
            return nil
        }
        return (phrase: phrase, replacement: replacement)
    }

    private static func tokenizeForDiff(_ text: String) -> [String] {
        let trimSet = CharacterSet.punctuationCharacters
            .subtracting(CharacterSet(charactersIn: "'.-_"))
        return text
            .split { $0.isWhitespace || $0.isNewline }
            .map { $0.trimmingCharacters(in: trimSet) }
            .filter { !$0.isEmpty }
    }

    // MARK: - 1. Snippet Matching & Expansion

    private static func matchAndExpandSnippet(
        input: String,
        snippets: [SnippetEntry],
        context: AppContextSnapshot,
        clipboardText: String?
    ) -> (trigger: String, text: String)? {
        let enabled = snippets
            .filter { $0.isEnabled && !$0.trigger.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            .sorted { $0.trigger.count > $1.trigger.count }

        guard !enabled.isEmpty else { return nil }

        let trimmedInput = stripEdgeSentencePunctuation(input)
        let normalizedInput = collapseSpaces(trimmedInput).lowercased()

        for snippet in enabled {
            let cleanTrigger = stripEdgeSentencePunctuation(snippet.trigger)
            let normalizedTrigger = collapseSpaces(cleanTrigger).lowercased()
            guard !normalizedTrigger.isEmpty else { continue }

            // Exact trimmed match (case-insensitive)
            if normalizedInput == normalizedTrigger {
                let expanded = expandVariables(
                    in: snippet.expansion,
                    context: context,
                    clipboardText: clipboardText
                )
                return (snippet.trigger, expanded)
            }

            // Prefixed command match: e.g. "insert quick follow up"
            for cmd in snippetCommandPrefixes {
                if normalizedInput == cmd + normalizedTrigger {
                    let expanded = expandVariables(
                        in: snippet.expansion,
                        context: context,
                        clipboardText: clipboardText
                    )
                    return (snippet.trigger, expanded)
                }
            }

            // Suffixed trigger separated by clear punctuation/comma/newline (only for multi-word triggers)
            if normalizedTrigger.contains(" ") {
                if let range = input.range(
                    of: cleanTrigger,
                    options: [.caseInsensitive, .backwards]
                ) {
                    let afterTrimmed = stripEdgeSentencePunctuation(String(input[range.upperBound...]))
                    if afterTrimmed.isEmpty {
                        let beforeRaw = String(input[..<range.lowerBound])
                        let beforeTrimmed = beforeRaw.trimmingCharacters(in: .whitespacesAndNewlines)
                        if let lastChar = beforeTrimmed.last,
                           ",;:.!?\n-—".contains(lastChar) {
                            let expanded = expandVariables(
                                in: snippet.expansion,
                                context: context,
                                clipboardText: clipboardText
                            )
                            let prefix = beforeRaw.trimmingCharacters(in: .whitespaces)
                            return (snippet.trigger, prefix + (prefix.isEmpty ? "" : " ") + expanded)
                        }
                    }
                }
            }
        }
        return nil
    }

    private static func expandVariables(
        in template: String,
        context: AppContextSnapshot,
        clipboardText: String?
    ) -> String {
        let now = Date()
        let dateFormatter = DateFormatter()
        dateFormatter.locale = Locale(identifier: "en_US_POSIX")
        dateFormatter.dateFormat = "MMM d, yyyy"
        let dateStr = dateFormatter.string(from: now)

        let timeFormatter = DateFormatter()
        timeFormatter.locale = Locale(identifier: "en_US_POSIX")
        timeFormatter.dateFormat = "h:mm a"
        let timeStr = timeFormatter.string(from: now)

        var output = template
        output = output.replacingOccurrences(of: "{datetime}", with: "\(dateStr) \(timeStr)")
        output = output.replacingOccurrences(of: "{date}", with: dateStr)
        output = output.replacingOccurrences(of: "{time}", with: timeStr)
        output = output.replacingOccurrences(of: "{clipboard}", with: clipboardText ?? "")
        output = output.replacingOccurrences(of: "{selected}", with: context.selectedText)
        output = output.replacingOccurrences(of: "{app}", with: context.appName)
        return output
    }

    // MARK: - 2. Self-Correction Handling

    private static func applySelfCorrections(_ input: String) -> String {
        var working = input

        // Handle trailing "scratch that" / "delete that" / "forget that"
        let strippedEnd = stripEdgeSentencePunctuation(working)
        let lowerEnd = strippedEnd.lowercased()
        for phrase in trailingScratchPhrases {
            if lowerEnd == phrase {
                return ""
            }
            if lowerEnd.hasSuffix(phrase) {
                let cutOffset = strippedEnd.count - phrase.count
                let cutIdx = strippedEnd.index(strippedEnd.startIndex, offsetBy: cutOffset)
                if cutIdx == strippedEnd.startIndex || !isWordScalar(before: cutIdx, in: strippedEnd) {
                    let prefix = String(strippedEnd[..<cutIdx])
                        .trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: ",;:-—")))
                    return dropTrailingClause(from: prefix)
                }
            }
        }

        // Handle simple numeric/time inline corrections:
        // e.g. "meet at 3 pm, actually 4 pm" -> "meet at 4 pm"
        // e.g. "send 10 files no wait 20 files" -> "send 20 files"
        // Intentionally strict so Hindi/Punjabi/Hinglish prose ("actually main kal aaunga") is never mangled.
        working = applySimpleInlineCorrection(working)
        return working
    }

    private static func dropTrailingClause(from text: String) -> String {
        guard !text.isEmpty else { return "" }
        // First look for a sentence terminator (. ! ? । \n)
        let sentenceBoundaries = CharacterSet(charactersIn: ".!?।\n")
        if let range = text.rangeOfCharacter(from: sentenceBoundaries, options: .backwards) {
            return String(text[..<range.upperBound]).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        // Otherwise look for a clause delimiter (comma / semicolon / em-dash)
        let clauseBoundaries = CharacterSet(charactersIn: ",;—")
        if let range = text.rangeOfCharacter(from: clauseBoundaries, options: .backwards) {
            return String(text[..<range.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return ""
    }

    private static func applySimpleInlineCorrection(_ text: String) -> String {
        let pattern = #"(?i)(?:,\s*|\s+)(?:no,?\s+wait|wait,?\s+no|actually),?\s+([0-9]{1,2}(?::[0-9]{2})?(?:\s*(?:am|pm|a\.m\.|p\.m\.))?)"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return text }

        let nsText = text as NSString
        let matches = regex.matches(in: text, range: NSRange(location: 0, length: nsText.length))
        guard let match = matches.last, match.numberOfRanges >= 2 else { return text }

        let replacementRange = match.range(at: 1)
        let replacementValue = nsText.substring(with: replacementRange)

        let prefix = nsText.substring(to: match.range.location)
        let suffix = nsText.substring(from: match.range.location + match.range.length)

        let targetPattern = #"[0-9]{1,2}(?::[0-9]{2})?(?:\s*(?:am|pm|a\.m\.|p\.m\.))?"#
        guard let targetRegex = try? NSRegularExpression(pattern: targetPattern, options: [.caseInsensitive]) else {
            return text
        }
        let nsPrefix = prefix as NSString
        let targetMatches = targetRegex.matches(in: prefix, range: NSRange(location: 0, length: nsPrefix.length))
        guard let lastTarget = targetMatches.last else {
            return text
        }

        // Only replace when the previous number/time is reasonably close (within 4 words / 32 chars)
        let distance = nsPrefix.length - (lastTarget.range.location + lastTarget.range.length)
        guard distance <= 32 else { return text }

        let updatedPrefix = nsPrefix.replacingCharacters(in: lastTarget.range, with: replacementValue)
        return updatedPrefix + suffix
    }

    // MARK: - 3. Filler Stripping

    private static func removeFillers(_ text: String) -> (text: String, count: Int) {
        var working = text
        var count = 0

        // Devanagari fillers first (exact Unicode-safe boundaries)
        for filler in devanagariFillers {
            let result = removeExactWord(filler, from: working, caseInsensitive: false)
            working = result.text
            count += result.count
        }

        // Spoken conversational filler phrases (with or without commas, e.g. "like you know", ", you know,")
        let fillerPhrases: [String] = [
            #"(?i)\blike,\s*you\s+know\s*,\s*"#,
            #"(?i)(?:^|(?<=\s))like\s+you\s+know(?:\s*,)?(?=\s|$)"#,
            #"(?i),\s*you\s+know\s*,\s*"#,
            #"(?i),\s*you\s+know(?=[.!?\s]|$)"#,
            #"(?i)(?:^|(?<=[\s.!?]))you\s+know\s*,\s*"#,
            #"(?i)\bso,\s*yeah\s*,\s*"#
        ]
        for pattern in fillerPhrases {
            if let regex = try? NSRegularExpression(pattern: pattern) {
                let ns = working as NSString
                let range = NSRange(location: 0, length: ns.length)
                let matches = regex.numberOfMatches(in: working, range: range)
                if matches > 0 {
                    // Preserve a single comma when replacing ", you know, " between two clauses
                    let replacement = pattern.hasPrefix("(?i),\\s*you") ? ", " : " "
                    working = regex.stringByReplacingMatches(in: working, range: range, withTemplate: replacement)
                    count += matches
                }
            }
        }

        // Latin isolated fillers (exact + elongated forms like uhh, ummm, hmmm, ahh)
        let tokens = findWordRanges(in: working)
        var rangesToRemove: [Range<String.Index>] = []

        for range in tokens {
            let lower = working[range].lowercased()
            if isLatinFiller(lower) {
                // Skip hyphenated compounds like "uh-huh" / "um-hm"
                let precededByHyphen = range.lowerBound > working.startIndex && working[working.index(before: range.lowerBound)] == "-"
                let followedByHyphen = range.upperBound < working.endIndex && working[range.upperBound] == "-"
                if !precededByHyphen && !followedByHyphen {
                    rangesToRemove.append(range)
                }
            }
        }

        guard !rangesToRemove.isEmpty else {
            return (working, count)
        }

        // Rebuild removing fillers and orphaned punctuation commas immediately attached to them
        var output = ""
        var cursor = working.startIndex
        for range in rangesToRemove {
            var removeStart = range.lowerBound
            var removeEnd = range.upperBound

            // Absorb trailing comma/space if filler stood as an interjection: "um, hello" -> "hello"
            var scanEnd = removeEnd
            while scanEnd < working.endIndex && (working[scanEnd] == " " || working[scanEnd] == "\t") {
                scanEnd = working.index(after: scanEnd)
            }
            if scanEnd < working.endIndex && working[scanEnd] == "," {
                var afterComma = working.index(after: scanEnd)
                while afterComma < working.endIndex && (working[afterComma] == " " || working[afterComma] == "\t") {
                    afterComma = working.index(after: afterComma)
                }
                removeEnd = afterComma
            } else {
                // Otherwise absorb a preceding comma when filler was bracketed: "hello, um" -> "hello"
                var scanStart = removeStart
                while scanStart > cursor {
                    let prev = working.index(before: scanStart)
                    if working[prev] == " " || working[prev] == "\t" {
                        scanStart = prev
                    } else {
                        break
                    }
                }
                if scanStart > cursor {
                    let prev = working.index(before: scanStart)
                    if working[prev] == "," {
                        removeStart = prev
                    }
                }
            }

            if cursor <= removeStart {
                output.append(contentsOf: working[cursor..<removeStart])
                // Ensure we don't glue two words together when removing a mid-sentence filler
                if !output.isEmpty,
                   let lastChar = output.last,
                   !lastChar.isWhitespace && !lastChar.isNewline && !",.;:!?(".contains(lastChar),
                   removeEnd < working.endIndex,
                   !working[removeEnd].isWhitespace && !working[removeEnd].isNewline && !",.;:!?)".contains(working[removeEnd]) {
                    output.append(" ")
                }
            }
            cursor = max(cursor, removeEnd)
            count += 1
        }
        output.append(contentsOf: working[cursor...])
        return (output, count)
    }

    private static func isLatinFiller(_ lower: String) -> Bool {
        if latinFillerWords.contains(lower) {
            return true
        }
        // Elongated variants: uhh+, umm+, ermm+, hmmm+, ahh+
        guard lower.count >= 2 && lower.count <= 10 else { return false }
        let scalars = Array(lower.unicodeScalars)
        guard scalars.allSatisfy({ $0.value >= 97 && $0.value <= 122 }) else { return false }

        if lower.hasPrefix("u") && lower.dropFirst().allSatisfy({ $0 == "h" }) { return true }
        if lower.hasPrefix("u") && lower.dropFirst().allSatisfy({ $0 == "m" }) { return true }
        if lower.hasPrefix("h") && lower.dropFirst().allSatisfy({ $0 == "m" }) && lower.count >= 3 { return true }
        if lower.hasPrefix("a") && lower.dropFirst().allSatisfy({ $0 == "h" }) && lower.count >= 2 { return true }
        if lower.hasPrefix("er") && lower.dropFirst(2).allSatisfy({ $0 == "m" }) && lower.count >= 3 { return true }
        return false
    }

    private static func removeExactWord(
        _ word: String,
        from text: String,
        caseInsensitive: Bool
    ) -> (text: String, count: Int) {
        let options: String.CompareOptions = caseInsensitive ? [.caseInsensitive] : []
        var matches: [Range<String.Index>] = []
        var searchStart = text.startIndex
        while searchStart < text.endIndex,
              let range = text.range(of: word, options: options, range: searchStart..<text.endIndex) {
            if isBoundaryBefore(range.lowerBound, in: text) && isBoundaryAfter(range.upperBound, in: text) {
                matches.append(range)
            }
            searchStart = range.upperBound
        }
        guard !matches.isEmpty else { return (text, 0) }
        var out = ""
        var cursor = text.startIndex
        for r in matches {
            out.append(contentsOf: text[cursor..<r.lowerBound])
            cursor = r.upperBound
        }
        out.append(contentsOf: text[cursor...])
        return (out, matches.count)
    }

    // MARK: - 4. Spoken Punctuation

    private static func applySpokenPunctuation(_ input: String) -> String {
        var text = input

        // Multi-word unambiguous commands first
        let commands: [(phrase: String, symbol: String, guardSet: Set<String>?)] = [
            ("new paragraph", "\n\n", nil),
            ("new line", "\n", nil),
            ("next line", "\n", nil),
            ("exclamation mark", "!", nil),
            ("exclamation point", "!", nil),
            ("question mark", "?", nil),
            ("full stop", ".", nil),
            ("semicolon", ";", nil),
            ("comma", ",", commaGuardPrecedingWords),
            ("period", ".", periodGuardPrecedingWords)
        ]

        for command in commands {
            text = replaceSpokenCommand(
                command.phrase,
                with: command.symbol,
                guardPrecedingWords: command.guardSet,
                in: text
            )
        }
        return text
    }

    private static func replaceSpokenCommand(
        _ phrase: String,
        with symbol: String,
        guardPrecedingWords: Set<String>?,
        in text: String
    ) -> String {
        var matches: [Range<String.Index>] = []
        var searchStart = text.startIndex

        while searchStart < text.endIndex,
              let range = text.range(of: phrase, options: [.caseInsensitive], range: searchStart..<text.endIndex) {
            defer { searchStart = range.upperBound }

            guard isBoundaryBefore(range.lowerBound, in: text),
                  isBoundaryAfter(range.upperBound, in: text) else {
                continue
            }

            if let guardSet = guardPrecedingWords {
                if let prevWord = precedingWord(before: range.lowerBound, in: text),
                   guardSet.contains(prevWord.lowercased()) {
                    continue
                }
                // For "period", only convert when preceded by content and at end of string,
                // before whitespace+next clause, or before punctuation (avoiding "period of time", "period.")
                if phrase == "period" {
                    let after = text[range.upperBound...].trimmingCharacters(in: .whitespaces)
                    if after.lowercased().hasPrefix("of ")
                        || after.lowercased().hasPrefix("in ")
                        || after.lowercased().hasPrefix("was ")
                        || after.lowercased().hasPrefix("is ")
                        || after.lowercased().hasPrefix("for ") {
                        continue
                    }
                    if range.lowerBound == text.startIndex {
                        continue
                    }
                }
                if phrase == "comma" {
                    if range.lowerBound == text.startIndex {
                        continue
                    }
                }
            }

            matches.append(range)
        }

        guard !matches.isEmpty else { return text }

        var output = ""
        var cursor = text.startIndex
        for range in matches {
            var before = String(text[cursor..<range.lowerBound])
            while before.last == " " || before.last == "\t" {
                before.removeLast()
            }
            output.append(before)
            output.append(symbol)

            var nextCursor = range.upperBound
            if symbol == "\n" || symbol == "\n\n" {
                while nextCursor < text.endIndex && (text[nextCursor] == " " || text[nextCursor] == "\t") {
                    nextCursor = text.index(after: nextCursor)
                }
            } else if nextCursor < text.endIndex,
                      let nextChar = text[nextCursor..<text.endIndex].first,
                      isWordCharacter(nextChar) {
                output.append(" ")
            }
            cursor = nextCursor
        }
        output.append(contentsOf: text[cursor...])
        return output
    }

    // MARK: - 5. Custom Dictionary Replacements

    private static func applyDictionary(
        _ text: String,
        entries: [DictionaryEntry]
    ) -> (text: String, hits: Int) {
        let sorted = entries
            .map { (phrase: $0.phrase.trimmingCharacters(in: .whitespacesAndNewlines),
                    replacement: $0.replacement.trimmingCharacters(in: .whitespacesAndNewlines)) }
            .filter { !$0.phrase.isEmpty && !$0.replacement.isEmpty }
            .sorted { $0.phrase.count > $1.phrase.count }

        guard !sorted.isEmpty else { return (text, 0) }

        struct AcceptedMatch {
            let range: Range<String.Index>
            let replacement: String
        }

        var accepted: [AcceptedMatch] = []
        var hits = 0

        for entry in sorted {
            var searchStart = text.startIndex
            while searchStart < text.endIndex,
                  let range = text.range(of: entry.phrase, options: [.caseInsensitive], range: searchStart..<text.endIndex) {
                defer { searchStart = range.upperBound }

                guard isBoundaryBefore(range.lowerBound, in: text),
                      isBoundaryAfter(range.upperBound, in: text) else {
                    continue
                }

                // Skip overlapping matches from longer phrases already accepted
                let overlaps = accepted.contains { existing in
                    range.lowerBound < existing.range.upperBound && range.upperBound > existing.range.lowerBound
                }
                guard !overlaps else { continue }

                let matchedText = String(text[range])
                if matchedText == entry.replacement {
                    // Reserve range so shorter rules can't touch it, without inflating hits
                    accepted.append(AcceptedMatch(range: range, replacement: entry.replacement))
                } else {
                    accepted.append(AcceptedMatch(range: range, replacement: entry.replacement))
                    hits += 1
                }
            }
        }

        guard !accepted.isEmpty else { return (text, 0) }

        accepted.sort { $0.range.lowerBound < $1.range.lowerBound }
        var output = ""
        var cursor = text.startIndex
        for item in accepted {
            output.append(contentsOf: text[cursor..<item.range.lowerBound])
            output.append(item.replacement)
            cursor = item.range.upperBound
        }
        output.append(contentsOf: text[cursor...])
        return (output, hits)
    }

    // MARK: - 6. Whitespace & Capitalization Cleanup

    private static func normalizeWhitespaceAndCapitalization(_ input: String) -> String {
        // Normalize CRLF -> LF and cap consecutive blank lines to 2 newlines
        var text = input.replacingOccurrences(of: "\r\n", with: "\n")
        text = text.replacingOccurrences(of: "\r", with: "\n")

        // Process line by line to preserve intentional newlines
        let lines = text.components(separatedBy: "\n").map { line -> String in
            var s = insertMissingSpaceAfterSentencePunctuation(line)
            s = collapseSpaces(s)
            // Remove stray spaces before punctuation
            s = s.replacingOccurrences(of: " ,", with: ",")
            s = s.replacingOccurrences(of: " .", with: ".")
            s = s.replacingOccurrences(of: " ?", with: "?")
            s = s.replacingOccurrences(of: " !", with: "!")
            s = s.replacingOccurrences(of: " ;", with: ";")
            s = s.replacingOccurrences(of: " :", with: ":")
            s = s.replacingOccurrences(of: " ।", with: "।")
            // Collapse duplicate punctuation introduced by cleanup (except ellipsis ...)
            s = s.replacingOccurrences(of: ",,", with: ",")
            s = s.replacingOccurrences(of: ",.", with: ".")
            s = s.replacingOccurrences(of: ".,", with: ".")
            return s.trimmingCharacters(in: .whitespaces)
        }

        var joined = lines.joined(separator: "\n")
        while joined.contains("\n\n\n") {
            joined = joined.replacingOccurrences(of: "\n\n\n", with: "\n\n")
        }
        joined = joined.trimmingCharacters(in: .whitespacesAndNewlines)

        // Capitalize sentence starts for ASCII Latin letters only (preserving code-like tokens)
        return capitalizeSentenceStarts(joined)
    }

    private static func insertMissingSpaceAfterSentencePunctuation(_ line: String) -> String {
        guard line.count >= 3 else { return line }
        let chars = Array(line)
        var out: [Character] = []
        out.reserveCapacity(chars.count + 4)

        for i in 0..<chars.count {
            let c = chars[i]
            out.append(c)

            guard i + 1 < chars.count else { continue }
            let next = chars[i + 1]

            // Always separate ! and ? from an immediately glued word letter
            if c == "!" || c == "?" {
                if next.isLetter {
                    out.append(" ")
                }
                continue
            }

            // For '.', insert a space only before an ASCII uppercase letter (e.g. "know.There's", "so.Yeah"),
            // while preserving decimals (3.14), versions (v3.0), IPs (127.0.0.1), filenames (app.swift),
            // domains (github.com), and uppercase acronyms (U.S.A).
            guard c == ".", next.isASCII, next.isUppercase else { continue }
            guard i > 0 else { continue }

            let prev = chars[i - 1]
            if prev == "." || prev.isNumber { continue }

            // Skip single-letter acronym chains like "U.S.A" or "N.Y."
            if prev.isASCII && prev.isUppercase {
                let prevPrevIsBoundary = (i - 2 < 0) || chars[i - 2].isWhitespace || chars[i - 2] == "."
                if prevPrevIsBoundary { continue }
            }

            // Skip tokens that look like URLs or file paths
            var tokenStart = i
            while tokenStart > 0 && !chars[tokenStart - 1].isWhitespace {
                tokenStart -= 1
            }
            let prefixToken = String(chars[tokenStart...i]).lowercased()
            if prefixToken.contains("://") || prefixToken.hasPrefix("www.") || prefixToken.hasPrefix("/") || prefixToken.contains("@") {
                continue
            }

            out.append(" ")
        }

        return String(out)
    }

    private static func capitalizeSentenceStarts(_ text: String) -> String {
        guard !text.isEmpty else { return text }

        var chars = Array(text)
        var shouldCapitalize = true
        var i = 0

        while i < chars.count {
            let c = chars[i]
            if shouldCapitalize {
                if c.isWhitespace || c == "\"" || c == "(" || c == "[" {
                    i += 1
                    continue
                }
                if isAsciiLowercase(c), !looksLikeCodeToken(chars, startingAt: i) {
                    chars[i] = Character(c.uppercased())
                }
                shouldCapitalize = false
            }
            if c == "." || c == "!" || c == "?" || c == "\n" || c == "।" {
                // Avoid capitalizing right after decimal numbers (e.g. 3.14) or abbreviations inside paths
                if c == "." {
                    let prevIsDigit = i > 0 && chars[i - 1].isNumber
                    let nextIsSpaceOrEnd = (i + 1 >= chars.count) || chars[i + 1].isWhitespace || chars[i + 1].isNewline
                    if !prevIsDigit && nextIsSpaceOrEnd {
                        shouldCapitalize = true
                    }
                } else {
                    shouldCapitalize = true
                }
            }
            i += 1
        }

        return String(chars)
    }

    private static func looksLikeCodeToken(_ chars: [Character], startingAt idx: Int) -> Bool {
        var end = idx
        while end < chars.count && !chars[end].isWhitespace && !chars[end].isNewline {
            end += 1
        }
        let token = String(chars[idx..<end])
        if token.hasPrefix("http://") || token.hasPrefix("https://") || token.hasPrefix("/") || token.hasPrefix("@") {
            return true
        }
        if token.contains("_") || token.contains("::") || token.contains("->") {
            return true
        }
        // Preserve camelCase (e.g. "iPhone", "myVar")
        if token.count >= 2 {
            let tail = token.dropFirst()
            if tail.contains(where: { $0.isUppercase && $0.isASCII }) {
                return true
            }
        }
        return false
    }

    // MARK: - Unicode-Safe Boundary Helpers

    private static func isWordCharacter(_ char: Character) -> Bool {
        if char.isLetter || char.isNumber { return true }
        for scalar in char.unicodeScalars {
            if CharacterSet.nonBaseCharacters.contains(scalar) {
                return true
            }
        }
        return false
    }

    private static func isAsciiLowercase(_ char: Character) -> Bool {
        guard char.isASCII, let v = char.asciiValue else { return false }
        return v >= 97 && v <= 122
    }

    private static func isBoundaryBefore(_ index: String.Index, in text: String) -> Bool {
        guard index > text.startIndex else { return true }
        let prev = text[text.index(before: index)]
        return !isWordCharacter(prev)
    }

    private static func isBoundaryAfter(_ index: String.Index, in text: String) -> Bool {
        guard index < text.endIndex else { return true }
        return !isWordCharacter(text[index])
    }

    private static func isWordScalar(before index: String.Index, in text: String) -> Bool {
        !isBoundaryBefore(index, in: text)
    }

    private static func findWordRanges(in text: String) -> [Range<String.Index>] {
        var ranges: [Range<String.Index>] = []
        var i = text.startIndex
        while i < text.endIndex {
            while i < text.endIndex && !isWordCharacter(text[i]) {
                i = text.index(after: i)
            }
            let start = i
            while i < text.endIndex && isWordCharacter(text[i]) {
                i = text.index(after: i)
            }
            if start < i {
                ranges.append(start..<i)
            }
        }
        return ranges
    }

    private static func precedingWord(before index: String.Index, in text: String) -> String? {
        var end = index
        while end > text.startIndex {
            let prev = text.index(before: end)
            if text[prev].isWhitespace || text[prev] == "\t" {
                end = prev
            } else {
                break
            }
        }
        var start = end
        while start > text.startIndex {
            let prev = text.index(before: start)
            if isWordCharacter(text[prev]) {
                start = prev
            } else {
                break
            }
        }
        guard start < end else { return nil }
        return String(text[start..<end])
    }

    private static func stripEdgeSentencePunctuation(_ text: String) -> String {
        let trimChars = CharacterSet.whitespacesAndNewlines
            .union(CharacterSet(charactersIn: ".,!?;:।"))
        return text.trimmingCharacters(in: trimChars)
    }

    private static func collapseSpaces(_ text: String) -> String {
        var result = ""
        result.reserveCapacity(text.count)
        var lastWasSpace = false
        for char in text {
            if char == " " || char == "\t" {
                if !lastWasSpace {
                    result.append(" ")
                    lastWasSpace = true
                }
            } else {
                result.append(char)
                lastWasSpace = false
            }
        }
        return result
    }
}
