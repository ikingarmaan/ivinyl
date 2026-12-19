import Foundation

enum PhoneticLyricAligner {
    struct TimedLRCInput {
        let lines: [LyricLine]
        let isWordSynced: Bool
    }

    // MARK: - Word Span & Syllable Helpers

    /// Extracts exact UTF-16 word ranges inside `text` so rendering preserves ligatures, conjuncts, and RTL shaping.
    static func extractWordRanges(in text: String) -> [(word: String, utf16Start: Int, utf16Length: Int)] {
        guard !text.isEmpty else { return [] }
        let ns = text as NSString
        var out: [(String, Int, Int)] = []
        var tokenStart: Int? = nil

        for idx in 0..<ns.length {
            let cu = ns.character(at: idx)
            let isSpace = cu == 0x20 || cu == 0x09 || cu == 0x0A || cu == 0x0D || cu == 0xA0
                || (0x2000...0x200A).contains(cu) || cu == 0x202F || cu == 0x205F || cu == 0x3000
            if isSpace {
                if let s = tokenStart, idx > s {
                    let sub = ns.substring(with: NSRange(location: s, length: idx - s))
                    out.append((sub, s, idx - s))
                    tokenStart = nil
                }
            } else if tokenStart == nil {
                tokenStart = idx
            }
        }
        if let s = tokenStart, ns.length > s {
            let sub = ns.substring(with: NSRange(location: s, length: ns.length - s))
            out.append((sub, s, ns.length - s))
        }
        return out
    }

    /// Estimates spoken vocal weight (rough syllable count + pause weight) for natural word timing.
    static func vocalWeight(of word: String) -> Double {
        var vowels = 0
        var letters = 0
        var prevWasVowel = false

        for scalar in word.unicodeScalars {
            let v = scalar.value
            let isAsciiLetter = (0x41...0x5A).contains(v) || (0x61...0x7A).contains(v)
            let isAsciiVowel = isAsciiLetter && "aeiouyAEIOUY".unicodeScalars.contains(scalar)
            let isDevaConsonant = (0x0915...0x0939).contains(v) || (0x0958...0x095F).contains(v)
            let isDevaVowelOrMatra = (0x0904...0x0914).contains(v) || (0x093E...0x094C).contains(v)
            let isArabicLetter = (0x0621...0x064A).contains(v) || (0x0671...0x06D3).contains(v)

            if isAsciiLetter {
                letters += 1
                if isAsciiVowel && !prevWasVowel { vowels += 1 }
                prevWasVowel = isAsciiVowel
            } else if isDevaConsonant || isDevaVowelOrMatra {
                letters += 1
                if isDevaVowelOrMatra { vowels += 1 }
                prevWasVowel = false
            } else if isArabicLetter {
                letters += 1
                prevWasVowel = false
            }
        }

        let estimatedSyllables: Double
        if vowels > 0 {
            estimatedSyllables = max(1.0, Double(vowels))
        } else {
            // Urdu/unvowelized script scales smoothly at ~2.5 consonants per syllable
            estimatedSyllables = max(1.0, Double(letters) / 2.6)
        }

        var pauseBonus = 0.0
        if word.hasSuffix(",") || word.hasSuffix("،") { pauseBonus = 0.35 }
        else if word.hasSuffix(".") || word.hasSuffix("۔") || word.hasSuffix("।") || word.hasSuffix("?") || word.hasSuffix("؟") || word.hasSuffix("!") {
            pauseBonus = 0.55
        }
        return max(0.85, min(6.5, estimatedSyllables + pauseBonus))
    }

    static func buildWordTimings(
        for text: String,
        lineStart: TimeInterval,
        lineEnd: TimeInterval
    ) -> [LyricWord] {
        let spans = extractWordRanges(in: text)
        guard !spans.isEmpty else { return [] }

        let totalDur = max(0.28, lineEnd - lineStart)
        let weights = spans.map { vocalWeight(of: $0.word) }
        let sumW = max(1.0, weights.reduce(0, +))

        var words: [LyricWord] = []
        var cursor = lineStart
        for (idx, span) in spans.enumerated() {
            let share = totalDur * (weights[idx] / sumW)
            let wStart = cursor
            let wEnd = (idx == spans.count - 1) ? (lineStart + totalDur) : (cursor + share)
            words.append(LyricWord(
                id: idx,
                text: span.word,
                utf16Start: span.utf16Start,
                utf16Length: span.utf16Length,
                startTime: wStart,
                endTime: max(wStart + 0.08, wEnd)
            ))
            cursor = wEnd
        }
        return words
    }

    /// Populates word-by-word timings for line-synced LRC tracks without altering clean line timestamps.
    static func enrichLineSyncedWords(_ lines: [LyricLine], duration: Double) -> [LyricLine] {
        guard !lines.isEmpty else { return [] }
        return lines.enumerated().map { idx, line in
            if !line.words.isEmpty { return line }
            let nextStart: Double = {
                if idx + 1 < lines.count { return lines[idx + 1].time }
                if duration > line.time { return min(duration, line.time + 4.5) }
                return line.time + 3.6
            }()
            let spanCount = max(1, line.text.split(separator: " ").count)
            // Avoid stretching active line word illumination across long 10s instrumental breaks
            let naturalMax = max(1.6, min(5.5, Double(spanCount) * 0.52 + 0.8))
            let effectiveEnd = max(line.time + 0.35, min(nextStart, line.time + naturalMax))
            let words = buildWordTimings(for: line.text, lineStart: line.time, lineEnd: effectiveEnd)
            return LyricLine(
                id: idx,
                time: line.time,
                endTime: effectiveEnd,
                text: line.text,
                words: words,
                isRTL: line.isRTL
            )
        }
    }

    /// Rhythm-weighted timing synthesis when only plain lyrics exist (no synced LRC anywhere).
    static func synthesizeRhythmicWordLyrics(_ rawLines: [String], duration: Double) -> [LyricLine] {
        let lines = splitOverlongLines(rawLines, maxChars: 64)
        guard !lines.isEmpty else { return [] }

        let safeDur = max(30.0, duration)
        let startOffset = min(14.0, safeDur * 0.075)
        let endTime = safeDur * 0.90
        let span = max(10.0, endTime - startOffset)

        let lineWeights: [Double] = lines.map { text in
            let ws = text.split(whereSeparator: { $0.isWhitespace })
            let totalW = ws.reduce(0.0) { $0 + vocalWeight(of: String($1)) }
            return max(1.4, totalW + 0.5)
        }
        let sumWeight = max(1.0, lineWeights.reduce(0, +))

        var out: [LyricLine] = []
        var cursor = startOffset
        for (idx, text) in lines.enumerated() {
            let lineDur = span * (lineWeights[idx] / sumWeight)
            let t0 = cursor
            let t1 = t0 + max(0.55, lineDur * 0.92)
            let words = buildWordTimings(for: text, lineStart: t0, lineEnd: t1)
            out.append(LyricLine(
                id: idx,
                time: t0,
                endTime: t1,
                text: text,
                words: words,
                isRTL: LyricsPayload.containsRTL(text)
            ))
            cursor += lineDur
        }
        return out
    }

    // MARK: - Line Splitting for Unformatted Prose Stanzas

    /// Breaks overly long contributor prose paragraphs (e.g. missing <br> tags) into natural 1-to-2 bar lyric lines.
    static func splitOverlongLines(_ rawLines: [String], maxChars: Int = 62) -> [String] {
        var result: [String] = []
        for raw in rawLines {
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            if trimmed.count <= maxChars {
                result.append(trimmed)
                continue
            }

            // First split on explicit sentence endings
            let sentenceSeps: Set<Character> = ["۔", "।", "?", "؟", "!"]
            var sentences: [String] = []
            var buf = ""
            for ch in trimmed {
                buf.append(ch)
                if sentenceSeps.contains(ch) {
                    let s = buf.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !s.isEmpty { sentences.append(s) }
                    buf = ""
                }
            }
            let tail = buf.trimmingCharacters(in: .whitespacesAndNewlines)
            if !tail.isEmpty { sentences.append(tail) }

            for s in sentences {
                if s.count <= maxChars {
                    result.append(s)
                    continue
                }
                // Balance across clauses/words cleanly around commas or ~44-54 char boundaries
                let words = s.split(whereSeparator: { $0.isWhitespace }).map(String.init)
                var current: [String] = []
                var currentLen = 0
                for (wi, w) in words.enumerated() {
                    let addLen = w.count + (current.isEmpty ? 0 : 1)
                    let remainingWords = words.count - wi
                    let hitsComma = w.hasSuffix(",") || w.hasSuffix("،")
                    if !current.isEmpty && ((currentLen + addLen > 54 && remainingWords >= 2) || (hitsComma && currentLen >= 26 && remainingWords >= 3)) {
                        result.append(current.joined(separator: " "))
                        current = [w]
                        currentLen = w.count
                    } else {
                        current.append(w)
                        currentLen += addLen
                    }
                }
                if !current.isEmpty {
                    result.append(current.joined(separator: " "))
                }
            }
        }
        return result
    }

    // MARK: - Cross-Script Phonetic Normalization (Hindi Devanagari + Urdu Perso-Arabic + English/Roman)

    private static let devaMap: [UnicodeScalar: String] = [
        "अ": "a", "आ": "a", "इ": "i", "ई": "i", "उ": "u", "ऊ": "u", "ए": "e", "ऐ": "e", "ओ": "o", "औ": "o",
        "क": "k", "ख": "k", "ग": "g", "घ": "g", "च": "c", "छ": "c", "ज": "j", "झ": "j",
        "ट": "t", "ठ": "t", "ड": "d", "ढ": "d", "ण": "n", "त": "t", "थ": "t", "द": "d", "ध": "d", "न": "n",
        "प": "p", "फ": "f", "ब": "b", "भ": "b", "म": "m", "य": "y", "र": "r", "ल": "l", "व": "w",
        "श": "s", "ष": "s", "स": "s", "ह": "h",
        "\u{0958}": "k", "\u{0959}": "k", "\u{095A}": "g", "\u{095B}": "j", "\u{095C}": "r", "\u{095D}": "r", "\u{095E}": "f",
        "ा": "a", "ि": "i", "ी": "i", "ु": "u", "ू": "u", "े": "e", "ै": "e", "ो": "o", "ौ": "o",
        "ं": "n", "ँ": "n"
    ]

    private static let urduMap: [UnicodeScalar: String] = [
        "ا": "a", "آ": "a", "أ": "a", "إ": "e", "ع": "a",
        "ب": "b", "پ": "p", "ت": "t", "ٹ": "t", "ث": "s",
        "ج": "j", "چ": "c", "ح": "h", "خ": "k",
        "د": "d", "ڈ": "d", "ذ": "j", "ر": "r", "ڑ": "r", "ز": "j", "ژ": "j",
        "س": "s", "ش": "s", "ص": "s", "ض": "j", "ط": "t", "ظ": "j",
        "غ": "g", "ف": "f", "ق": "k", "ک": "k", "گ": "g",
        "ل": "l", "م": "m", "ن": "n", "ں": "n",
        "و": "o", "ہ": "h", "ھ": "h", "ۃ": "t", "ی": "y", "ے": "e", "ئ": "y"
    ]

    static func phoneticSkeleton(of word: String) -> String {
        var raw = ""
        for sc in word.precomposedStringWithCanonicalMapping.lowercased().unicodeScalars {
            if let mapped = devaMap[sc] {
                raw += mapped
            } else if let mapped = urduMap[sc] {
                raw += mapped
            } else if (0x61...0x7A).contains(sc.value) || (0x30...0x39).contains(sc.value) {
                raw.unicodeScalars.append(sc)
            }
        }
        guard !raw.isEmpty else { return "" }

        var s = raw
            .replacingOccurrences(of: "chh", with: "c")
            .replacingOccurrences(of: "ph", with: "f")
            .replacingOccurrences(of: "kh", with: "k")
            .replacingOccurrences(of: "gh", with: "g")
            .replacingOccurrences(of: "bh", with: "b")
            .replacingOccurrences(of: "dh", with: "d")
            .replacingOccurrences(of: "th", with: "t")
            .replacingOccurrences(of: "jh", with: "j")
            .replacingOccurrences(of: "rh", with: "r")
            .replacingOccurrences(of: "sh", with: "s")
            .replacingOccurrences(of: "ch", with: "c")
            .replacingOccurrences(of: "v", with: "w")
            .replacingOccurrences(of: "z", with: "j")
            .replacingOccurrences(of: "q", with: "k")

        if s.count > 2 {
            let first = String(s.prefix(1))
            let tail = s.dropFirst().filter { !"aeiouy".contains($0) }
            s = first + tail
        }
        return s
    }

    private static func skeletonSimilarity(_ a: String, _ b: String) -> Double {
        if a.isEmpty || b.isEmpty { return 0.0 }
        if a == b { return 1.0 }
        let ca = Array(a.utf8)
        let cb = Array(b.utf8)
        let m = ca.count
        let n = cb.count
        var prev = [Int](repeating: 0, count: n + 1)
        var curr = [Int](repeating: 0, count: n + 1)
        for i in 1...m {
            curr[0] = 0
            for j in 1...n {
                if ca[i - 1] == cb[j - 1] {
                    curr[j] = prev[j - 1] + 1
                } else {
                    curr[j] = max(prev[j], curr[j - 1])
                }
            }
            swap(&prev, &curr)
        }
        return Double(2 * prev[n]) / Double(m + n)
    }

    // MARK: - Quality Comparison & Cross-Script Timeline Transfer

    /// Determines whether an authentic human lyric set should replace/upgrade an ASR-noisy synced LRC timeline.
    static func shouldAlignAuthenticOverLRC(authenticLines: [String], lrcLines: [LyricLine]) -> Bool {
        guard !authenticLines.isEmpty, !lrcLines.isEmpty else { return false }

        let authText = authenticLines.joined(separator: " ")
        let lrcText = lrcLines.map(\.text).joined(separator: " ")

        let authDeva = authText.unicodeScalars.filter { (0x0900...0x097F).contains($0.value) }.count
        let authUrdu = authText.unicodeScalars.filter { (0x0600...0x06FF).contains($0.value) }.count
        let lrcDeva = lrcText.unicodeScalars.filter { (0x0900...0x097F).contains($0.value) }.count
        let lrcUrdu = lrcText.unicodeScalars.filter { (0x0600...0x06FF).contains($0.value) }.count

        // Cross-script (e.g. Genius native Urdu vs LRCLIB Devanagari ASR): always align cleanly
        if (authUrdu > 30 && lrcDeva > 30) || (authDeva > 30 && lrcUrdu > 30) {
            return true
        }

        // Exact token overlap in same script
        let cleanTokenSet: (String) -> Set<String> = { str in
            Set(str.lowercased()
                .components(separatedBy: CharacterSet.alphanumerics.inverted)
                .filter { $0.count >= 2 })
        }
        let setA = cleanTokenSet(authText)
        let setB = cleanTokenSet(lrcText)
        let jaccard: Double = {
            let uni = setA.union(setB).count
            guard uni > 0 else { return 1.0 }
            return Double(setA.intersection(setB).count) / Double(uni)
        }()

        // If exact wording matches closely (<30% difference), keep the existing human-curated LRC lines directly
        if jaccard >= 0.72 { return false }
        return true
    }

    /// Aligns clean human lyrics (`authenticRawLines`) onto an audio-synced LRC/YRC/timedtext timeline using monotonic phonetic DTW.
    static func alignAuthenticLyrics(
        _ authenticRawLines: [String],
        toSyncedTimeline lrcLines: [LyricLine],
        trackDuration: Double,
        preserveAnchoredWords: Bool = false
    ) -> [LyricLine]? {
        let lines = splitOverlongLines(authenticRawLines, maxChars: 62)
        guard !lines.isEmpty, !lrcLines.isEmpty else { return nil }

        struct LRCWordAnchor {
            let time: TimeInterval
            let skeleton: String
            let isLineStart: Bool
        }

        var lrcWords: [LRCWordAnchor] = []
        for (idx, line) in lrcLines.enumerated() {
            if !line.words.isEmpty {
                for (wi, w) in line.words.enumerated() {
                    let sk = phoneticSkeleton(of: w.text)
                    guard !sk.isEmpty else { continue }
                    lrcWords.append(LRCWordAnchor(time: w.startTime, skeleton: sk, isLineStart: wi == 0))
                }
                continue
            }
            let nextStart = (idx + 1 < lrcLines.count) ? lrcLines[idx + 1].time : (line.time + 3.2)
            let tokens = line.text.split(whereSeparator: { $0.isWhitespace }).map(String.init)
            guard !tokens.isEmpty else { continue }
            let tightSpan = min(max(0.45, nextStart - line.time), max(0.75, Double(tokens.count) * 0.44))
            for (wi, tok) in tokens.enumerated() {
                let sk = phoneticSkeleton(of: tok)
                guard !sk.isEmpty else { continue }
                let t = line.time + tightSpan * (Double(wi) / Double(max(1, tokens.count)))
                lrcWords.append(LRCWordAnchor(time: t, skeleton: sk, isLineStart: wi == 0))
            }
        }

        struct AuthWordNode {
            let lineIdx: Int
            let wordIdxInLine: Int
            let span: (word: String, utf16Start: Int, utf16Length: Int)
            let skeleton: String
        }

        var authWords: [AuthWordNode] = []
        var lineSpanToGlobal = [[Int?]](repeating: [], count: lines.count)
        for (li, line) in lines.enumerated() {
            let spans = extractWordRanges(in: line)
            var mapForLine = [Int?](repeating: nil, count: spans.count)
            for (wi, sp) in spans.enumerated() {
                let sk = phoneticSkeleton(of: sp.word)
                if !sk.isEmpty {
                    mapForLine[wi] = authWords.count
                    authWords.append(AuthWordNode(lineIdx: li, wordIdxInLine: wi, span: sp, skeleton: sk))
                }
            }
            lineSpanToGlobal[li] = mapForLine
        }

        let M = authWords.count
        let N = lrcWords.count
        guard M >= 6, N >= 6, M <= 2200, N <= 2200 else { return nil }

        // Flat DP matrices for speed (~1ms for 500x500 words)
        let cols = N + 1
        var dp = [Double](repeating: -1e9, count: (M + 1) * cols)
        // Action codes: 1 = skip auth, 2 = skip lrc, 3 = match 1:1, 4 = match 2 auth -> 1 lrc
        var action = [UInt8](repeating: 0, count: (M + 1) * cols)

        for j in 0...N { dp[j] = 0.0 }
        for i in 1...M {
            dp[i * cols] = dp[(i - 1) * cols] - 0.14
            action[i * cols] = 1
        }

        for i in 1...M {
            let gSk = authWords[i - 1].skeleton
            let gPrevSk = (i >= 2) ? authWords[i - 2].skeleton : ""
            for j in 1...N {
                let lSk = lrcWords[j - 1].skeleton
                var best = dp[(i - 1) * cols + j] - 0.14
                var act: UInt8 = 1

                let skipL = dp[i * cols + (j - 1)] - 0.06
                if skipL > best {
                    best = skipL
                    act = 2
                }

                let sim = skeletonSimilarity(gSk, lSk)
                let match1 = dp[(i - 1) * cols + (j - 1)] + (sim - 0.25)
                if match1 > best {
                    best = match1
                    act = 3
                }

                if i >= 2 && (gPrevSk.count + gSk.count <= 14) {
                    let sim2 = skeletonSimilarity(gPrevSk + gSk, lSk)
                    let match2 = dp[(i - 2) * cols + (j - 1)] + (sim2 * 1.4 - 0.30)
                    if match2 > best {
                        best = match2
                        act = 4
                    }
                }

                dp[i * cols + j] = best
                action[i * cols + j] = act
            }
        }

        var bestJ = 0
        var bestFinal = -1e9
        for j in 0...N {
            let val = dp[M * cols + j]
            if val > bestFinal {
                bestFinal = val
                bestJ = j
            }
        }

        var ci = M
        var cj = bestJ
        var anchorTimes = [Int: (time: TimeInterval, sim: Double, isLRCStart: Bool)]()
        while ci > 0 && cj >= 0 {
            let act = action[ci * cols + cj]
            if act == 3 && cj > 0 {
                let sim = skeletonSimilarity(authWords[ci - 1].skeleton, lrcWords[cj - 1].skeleton)
                if sim >= 0.45 {
                    anchorTimes[ci - 1] = (lrcWords[cj - 1].time, sim, lrcWords[cj - 1].isLineStart)
                }
                ci -= 1; cj -= 1
            } else if act == 4 && cj > 0 && ci >= 2 {
                let sim2 = skeletonSimilarity(authWords[ci - 2].skeleton + authWords[ci - 1].skeleton, lrcWords[cj - 1].skeleton)
                if sim2 >= 0.48 {
                    anchorTimes[ci - 2] = (lrcWords[cj - 1].time, sim2, lrcWords[cj - 1].isLineStart)
                    anchorTimes[ci - 1] = (lrcWords[cj - 1].time + 0.14, sim2, false)
                }
                ci -= 2; cj -= 1
            } else if act == 1 {
                ci -= 1
            } else if cj > 0 {
                cj -= 1
            } else {
                break
            }
        }

        // Verify solid cross-script alignment (reject mismatched song!)
        let minRequiredAnchors = max(8, Int(Double(min(M, N)) * 0.34))
        guard anchorTimes.count >= minRequiredAnchors else { return nil }

        // Smooth word times monotonically between confirmed anchors without smearing across instrumental breaks
        let sortedAnchors = anchorTimes.keys.sorted().map { (idx: $0, t: anchorTimes[$0]!.time, info: anchorTimes[$0]!) }
        var wordTimes = [TimeInterval](repeating: 0.0, count: M)
        for i in 0..<M {
            if let direct = anchorTimes[i] {
                wordTimes[i] = direct.time
            } else if let next = sortedAnchors.first(where: { $0.idx > i }),
                      let prev = sortedAnchors.last(where: { $0.idx < i }) {
                let gapWords = next.idx - prev.idx
                let gapTime = next.t - prev.t
                let isLargeGap = gapTime > max(4.5, Double(gapWords) * 1.15)
                let curLine = authWords[i].lineIdx
                if isLargeGap && curLine == authWords[prev.idx].lineIdx && curLine != authWords[next.idx].lineIdx {
                    wordTimes[i] = min(next.t - 0.12, prev.t + 0.34 * Double(i - prev.idx))
                } else if isLargeGap && curLine == authWords[next.idx].lineIdx && curLine != authWords[prev.idx].lineIdx {
                    wordTimes[i] = max(prev.t + 0.12, next.t - 0.34 * Double(next.idx - i))
                } else {
                    let frac = Double(i - prev.idx) / Double(gapWords)
                    wordTimes[i] = prev.t + gapTime * frac
                }
            } else if let next = sortedAnchors.first {
                wordTimes[i] = max(0.0, next.t - 0.34 * Double(next.idx - i))
            } else if let prev = sortedAnchors.last {
                wordTimes[i] = prev.t + 0.34 * Double(i - prev.idx)
            }
        }

        // Enforce strict non-decreasing word times
        for i in 1..<M {
            if wordTimes[i] < wordTimes[i - 1] + 0.04 {
                wordTimes[i] = wordTimes[i - 1] + 0.04
            }
        }

        // Group aligned word indices by line and refine line starts (snap near LRC utterance starts)
        var lineWordGlobalIndices = [[Int]](repeating: [], count: lines.count)
        for (idx, node) in authWords.enumerated() {
            lineWordGlobalIndices[node.lineIdx].append(idx)
        }

        var outputLines: [LyricLine] = []
        var prevLineStart: TimeInterval = 0.0

        for (li, lineText) in lines.enumerated() {
            let gIdxs = lineWordGlobalIndices[li]
            let spans = extractWordRanges(in: lineText)
            guard !spans.isEmpty else { continue }

            var tStart: TimeInterval
            if let firstGlobal = gIdxs.first {
                tStart = wordTimes[firstGlobal]
                // If word #1 or #2 hit a strong LRC chunk boundary while word #0 was an orphan pickup particle interpolated too early,
                // pull line start cleanly just before that chunk start (~0.24s)
                if gIdxs.count >= 2,
                   let secondAnchor = anchorTimes[gIdxs[1]],
                   secondAnchor.isLRCStart,
                   secondAnchor.time - tStart > 0.9 {
                    tStart = max(prevLineStart + 0.35, secondAnchor.time - 0.25)
                }
            } else {
                tStart = prevLineStart + 1.5
            }

            tStart = max(prevLineStart + (outputLines.isEmpty ? 0.0 : 0.32), tStart)
            prevLineStart = tStart

            let nextLineStart: TimeInterval = {
                if li + 1 < lines.count, let nextFirst = lineWordGlobalIndices[li + 1].first {
                    return max(tStart + 0.55, wordTimes[nextFirst])
                }
                let fallbackEnd = tStart + max(1.4, min(5.2, Double(spans.count) * 0.48))
                return trackDuration > tStart ? min(trackDuration, fallbackEnd) : fallbackEnd
            }()

            let tEnd: TimeInterval
            let words: [LyricWord]
            if preserveAnchoredWords && !gIdxs.isEmpty {
                let lastGlobal = gIdxs.last!
                let naturalAnchorEnd = wordTimes[lastGlobal] + 0.45
                tEnd = max(tStart + 0.45, min(nextLineStart, naturalAnchorEnd))

                let spanMap = lineSpanToGlobal[li]
                var rawStarts = [TimeInterval](repeating: tStart, count: spans.count)
                for wi in 0..<spans.count {
                    if let gi = spanMap[wi] {
                        let clamped = max(tStart, min(tEnd - 0.06, wordTimes[gi]))
                        rawStarts[wi] = clamped
                    } else if wi > 0 {
                        rawStarts[wi] = min(tEnd - 0.05, rawStarts[wi - 1] + 0.14)
                    }
                }
                // Guarantee strict monotonicity across spans
                for wi in 1..<spans.count {
                    if rawStarts[wi] < rawStarts[wi - 1] + 0.05 {
                        rawStarts[wi] = min(tEnd - 0.04, rawStarts[wi - 1] + 0.05)
                    }
                }

                var anchoredWords: [LyricWord] = []
                for (wi, sp) in spans.enumerated() {
                    let wStart = rawStarts[wi]
                    let wEnd = (wi + 1 < spans.count)
                        ? max(wStart + 0.06, rawStarts[wi + 1])
                        : max(wStart + 0.12, tEnd)
                    anchoredWords.append(LyricWord(
                        id: wi,
                        text: sp.word,
                        utf16Start: sp.utf16Start,
                        utf16Length: sp.utf16Length,
                        startTime: wStart,
                        endTime: wEnd
                    ))
                }
                words = anchoredWords
            } else {
                let lineDur = min(nextLineStart - tStart, max(1.1, Double(spans.count) * 0.55 + 0.7))
                tEnd = tStart + max(0.45, lineDur)
                words = buildWordTimings(for: lineText, lineStart: tStart, lineEnd: tEnd)
            }

            outputLines.append(LyricLine(
                id: outputLines.count,
                time: tStart,
                endTime: tEnd,
                text: lineText,
                words: words,
                isRTL: LyricsPayload.containsRTL(lineText)
            ))
        }

        return outputLines.isEmpty ? nil : outputLines
    }
}
