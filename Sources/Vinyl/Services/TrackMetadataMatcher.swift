import Foundation

enum TrackMetadataMatcher {
    struct CleanedMetadata {
        let title: String
        let artist: String
        let album: String
        let artistTokens: [String]
        var primaryArtist: String { artistTokens.first ?? artist }
    }

    static func isLikelyNonMusicVideo(
        bundleId: String,
        appName: String,
        title: String,
        artist: String,
        album: String,
        duration: Double
    ) -> Bool {
        let lowerBundle = bundleId.lowercased()
        let lowerApp = appName.lowercased()
        let isVideoPlayer = lowerBundle.contains("iina")
            || lowerBundle.contains("vlc")
            || lowerBundle.contains("quicktime")
            || lowerBundle.contains("movist")
            || lowerApp == "iina"
            || lowerApp == "vlc"

        let lowerTitle = title.lowercased()
        let videoFileMarkers = [".mkv", ".mp4", ".avi", ".mov", ".m4v", ".webm", "1080p", "720p", "2160p", "bluray", "web-dl", "x264", "x265", "hevc"]
        let hasVideoFilename = videoFileMarkers.contains { lowerTitle.contains($0) }

        if hasVideoFilename { return true }
        if isVideoPlayer && duration > 1200 && album.isEmpty && artist.isEmpty {
            return true
        }
        return false
    }

    static func clean(title: String, artist: String, album: String) -> CleanedMetadata {
        let invisible = CharacterSet(charactersIn: "\u{200B}\u{200C}\u{200D}\u{FEFF}")
        var t = title.components(separatedBy: invisible).joined()
        var a = artist.components(separatedBy: invisible).joined()
        let alb = album.components(separatedBy: invisible).joined().trimmingCharacters(in: .whitespacesAndNewlines)

        let suffixes = [
            " - YouTube Music",
            " — YouTube Music",
            " - YouTube",
            " — YouTube",
            " | YouTube",
            " - Spotify",
            " | Spotify",
            " - SoundCloud",
            " (Official Video)",
            " (Official Music Video)",
            " (Official Audio)",
            " (Official Lyric Video)",
            " (Official Visualizer)",
            " (Official Lyric)",
            " (Lyric Video)",
            " (Lyric)",
            " (Lyrics)",
            " [Official Video]",
            " [Official Audio]",
            " [Official Music Video]",
            " [Official Visualizer]",
            " [Lyrics]",
            " | Official Video",
            " | Official Audio",
            " | Lyrics",
            " (Visualizer)",
            " (Audio)",
            " (Live)",
            " [Live]",
            " [4K]",
            " (4K)"
        ]
        for suffix in suffixes {
            t = t.replacingOccurrences(of: suffix, with: "", options: .caseInsensitive)
        }

        t = t.replacingOccurrences(
            of: #"\s*[\(\[\|]\s*prod\.?[^\)\]]*[\)\]]?"#,
            with: "",
            options: [.regularExpression, .caseInsensitive]
        )

        if let atRange = t.range(of: #"\s*@\S+"#, options: .regularExpression) {
            t.removeSubrange(atRange)
        }

        t = t.trimmingCharacters(in: .whitespacesAndNewlines)
        a = a.replacingOccurrences(of: " - Topic", with: "", options: .caseInsensitive)
            .replacingOccurrences(of: " VEVO", with: "", options: .caseInsensitive)
            .trimmingCharacters(in: .whitespacesAndNewlines)

        if a.isEmpty || t.localizedCaseInsensitiveContains("\(a) - ") {
            if let dash = t.range(of: " - ") {
                let lhs = String(t[..<dash.lowerBound]).trimmingCharacters(in: .whitespaces)
                let rhs = String(t[dash.upperBound...]).trimmingCharacters(in: .whitespaces)
                if !lhs.isEmpty && !rhs.isEmpty {
                    if a.isEmpty { a = lhs }
                    t = rhs
                }
            } else if let pipe = t.range(of: " | ") {
                let lhs = String(t[..<pipe.lowerBound]).trimmingCharacters(in: .whitespaces)
                let rhs = String(t[pipe.upperBound...]).trimmingCharacters(in: .whitespaces)
                let lowerRHS = rhs.lowercased()
                let isNoiseRHS = lowerRHS.contains("official") || lowerRHS.contains("lyric") || lowerRHS.contains("audio") || lowerRHS.contains("video")
                if !lhs.isEmpty && !rhs.isEmpty {
                    if isNoiseRHS {
                        t = lhs
                    } else if a.isEmpty {
                        a = rhs
                        t = lhs
                    }
                }
            }
        }

        let tokens = splitArtistTokens(a)
        return CleanedMetadata(title: t, artist: a, album: alb, artistTokens: tokens)
    }

    static func splitArtistTokens(_ artist: String) -> [String] {
        guard !artist.isEmpty else { return [] }
        let normalized = artist
            .replacingOccurrences(of: " feat. ", with: ",", options: .caseInsensitive)
            .replacingOccurrences(of: " ft. ", with: ",", options: .caseInsensitive)
            .replacingOccurrences(of: " featuring ", with: ",", options: .caseInsensitive)
            .replacingOccurrences(of: " & ", with: ",")
            .replacingOccurrences(of: " x ", with: ",", options: .caseInsensitive)
            .replacingOccurrences(of: " X ", with: ",")
            .replacingOccurrences(of: ";", with: ",")

        return normalized
            .components(separatedBy: ",")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }

    static func normalizeForComparison(_ str: String) -> String {
        var s = str.lowercased()
        // Strip parenthetical qualifiers like (feat. X), [Remastered], etc. for core comparison
        s = s.replacingOccurrences(of: #"\s*[\(\[][^\)\]]*[\)\]]"#, with: "", options: .regularExpression)
        let allowed = CharacterSet.alphanumerics.union(.whitespaces)
        s = s.unicodeScalars.map { allowed.contains($0) ? Character($0) : " " }.reduce(into: "") { $0.append($1) }
        return s.components(separatedBy: .whitespacesAndNewlines).filter { !$0.isEmpty }.joined(separator: " ")
    }

    static func tokenSimilarity(_ a: String, _ b: String) -> Double {
        let na = normalizeForComparison(a)
        let nb = normalizeForComparison(b)
        if na.isEmpty || nb.isEmpty { return 0.0 }
        if na == nb { return 1.0 }
        if na.contains(nb) || nb.contains(na) {
            let minLen = Double(min(na.count, nb.count))
            let maxLen = Double(max(na.count, nb.count))
            return 0.72 + 0.24 * (minLen / max(1.0, maxLen))
        }
        let setA = Set(na.components(separatedBy: " "))
        let setB = Set(nb.components(separatedBy: " "))
        let inter = setA.intersection(setB).count
        let union = setA.union(setB).count
        guard union > 0 else { return 0.0 }
        return Double(inter) / Double(union)
    }

    private static let versionQualifiers = [
        "lo-fi", "lofi", "slowed", "reverb", "sped up", "speed up",
        "remix", "remixed", "cover", "karaoke", "instrumental",
        "nightcore", "mashup", "8d", "unplugged", "lullaby",
        "acoustic", "chopped", "screwed", "bass boosted"
    ]

    private static func containsWholeWord(_ term: String, in text: String) -> Bool {
        let escaped = NSRegularExpression.escapedPattern(for: term)
        return text.range(of: "\\b\(escaped)\\b", options: [.regularExpression, .caseInsensitive]) != nil
    }

    /// Returns true if candidate is a tempo/style rework (e.g. Lo-Fi Mix, Slowed+Reverb, Remix, Live) when the playing track isn't.
    private static func hasMismatchedVersionTag(
        queryTitle: String,
        queryAlbum: String,
        candidateTitle: String,
        candidateAlbum: String
    ) -> Bool {
        let qCombined = "\(queryTitle) \(queryAlbum)"
        let cCombined = "\(candidateTitle) \(candidateAlbum)"
        for tag in versionQualifiers {
            if containsWholeWord(tag, in: cCombined) && !containsWholeWord(tag, in: qCombined) {
                return true
            }
        }
        // Reject explicit live recordings like "Song (Live)" or "Song - Live at ..." unless playing track is live
        let isCandLive = candidateTitle.range(of: #"[\(\-\|]\s*live\b"#, options: [.regularExpression, .caseInsensitive]) != nil
            || containsWholeWord("live at", in: cCombined)
        if isCandLive && !containsWholeWord("live", in: qCombined) {
            return true
        }
        return false
    }

    /// Returns verified match score (>= 0.85 high confidence) or nil if candidate is a wrong song/artist.
    static func matchScore(
        query: CleanedMetadata,
        queryDuration: Double,
        candidateTitle: String,
        candidateArtist: String,
        candidateAlbum: String = "",
        candidateDuration: Double? = nil,
        maxDurationDriftSeconds: Double? = nil
    ) -> Double? {
        if hasMismatchedVersionTag(
            queryTitle: query.title,
            queryAlbum: query.album,
            candidateTitle: candidateTitle,
            candidateAlbum: candidateAlbum
        ) {
            return nil
        }

        let titleScore = tokenSimilarity(query.title, candidateTitle)
        guard titleScore >= 0.72 else { return nil }

        var artistScore = 0.0
        if !query.artistTokens.isEmpty {
            let candTokens = splitArtistTokens(candidateArtist)
            for qt in query.artistTokens {
                artistScore = max(artistScore, tokenSimilarity(qt, candidateArtist))
                for ct in candTokens {
                    artistScore = max(artistScore, tokenSimilarity(qt, ct))
                }
            }
            // Reject completely wrong artists!
            guard artistScore >= 0.70 else { return nil }
        } else {
            artistScore = 0.75
        }

        var durationBonus = 0.0
        if queryDuration > 10, let cd = candidateDuration, cd > 10 {
            let diff = abs(queryDuration - cd)
            if let maxDrift = maxDurationDriftSeconds, diff > maxDrift {
                return nil
            }
            if diff <= 3.0 {
                durationBonus = 0.35
            } else if diff <= 8.0 {
                durationBonus = 0.20
            } else if diff > 25.0 {
                durationBonus = -0.35
            }
        }

        var albumBonus = 0.0
        if !query.album.isEmpty && !candidateAlbum.isEmpty {
            let albSim = tokenSimilarity(query.album, candidateAlbum)
            if albSim >= 0.75 {
                albumBonus = 0.25
            }
        }

        return titleScore + artistScore + durationBonus + albumBonus
    }
}
