import CryptoKit
import Foundation

struct LyricWord: Identifiable, Equatable, Codable {
    let id: Int
    let text: String
    let utf16Start: Int
    let utf16Length: Int
    let startTime: TimeInterval
    let endTime: TimeInterval
}

struct LyricLine: Identifiable, Equatable, Codable {
    let id: Int
    let time: TimeInterval
    let endTime: TimeInterval
    let text: String
    let words: [LyricWord]
    let isRTL: Bool

    func activeWordIndex(at elapsed: TimeInterval) -> Int? {
        guard !words.isEmpty else { return nil }
        let syncTime = elapsed + 0.17
        if syncTime < words[0].startTime {
            return nil
        }
        var ans = 0
        for (idx, w) in words.enumerated() {
            if syncTime >= w.startTime {
                ans = idx
            } else {
                break
            }
        }
        return ans
    }
}

struct LyricsPayload: Equatable, Codable {
    let trackKey: String
    let lines: [LyricLine]
    let isSynced: Bool
    let isInstrumental: Bool

    static func containsRTL(_ text: String) -> Bool {
        for scalar in text.unicodeScalars {
            let v = scalar.value
            if (0x0590...0x08FF).contains(v) || (0xFB50...0xFDFF).contains(v) || (0xFE70...0xFEFF).contains(v) {
                return true
            }
        }
        return false
    }

    func activeIndex(at elapsed: TimeInterval) -> Int? {
        guard !lines.isEmpty else { return nil }
        let syncTime = elapsed + (isSynced ? 0.17 : 0.0)
        if syncTime < lines[0].time {
            return nil
        }
        var lo = 0
        var hi = lines.count - 1
        var ans = 0
        while lo <= hi {
            let mid = (lo + hi) / 2
            if lines[mid].time <= syncTime {
                ans = mid
                lo = mid + 1
            } else {
                hi = mid - 1
            }
        }
        return ans
    }

    static let demoLyrics: LyricsPayload = {
        let raw: [(TimeInterval, TimeInterval, String)] = [
            (0.0, 4.2, "Needle drops softly on warm midnight wax"),
            (4.5, 8.7, "Golden light drifts across the oak and glass"),
            (9.0, 13.2, "Thirty-three turns in a quiet room"),
            (13.5, 17.7, "Every groove humming an analog tune"),
            (18.0, 22.2, "Shadows grow long as the city winds down"),
            (22.5, 26.8, "Lost in the warmth of the vinyl sound")
        ]
        let built = raw.enumerated().map { idx, entry in
            LyricLine(
                id: idx,
                time: entry.0,
                endTime: entry.1,
                text: entry.2,
                words: PhoneticLyricAligner.buildWordTimings(for: entry.2, lineStart: entry.0, lineEnd: entry.1),
                isRTL: false
            )
        }
        return LyricsPayload(
            trackKey: "vinyl-demo-cover",
            lines: built,
            isSynced: true,
            isInstrumental: false
        )
    }()
}

actor LyricsService {
    static let shared = LyricsService()

    private struct VerifiedCandidate {
        let lines: [LyricLine]
        let rawPlainLines: [String]
        let isSynced: Bool
        let isWordSynced: Bool
        let isInstrumental: Bool
        let score: Double
        let source: String
    }

    private var memoryCache = BoundedMemoryCache<LyricsPayload>(maxItems: 40, negativeTTL: 180)
    private var inFlightTasks: [String: Task<LyricsPayload?, Never>] = [:]
    private var didScheduleDiskPrune = false
    private let session: URLSession

    private static let maxDiskCacheFiles = 320

    private lazy var cacheDirectory: URL? = {
        guard let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first else {
            return nil
        }
        let dir = base.appendingPathComponent("com.armank.vinyl/v6/lyrics", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }()

    private init() {
        let cfg = URLSessionConfiguration.default
        cfg.timeoutIntervalForRequest = 9.0
        cfg.timeoutIntervalForResource = 13.0
        self.session = URLSession(configuration: cfg)
    }

    private func scheduleDiskPruneIfNeeded() {
        guard !didScheduleDiskPrune, let dir = cacheDirectory else { return }
        didScheduleDiskPrune = true
        let limit = Self.maxDiskCacheFiles
        Task.detached(priority: .utility) {
            DiskCacheUtility.pruneDirectory(dir, maxFiles: limit)
        }
    }

    func fetchLyrics(title: String, artist: String, album: String, duration: Double) async -> LyricsPayload? {
        scheduleDiskPruneIfNeeded()
        let cleaned = TrackMetadataMatcher.clean(title: title, artist: artist, album: album)
        guard !cleaned.title.isEmpty else { return nil }

        let trackKey = "\(cleaned.artist.lowercased())|\(cleaned.title.lowercased())|\(Int(duration.rounded()))"
        if let hit = memoryCache.get(trackKey) { return hit }
        if memoryCache.isNegativelyCached(trackKey) { return nil }
        if let diskHit = loadFromDisk(trackKey: trackKey) {
            memoryCache.set(diskHit, forKey: trackKey)
            return diskHit
        }
        if let existingTask = inFlightTasks[trackKey] {
            return await existingTask.value
        }

        let task = Task<LyricsPayload?, Never> {
            await self.performFetchLyrics(cleaned: cleaned, trackKey: trackKey, duration: duration)
        }
        inFlightTasks[trackKey] = task
        let result = await task.value
        inFlightTasks.removeValue(forKey: trackKey)
        return result
    }

    private func performFetchLyrics(
        cleaned: TrackMetadataMatcher.CleanedMetadata,
        trackKey: String,
        duration: Double
    ) async -> LyricsPayload? {
        // Run LRCLIB, NetEase (YRC + LRC), and Genius/Web Search in parallel using full song + full artist
        var candidates: [VerifiedCandidate] = []
        await withTaskGroup(of: [VerifiedCandidate].self) { group in
            group.addTask { await self.fetchLRCLIB(query: cleaned, duration: duration) }
            group.addTask { await self.fetchNetEase(query: cleaned, duration: duration) }
            group.addTask { await self.fetchGeniusAuthentic(query: cleaned, duration: duration) }
            for await batch in group {
                candidates.append(contentsOf: batch)
            }
        }

        // If no studio synced LRC/YRC exists, pull real word-by-word audio timestamps via YouTube ANDROID timedtext
        if !candidates.contains(where: { $0.isSynced && !$0.isInstrumental }) {
            let ytTimed = await fetchYouTubeTimedText(query: cleaned, duration: duration)
            candidates.append(contentsOf: ytTimed)
        }

        guard !candidates.isEmpty else {
            memoryCache.markNegative(trackKey)
            return nil
        }

        // Priority 1: True millisecond word-by-word karaoke (NetEase YRC / Enhanced LRC / YouTube audio timedtext)
        if let bestWordSynced = candidates.filter({ $0.isWordSynced }).max(by: { $0.score < $1.score }) {
            let hasCensoredAsterisks = bestWordSynced.lines.filter { $0.text.contains("***") }.count >= 2
            let isAutoTimedText = bestWordSynced.source == "youtube_timedtext"
            let authenticSource: [String]? = {
                if let auth = candidates.filter({ !$0.isSynced && !$0.rawPlainLines.isEmpty }).max(by: { $0.score < $1.score }) {
                    return auth.rawPlainLines
                }
                if let synced = candidates.filter({ $0.isSynced && !$0.isWordSynced && !$0.lines.isEmpty }).max(by: { $0.score < $1.score }) {
                    return synced.lines.map(\.text)
                }
                return nil
            }()

            let chosenLines: [LyricLine]
            if (isAutoTimedText || hasCensoredAsterisks),
               let rawAuthentic = authenticSource,
               let aligned = PhoneticLyricAligner.alignAuthenticLyrics(
                   rawAuthentic,
                   toSyncedTimeline: bestWordSynced.lines,
                   trackDuration: duration,
                   preserveAnchoredWords: true
               ) {
                chosenLines = aligned
            } else {
                chosenLines = bestWordSynced.lines
            }

            let payload = LyricsPayload(
                trackKey: trackKey,
                lines: chosenLines,
                isSynced: true,
                isInstrumental: false
            )
            memoryCache.set(payload, forKey: trackKey)
            saveToDisk(payload, trackKey: trackKey)
            return payload
        }

        let bestSynced = candidates.filter { $0.isSynced && !$0.isInstrumental }.max { $0.score < $1.score }
        let bestAuthentic = candidates.filter { !$0.isSynced && !$0.rawPlainLines.isEmpty }.max { $0.score < $1.score }

        let finalPayload: LyricsPayload
        if let synced = bestSynced {
            if let auth = bestAuthentic,
               PhoneticLyricAligner.shouldAlignAuthenticOverLRC(authenticLines: auth.rawPlainLines, lrcLines: synced.lines),
               let aligned = PhoneticLyricAligner.alignAuthenticLyrics(
                   auth.rawPlainLines,
                   toSyncedTimeline: synced.lines,
                   trackDuration: duration
               ) {
                // Cross-script phonetic alignment succeeded: clean authentic text + real audio timeline + word timings
                finalPayload = LyricsPayload(trackKey: trackKey, lines: aligned, isSynced: true, isInstrumental: false)
            } else {
                let enriched = PhoneticLyricAligner.enrichLineSyncedWords(synced.lines, duration: duration)
                finalPayload = LyricsPayload(trackKey: trackKey, lines: enriched, isSynced: true, isInstrumental: false)
            }
        } else if let best = candidates.max(by: { $0.score < $1.score }) {
            if best.isInstrumental {
                finalPayload = LyricsPayload(trackKey: trackKey, lines: [], isSynced: false, isInstrumental: true)
            } else if !best.rawPlainLines.isEmpty {
                let synth = PhoneticLyricAligner.synthesizeRhythmicWordLyrics(best.rawPlainLines, duration: max(60.0, duration))
                finalPayload = LyricsPayload(trackKey: trackKey, lines: synth, isSynced: false, isInstrumental: false)
            } else {
                let enriched = PhoneticLyricAligner.enrichLineSyncedWords(best.lines, duration: duration)
                finalPayload = LyricsPayload(trackKey: trackKey, lines: enriched, isSynced: best.isSynced, isInstrumental: false)
            }
        } else {
            memoryCache.markNegative(trackKey)
            return nil
        }

        memoryCache.set(finalPayload, forKey: trackKey)
        saveToDisk(finalPayload, trackKey: trackKey)
        return finalPayload
    }

    // MARK: - Provider 1: LRCLIB (Synced & Enhanced LRC)

    private struct LRCLibRecord: Decodable {
        let trackName: String?
        let artistName: String?
        let albumName: String?
        let duration: Double?
        let instrumental: Bool?
        let plainLyrics: String?
        let syncedLyrics: String?
    }

    private func fetchLRCLIB(query: TrackMetadataMatcher.CleanedMetadata, duration: Double) async -> [VerifiedCandidate] {
        var records: [LRCLibRecord] = []

        if !query.artist.isEmpty {
            if let r = await queryLRCLibGet(track: query.title, artist: query.artist, album: query.album, duration: duration) {
                records.append(r)
            }
            if query.primaryArtist != query.artist, !query.primaryArtist.isEmpty,
               let r2 = await queryLRCLibGet(track: query.title, artist: query.primaryArtist, album: query.album, duration: duration) {
                records.append(r2)
            }
        }

        let hasSyncedAlready = records.contains { !($0.syncedLyrics ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        if !hasSyncedAlready {
            let searchArtists = Array(Set([query.primaryArtist, query.artistTokens.last ?? ""])).filter { !$0.isEmpty }
            for art in searchArtists {
                let found = await queryLRCLibSearch(track: query.title, artist: art, q: nil)
                records.append(contentsOf: found)
                if found.contains(where: { !($0.syncedLyrics ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) {
                    break
                }
            }
            if !records.contains(where: { !($0.syncedLyrics ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) {
                let conciseArtist = query.artistTokens.prefix(2).joined(separator: " ")
                let qStr = [query.title, conciseArtist.isEmpty ? query.primaryArtist : conciseArtist].filter { !$0.isEmpty }.joined(separator: " ")
                if !qStr.isEmpty {
                    records.append(contentsOf: await queryLRCLibSearch(track: nil, artist: nil, q: qStr))
                }
            }
        }

        var verified: [VerifiedCandidate] = []
        for rec in records {
            guard let candTitle = rec.trackName, let candArtist = rec.artistName else { continue }
            let hasSynced = !(rec.syncedLyrics ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            let hasPlain = !(rec.plainLyrics ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            let isInst = rec.instrumental == true
            guard hasSynced || hasPlain || isInst else { continue }

            guard let baseScore = TrackMetadataMatcher.matchScore(
                query: query,
                queryDuration: duration,
                candidateTitle: candTitle,
                candidateArtist: candArtist,
                candidateAlbum: rec.albumName ?? "",
                candidateDuration: rec.duration,
                maxDurationDriftSeconds: hasSynced ? 22.0 : 38.0
            ) else { continue }

            if isInst && !hasSynced && !hasPlain {
                verified.append(VerifiedCandidate(
                    lines: [],
                    rawPlainLines: [],
                    isSynced: false,
                    isWordSynced: false,
                    isInstrumental: true,
                    score: baseScore + 1.0,
                    source: "lrclib"
                ))
            } else if hasSynced, let synced = rec.syncedLyrics {
                let (parsed, wordSynced) = Self.parseLRC(synced)
                let plainLines = (rec.plainLyrics ?? "")
                    .components(separatedBy: .newlines)
                    .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                    .filter { !$0.isEmpty }
                if !parsed.isEmpty {
                    verified.append(VerifiedCandidate(
                        lines: parsed,
                        rawPlainLines: plainLines,
                        isSynced: true,
                        isWordSynced: wordSynced,
                        isInstrumental: false,
                        score: baseScore + (wordSynced ? 13.5 : 10.0),
                        source: "lrclib"
                    ))
                }
            } else if hasPlain, let plain = rec.plainLyrics {
                let rawLines = plain
                    .components(separatedBy: .newlines)
                    .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                    .filter { !$0.isEmpty }
                let synth = PhoneticLyricAligner.synthesizeRhythmicWordLyrics(rawLines, duration: max(duration, rec.duration ?? 180.0))
                if !synth.isEmpty {
                    verified.append(VerifiedCandidate(
                        lines: synth,
                        rawPlainLines: rawLines,
                        isSynced: false,
                        isWordSynced: false,
                        isInstrumental: false,
                        score: baseScore + 2.0,
                        source: "lrclib"
                    ))
                }
            }
        }
        return verified
    }

    private func queryLRCLibGet(track: String, artist: String, album: String, duration: Double) async -> LRCLibRecord? {
        guard var comps = URLComponents(string: "https://lrclib.net/api/get") else { return nil }
        var items = [
            URLQueryItem(name: "track_name", value: track),
            URLQueryItem(name: "artist_name", value: artist)
        ]
        if !album.isEmpty { items.append(URLQueryItem(name: "album_name", value: album)) }
        if duration > 1 { items.append(URLQueryItem(name: "duration", value: "\(Int(duration.rounded()))")) }
        comps.queryItems = items
        guard let url = comps.url else { return nil }

        var req = URLRequest(url: url)
        req.timeoutInterval = 7.5
        req.setValue("iVinyl/1.0 (macOS Desktop Turntable)", forHTTPHeaderField: "User-Agent")
        guard let (data, resp) = try? await session.data(for: req),
              let http = resp as? HTTPURLResponse, http.statusCode == 200 else { return nil }
        return try? JSONDecoder().decode(LRCLibRecord.self, from: data)
    }

    private func queryLRCLibSearch(track: String?, artist: String?, q: String?) async -> [LRCLibRecord] {
        guard var comps = URLComponents(string: "https://lrclib.net/api/search") else { return [] }
        var items: [URLQueryItem] = []
        if let q, !q.isEmpty {
            items.append(URLQueryItem(name: "q", value: q))
        } else {
            if let track, !track.isEmpty { items.append(URLQueryItem(name: "track_name", value: track)) }
            if let artist, !artist.isEmpty { items.append(URLQueryItem(name: "artist_name", value: artist)) }
        }
        guard !items.isEmpty else { return [] }
        comps.queryItems = items
        guard let url = comps.url else { return [] }

        var req = URLRequest(url: url)
        req.timeoutInterval = 7.5
        req.setValue("iVinyl/1.0 (macOS Desktop Turntable)", forHTTPHeaderField: "User-Agent")
        guard let (data, resp) = try? await session.data(for: req),
              let http = resp as? HTTPURLResponse, http.statusCode == 200 else { return [] }
        return (try? JSONDecoder().decode([LRCLibRecord].self, from: data)) ?? []
    }

    // MARK: - Provider 2: NetEase Cloud Music (YRC Word-by-Word + LRC)

    private func fetchNetEase(query: TrackMetadataMatcher.CleanedMetadata, duration: Double) async -> [VerifiedCandidate] {
        let terms = Array(Set([
            [query.title, query.artist].filter { !$0.isEmpty }.joined(separator: " "),
            [query.title, query.primaryArtist].filter { !$0.isEmpty }.joined(separator: " ")
        ])).filter { !$0.isEmpty }

        var verified: [VerifiedCandidate] = []
        for term in terms {
            guard let searchURL = URL(string: "https://music.163.com/api/cloudsearch/pc") else { continue }
            var comps = URLComponents()
            comps.queryItems = [
                URLQueryItem(name: "s", value: term),
                URLQueryItem(name: "type", value: "1"),
                URLQueryItem(name: "limit", value: "5"),
                URLQueryItem(name: "offset", value: "0")
            ]
            guard let bodyData = comps.percentEncodedQuery?.data(using: .utf8) else { continue }

            var req = URLRequest(url: searchURL)
            req.httpMethod = "POST"
            req.httpBody = bodyData
            req.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
            req.setValue("https://music.163.com/", forHTTPHeaderField: "Referer")
            req.setValue("Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7)", forHTTPHeaderField: "User-Agent")

            guard let (data, resp) = try? await session.data(for: req),
                  let http = resp as? HTTPURLResponse, http.statusCode == 200,
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let result = json["result"] as? [String: Any],
                  let songs = result["songs"] as? [[String: Any]] else { continue }

            for song in songs.prefix(4) {
                guard let songId = song["id"] as? Int,
                      let candTitle = song["name"] as? String else { continue }
                let arList = (song["ar"] as? [[String: Any]]) ?? (song["artists"] as? [[String: Any]]) ?? []
                let artists = arList.compactMap { $0["name"] as? String }
                let candArtist = artists.joined(separator: ", ")
                let albumDict = (song["al"] as? [String: Any]) ?? (song["album"] as? [String: Any])
                let candAlbum = (albumDict?["name"] as? String) ?? ""
                let candDur = ((song["dt"] as? Double) ?? (song["duration"] as? Double)).map { $0 / 1000.0 }

                guard let baseScore = TrackMetadataMatcher.matchScore(
                    query: query,
                    queryDuration: duration,
                    candidateTitle: candTitle,
                    candidateArtist: candArtist,
                    candidateAlbum: candAlbum,
                    candidateDuration: candDur,
                    maxDurationDriftSeconds: 20.0
                ) else { continue }

                guard let lyricURL = URL(string: "https://music.163.com/api/song/lyric?id=\(songId)&lv=1&kv=1&tv=-1&yv=1") else { continue }
                var lreq = URLRequest(url: lyricURL)
                lreq.setValue("https://music.163.com/", forHTTPHeaderField: "Referer")
                lreq.setValue("Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7)", forHTTPHeaderField: "User-Agent")

                guard let (ldata, lresp) = try? await session.data(for: lreq),
                      let lhttp = lresp as? HTTPURLResponse, lhttp.statusCode == 200,
                      let ljson = try? JSONSerialization.jsonObject(with: ldata) as? [String: Any] else { continue }

                // Prefer true millisecond word-by-word YRC when present
                if let yrcObj = ljson["yrc"] as? [String: Any],
                   let rawYRC = yrcObj["lyric"] as? String,
                   !rawYRC.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    let yrcLines = Self.parseNetEaseYRC(rawYRC)
                    if !yrcLines.isEmpty {
                        verified.append(VerifiedCandidate(
                            lines: yrcLines,
                            rawPlainLines: [],
                            isSynced: true,
                            isWordSynced: true,
                            isInstrumental: false,
                            score: baseScore + 14.0,
                            source: "netease-yrc"
                        ))
                        return verified
                    }
                }

                if let lrcObj = ljson["lrc"] as? [String: Any],
                   let rawLRC = lrcObj["lyric"] as? String,
                   !rawLRC.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    let (parsed, wordSynced) = Self.parseLRC(rawLRC, filterMetadataCredits: true)
                    if !parsed.isEmpty {
                        verified.append(VerifiedCandidate(
                            lines: parsed,
                            rawPlainLines: [],
                            isSynced: true,
                            isWordSynced: wordSynced,
                            isInstrumental: false,
                            score: baseScore + (wordSynced ? 13.5 : 9.5),
                            source: "netease"
                        ))
                        return verified
                    }
                }
            }
        }
        return verified
    }

    // MARK: - Provider 3: Genius Authentic Lyrics (Full Song + Artist + DuckDuckGo Web Fallback)

    private func fetchGeniusAuthentic(query: TrackMetadataMatcher.CleanedMetadata, duration: Double) async -> [VerifiedCandidate] {
        let searchTerms = Array(Set([
            [query.title, query.artist].filter { !$0.isEmpty }.joined(separator: " "),
            [query.title, query.primaryArtist].filter { !$0.isEmpty }.joined(separator: " ")
        ])).filter { !$0.isEmpty }

        var pageCandidates: [(url: URL, score: Double)] = []
        var sawHTTP403OrError = false

        for term in searchTerms {
            guard var comps = URLComponents(string: "https://genius.com/api/search/multi") else { continue }
            comps.queryItems = [URLQueryItem(name: "q", value: term)]
            guard let url = comps.url else { continue }

            var req = URLRequest(url: url)
            req.setValue("Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36", forHTTPHeaderField: "User-Agent")
            req.setValue("application/json, text/plain, */*", forHTTPHeaderField: "Accept")
            req.setValue("en-US,en;q=0.9", forHTTPHeaderField: "Accept-Language")

            guard let (data, resp) = try? await session.data(for: req),
                  let http = resp as? HTTPURLResponse else {
                sawHTTP403OrError = true
                continue
            }
            guard http.statusCode == 200,
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let response = json["response"] as? [String: Any],
                  let sections = response["sections"] as? [[String: Any]] else {
                sawHTTP403OrError = true
                continue
            }

            for sec in sections where sec["type"] as? String == "song" || sec["type"] as? String == "top_hit" {
                guard let hits = sec["hits"] as? [[String: Any]] else { continue }
                for hit in hits {
                    guard let res = hit["result"] as? [String: Any],
                          let rawTitle = res["title"] as? String,
                          let pageStr = res["url"] as? String,
                          let pageURL = URL(string: pageStr) else { continue }
                    let primary = (res["primary_artist"] as? [String: Any])?["name"] as? String ?? ""
                    let rawArtists = (res["artist_names"] as? String) ?? primary

                    // Evaluate both official release page and optional Genius Romanizations fallback
                    let isRomanized = rawArtists.localizedCaseInsensitiveContains("genius romanizations")
                        || rawTitle.localizedCaseInsensitiveContains("(romanized)")

                    let evalTitle: String
                    let evalArtists: String
                    if isRomanized, let dash = rawTitle.range(of: " - ") {
                        evalArtists = String(rawTitle[..<dash.lowerBound]).trimmingCharacters(in: .whitespaces)
                        evalTitle = String(rawTitle[dash.upperBound...])
                            .replacingOccurrences(of: "(Romanized)", with: "", options: .caseInsensitive)
                            .trimmingCharacters(in: .whitespaces)
                    } else {
                        evalTitle = rawTitle
                        evalArtists = rawArtists
                    }

                    if let score = TrackMetadataMatcher.matchScore(
                        query: query,
                        queryDuration: duration,
                        candidateTitle: evalTitle,
                        candidateArtist: evalArtists
                    ) {
                        let adjusted = isRomanized ? (score - 0.55) : score
                        if !pageCandidates.contains(where: { $0.url == pageURL }) {
                            pageCandidates.append((pageURL, adjusted))
                        }
                    }
                }
            }
            if pageCandidates.contains(where: { $0.score >= 1.6 }) { break }
        }

        // DuckDuckGo web search fallback using full song name + full artist name if Genius API missed or 403'd
        if pageCandidates.isEmpty || sawHTTP403OrError {
            let webTerm = [query.title, query.artist.isEmpty ? query.primaryArtist : query.artist, "lyrics"]
                .filter { !$0.isEmpty }
                .joined(separator: " ")
            if let ddgURLs = await searchDuckDuckGoGeniusURLs(queryText: webTerm) {
                for u in ddgURLs where !pageCandidates.contains(where: { $0.url == u }) {
                    let isRom = u.path.localizedCaseInsensitiveContains("romanized")
                    pageCandidates.append((u, isRom ? 1.25 : 1.75))
                }
            }
        }

        pageCandidates.sort { $0.score > $1.score }
        for target in pageCandidates.prefix(2) {
            var pageReq = URLRequest(url: target.url)
            pageReq.setValue("Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36", forHTTPHeaderField: "User-Agent")
            pageReq.setValue("text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8", forHTTPHeaderField: "Accept")
            pageReq.setValue("en-US,en;q=0.9", forHTTPHeaderField: "Accept-Language")

            guard let (pdata, presp) = try? await session.data(for: pageReq),
                  let phttp = presp as? HTTPURLResponse, phttp.statusCode == 200,
                  let html = String(data: pdata, encoding: .utf8) else { continue }

            let rawLines = Self.extractGeniusLinesFromHTML(html)
            guard !rawLines.isEmpty else { continue }
            let synth = PhoneticLyricAligner.synthesizeRhythmicWordLyrics(rawLines, duration: max(60.0, duration))
            guard !synth.isEmpty else { continue }
            return [VerifiedCandidate(
                lines: synth,
                rawPlainLines: rawLines,
                isSynced: false,
                isWordSynced: false,
                isInstrumental: false,
                score: target.score + 4.5,
                source: "genius"
            )]
        }
        return []
    }

    private func searchDuckDuckGoGeniusURLs(queryText: String) async -> [URL]? {
        guard !queryText.isEmpty,
              var comps = URLComponents(string: "https://html.duckduckgo.com/html/") else { return nil }
        comps.queryItems = [URLQueryItem(name: "q", value: queryText)]
        guard let url = comps.url else { return nil }

        var req = URLRequest(url: url)
        req.setValue("Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36", forHTTPHeaderField: "User-Agent")
        req.setValue("en-US,en;q=0.9", forHTTPHeaderField: "Accept-Language")
        guard let (data, resp) = try? await session.data(for: req),
              let http = resp as? HTTPURLResponse, http.statusCode == 200,
              let html = String(data: data, encoding: .utf8) else { return nil }

        guard let regex = try? NSRegularExpression(pattern: #"uddg=([^"&]+)"#) else { return nil }
        let matches = regex.matches(in: html, range: NSRange(html.startIndex..., in: html))
        var urls: [URL] = []
        for m in matches {
            guard let r = Range(m.range(at: 1), in: html) else { continue }
            let encoded = String(html[r])
            if let decoded = encoded.removingPercentEncoding,
               let parsed = URL(string: decoded),
               let host = parsed.host?.lowercased(),
               host.contains("genius.com"),
               parsed.path.lowercased().hasSuffix("-lyrics"),
               !urls.contains(parsed) {
                urls.append(parsed)
                if urls.count >= 3 { break }
            }
        }
        return urls.isEmpty ? nil : urls
    }

    /// Parses Genius lyrics using balanced nested-<div> traversal and strips data-exclude-from-selection chrome.
    private static func extractGeniusLinesFromHTML(_ html: String) -> [String] {
        guard let startRegex = try? NSRegularExpression(pattern: #"<div[^>]*data-lyrics-container="true"[^>]*>"#),
              let divTagRegex = try? NSRegularExpression(pattern: #"<(/?)div\b[^>]*>"#),
              let excludeRegex = try? NSRegularExpression(pattern: #"<div[^>]*data-exclude-from-selection="true"[^>]*>"#) else {
            return []
        }

        var blocks: [String] = []
        let nsHtml = html as NSString
        var searchLoc = 0

        while searchLoc < nsHtml.length {
            let rem = NSRange(location: searchLoc, length: nsHtml.length - searchLoc)
            guard let startMatch = startRegex.firstMatch(in: html, range: rem) else { break }
            let contentStart = startMatch.range.location + startMatch.range.length
            var depth = 1
            var endLoc = nsHtml.length

            let tagMatches = divTagRegex.matches(in: html, range: NSRange(location: contentStart, length: nsHtml.length - contentStart))
            for tm in tagMatches {
                let slash = nsHtml.substring(with: tm.range(at: 1))
                depth += (slash == "/") ? -1 : 1
                if depth == 0 {
                    endLoc = tm.range.location
                    searchLoc = tm.range.location + tm.range.length
                    break
                }
            }
            if depth > 0 { break }
            blocks.append(nsHtml.substring(with: NSRange(location: contentStart, length: max(0, endLoc - contentStart))))
        }

        guard !blocks.isEmpty else { return [] }

        var cleanedBlocks: [String] = []
        for var chunk in blocks {
            // Remove nested excluded headers ("2 Contributors", "Translations", "Romanization", etc.)
            while let ex = excludeRegex.firstMatch(in: chunk, range: NSRange(location: 0, length: (chunk as NSString).length)) {
                let nsChunk = chunk as NSString
                let exStart = ex.range.location
                let exBodyStart = exStart + ex.range.length
                var depth = 1
                var exEnd = nsChunk.length
                for tm in divTagRegex.matches(in: chunk, range: NSRange(location: exBodyStart, length: nsChunk.length - exBodyStart)) {
                    let slash = nsChunk.substring(with: tm.range(at: 1))
                    depth += (slash == "/") ? -1 : 1
                    if depth == 0 {
                        exEnd = tm.range.location + tm.range.length
                        break
                    }
                }
                chunk = nsChunk.replacingCharacters(in: NSRange(location: exStart, length: exEnd - exStart), with: "\n")
            }

            chunk = chunk.replacingOccurrences(of: #"<br\s*/?>"#, with: "\n", options: .regularExpression)
            chunk = chunk.replacingOccurrences(of: #"<[^>]+>"#, with: "", options: .regularExpression)
            chunk = chunk
                .replacingOccurrences(of: "&amp;", with: "&")
                .replacingOccurrences(of: "&#x27;", with: "'")
                .replacingOccurrences(of: "&#39;", with: "'")
                .replacingOccurrences(of: "&quot;", with: "\"")
                .replacingOccurrences(of: "&lt;", with: "<")
                .replacingOccurrences(of: "&gt;", with: ">")
                .replacingOccurrences(of: "&nbsp;", with: " ")
            cleanedBlocks.append(chunk)
        }

        let joined = cleanedBlocks.joined(separator: "\n")
        var out: [String] = []
        for raw in joined.components(separatedBy: .newlines) {
            let normalizedRaw = raw
                .replacingOccurrences(of: #"[\u2000-\u200A\u202F\u205F\u3000\u00A0]"#, with: " ", options: .regularExpression)
                .replacingOccurrences(of: #"[\u200B-\u200D\uFEFF]"#, with: "", options: .regularExpression)
            var line = normalizedRaw.trimmingCharacters(in: .whitespacesAndNewlines)
            if line.isEmpty { continue }
            // Strip Genius inline title/header prefixes or bracketed section labels like "[Chorus: HAVI]"
            line = line.replacingOccurrences(of: #"^.*?Lyrics\s*(?:\[[^\]]*\])?"#, with: "", options: .regularExpression)
            line = line.replacingOccurrences(of: #"\[[^\]]*\]"#, with: "", options: .regularExpression)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if line.isEmpty { continue }
            let lower = line.lowercased()
            if lower.hasPrefix("you might also like") || lower.hasPrefix("embed") || lower.contains("contributors") && lower.contains("translation") {
                continue
            }
            out.append(line)
        }
        return out
    }

    // MARK: - NetEase YRC & LRC Parsing

    /// Parses NetEase YRC millisecond word-by-word format: `[lineStartMs,lineDurMs](wStartMs,wDurMs,0)word`
    static func parseNetEaseYRC(_ yrc: String) -> [LyricLine] {
        guard let lineRegex = try? NSRegularExpression(pattern: #"^\[(\d+),(\d+)\](.+)$"#),
              let tokenRegex = try? NSRegularExpression(pattern: #"\((\d+),(\d+),\d+\)([^(]*)"#) else {
            return []
        }

        var rawLines: [(start: Double, end: Double, tokens: [(t0: Double, t1: Double, raw: String)])] = []

        for raw in yrc.components(separatedBy: .newlines) {
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, !trimmed.hasPrefix("{") else { continue }
            let ns = trimmed as NSString
            guard let lm = lineRegex.firstMatch(in: trimmed, range: NSRange(location: 0, length: ns.length)),
                  let lineMs = Double(ns.substring(with: lm.range(at: 1))),
                  let durMs = Double(ns.substring(with: lm.range(at: 2))) else { continue }

            let bodyRange = lm.range(at: 3)
            let tokenMatches = tokenRegex.matches(in: trimmed, range: bodyRange)
            guard !tokenMatches.isEmpty else { continue }

            var tokPairs: [(Double, Double, String)] = []
            for tm in tokenMatches {
                let wStartMs = Double(ns.substring(with: tm.range(at: 1))) ?? lineMs
                let wDurMs = Double(ns.substring(with: tm.range(at: 2))) ?? 200.0
                let tok = ns.substring(with: tm.range(at: 3))
                tokPairs.append((wStartMs / 1000.0, (wStartMs + max(40.0, wDurMs)) / 1000.0, tok))
            }

            let joinedText = tokPairs.map(\.2).joined().trimmingCharacters(in: .whitespacesAndNewlines)
            guard !joinedText.isEmpty else { continue }
            let lower = joinedText.lowercased()
            if rawLines.count < 8 && (
                lower.hasPrefix("作词") || lower.hasPrefix("作曲") || lower.hasPrefix("编曲")
                || lower.hasPrefix("producers:") || lower.hasPrefix("writers:")
                || lower.hasPrefix("mixed ") || lower.hasPrefix("mastered ")
            ) {
                continue
            }

            rawLines.append((lineMs / 1000.0, (lineMs + max(300.0, durMs)) / 1000.0, tokPairs))
        }

        // Group syllable tokens cleanly into whitespace-delimited words while preserving exact millisecond start/end cues
        var result: [LyricLine] = []
        for entry in rawLines {
            var fullLine = ""
            var words: [LyricWord] = []
            var curWordStart: Double?
            var curWordEnd: Double = 0
            var curUtf16Start = 0
            var curWordStr = ""

            func flushWord() {
                guard !curWordStr.isEmpty, let st = curWordStart else { return }
                let len = (curWordStr as NSString).length
                words.append(LyricWord(
                    id: words.count,
                    text: curWordStr,
                    utf16Start: curUtf16Start,
                    utf16Length: len,
                    startTime: st,
                    endTime: max(st + 0.06, curWordEnd)
                ))
                curWordStart = nil
                curWordStr = ""
            }

            for tok in entry.tokens {
                for ch in tok.raw {
                    if ch.isWhitespace {
                        flushWord()
                        if !fullLine.isEmpty && !(fullLine.last?.isWhitespace ?? false) {
                            fullLine.append(" ")
                        }
                    } else {
                        if curWordStart == nil {
                            curWordStart = tok.t0
                            curUtf16Start = (fullLine as NSString).length
                        }
                        curWordEnd = max(curWordEnd, tok.t1)
                        curWordStr.append(ch)
                        fullLine.append(ch)
                    }
                }
            }
            flushWord()

            let finalLine = fullLine.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !finalLine.isEmpty, !words.isEmpty else { continue }
            result.append(LyricLine(
                id: result.count,
                time: entry.start,
                endTime: entry.end,
                text: finalLine,
                words: words,
                isRTL: LyricsPayload.containsRTL(finalLine)
            ))
        }
        return result
    }

    static func parseLRC(_ lrc: String, filterMetadataCredits: Bool = false) -> (lines: [LyricLine], isWordSynced: Bool) {
        var offsetSeconds: Double = 0.0
        var entries: [(time: TimeInterval, text: String, inlineWords: [(TimeInterval, String)]?)] = []
        let tagRegex = try? NSRegularExpression(pattern: #"\[(\d{1,3}):(\d{2})(?:\.(\d{1,3}))?\]"#)
        let wordTagRegex = try? NSRegularExpression(pattern: #"<(\d{1,3}):(\d{2})(?:\.(\d{1,3}))?>([^<]*)"#)
        let offsetRegex = try? NSRegularExpression(pattern: #"\[offset:([+-]?\d+)\]"#, options: .caseInsensitive)

        var anyEnhancedWords = false
        for raw in lrc.components(separatedBy: .newlines) {
            let line = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            if line.isEmpty { continue }

            if let offsetRegex,
               let m = offsetRegex.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)),
               let r = Range(m.range(at: 1), in: line),
               let ms = Double(line[r]) {
                offsetSeconds = ms / 1000.0
                continue
            }

            guard let tagRegex else { continue }
            let nsRange = NSRange(line.startIndex..., in: line)
            let matches = tagRegex.matches(in: line, range: nsRange)
            guard !matches.isEmpty else { continue }

            let lastEnd = matches.last!.range.location + matches.last!.range.length
            let textStart = line.index(line.startIndex, offsetBy: lastEnd)
            let rawBody = String(line[textStart...]).trimmingCharacters(in: .whitespaces)

            // Parse optional Enhanced LRC `<mm:ss.xx>word` timestamps
            var inlineWords: [(TimeInterval, String)]?
            var cleanText = rawBody
            if let wordTagRegex, rawBody.contains("<") {
                let wMatches = wordTagRegex.matches(in: rawBody, range: NSRange(rawBody.startIndex..., in: rawBody))
                if !wMatches.isEmpty {
                    let nsBody = rawBody as NSString
                    var pairs: [(TimeInterval, String)] = []
                    for wm in wMatches {
                        let mins = Double(nsBody.substring(with: wm.range(at: 1))) ?? 0
                        let secs = Double(nsBody.substring(with: wm.range(at: 2))) ?? 0
                        var frac = 0.0
                        if wm.range(at: 3).location != NSNotFound {
                            let fs = nsBody.substring(with: wm.range(at: 3))
                            let fv = Double(fs) ?? 0
                            frac = fs.count == 3 ? fv / 1000.0 : (fs.count == 2 ? fv / 100.0 : fv / 10.0)
                        }
                        let wt = max(0.0, mins * 60.0 + secs + frac - offsetSeconds)
                        let wStr = nsBody.substring(with: wm.range(at: 4))
                        if !wStr.trimmingCharacters(in: .whitespaces).isEmpty {
                            pairs.append((wt, wStr))
                        }
                    }
                    if !pairs.isEmpty {
                        anyEnhancedWords = true
                        inlineWords = pairs
                        cleanText = pairs.map { $0.1 }.joined().trimmingCharacters(in: .whitespaces)
                    }
                }
            }

            if filterMetadataCredits && entries.count < 6 {
                let lower = cleanText.lowercased()
                if lower.hasPrefix("作词") || lower.hasPrefix("作曲") || lower.hasPrefix("编曲") || lower.hasPrefix("producer") {
                    continue
                }
            }

            for m in matches {
                guard let minR = Range(m.range(at: 1), in: line),
                      let secR = Range(m.range(at: 2), in: line),
                      let mins = Double(line[minR]),
                      let secs = Double(line[secR]) else { continue }

                var frac = 0.0
                if m.range(at: 3).location != NSNotFound,
                   let fracR = Range(m.range(at: 3), in: line) {
                    let fracStr = String(line[fracR])
                    let val = Double(fracStr) ?? 0.0
                    frac = fracStr.count == 3 ? (val / 1000.0) : (fracStr.count == 2 ? (val / 100.0) : (val / 10.0))
                }
                let time = max(0.0, mins * 60.0 + secs + frac - offsetSeconds)
                entries.append((time, cleanText.isEmpty ? "♪  ♪  ♪" : cleanText, inlineWords))
            }
        }

        entries.sort { $0.time < $1.time }
        var lines: [LyricLine] = []
        for (idx, item) in entries.enumerated() {
            let nextTime = (idx + 1 < entries.count) ? entries[idx + 1].time : (item.time + 3.8)
            var words: [LyricWord] = []
            if let inline = item.inlineWords {
                let spans = PhoneticLyricAligner.extractWordRanges(in: item.text)
                for (wi, sp) in spans.enumerated() {
                    let wStart = (wi < inline.count) ? inline[wi].0 : item.time
                    let wEnd = (wi + 1 < inline.count) ? inline[wi + 1].0 : max(wStart + 0.3, min(nextTime, item.time + 4.5))
                    words.append(LyricWord(
                        id: wi,
                        text: sp.word,
                        utf16Start: sp.utf16Start,
                        utf16Length: sp.utf16Length,
                        startTime: wStart,
                        endTime: max(wStart + 0.08, wEnd)
                    ))
                }
            }
            lines.append(LyricLine(
                id: idx,
                time: item.time,
                endTime: max(item.time + 0.4, nextTime),
                text: item.text,
                words: words,
                isRTL: LyricsPayload.containsRTL(item.text)
            ))
        }
        return (lines, anyEnhancedWords)
    }

    // MARK: - Provider 4: YouTube Audio Word-Level TimedText (ANDROID InnerTube)

    private struct YouTubeVideoHit {
        let videoId: String
        let title: String
        let channel: String
        let duration: Double
        let score: Double
    }

    private func fetchYouTubeTimedText(query: TrackMetadataMatcher.CleanedMetadata, duration: Double) async -> [VerifiedCandidate] {
        var searchQueries: [String] = []
        let twoArtists = query.artistTokens.prefix(2).joined(separator: " ")
        if !twoArtists.isEmpty {
            searchQueries.append("\"\(query.title)\" \(twoArtists)")
        }
        if !query.primaryArtist.isEmpty && query.primaryArtist != twoArtists {
            searchQueries.append("\"\(query.title)\" \(query.primaryArtist)")
        }
        searchQueries.append("\"\(query.title)\" official audio")
        if searchQueries.isEmpty {
            searchQueries.append(query.title)
        }

        var scoredHits: [YouTubeVideoHit] = []
        var seenIDs: Set<String> = []
        for qStr in searchQueries {
            let found = await searchYouTubeVideos(searchQuery: qStr, queryMeta: query, targetDuration: duration)
            for hit in found where seenIDs.insert(hit.videoId).inserted {
                scoredHits.append(hit)
            }
            if scoredHits.contains(where: { $0.score >= 1.6 }) { break }
        }

        scoredHits.sort { $0.score > $1.score }
        for hit in scoredHits.prefix(4) {
            if let lines = await fetchAndroidPlayerTimedText(videoId: hit.videoId, targetDuration: duration) {
                return [VerifiedCandidate(
                    lines: lines,
                    rawPlainLines: [],
                    isSynced: true,
                    isWordSynced: true,
                    isInstrumental: false,
                    score: hit.score + 8.5,
                    source: "youtube_timedtext"
                )]
            }
        }
        return []
    }

    private func searchYouTubeVideos(
        searchQuery: String,
        queryMeta: TrackMetadataMatcher.CleanedMetadata,
        targetDuration: Double
    ) async -> [YouTubeVideoHit] {
        guard !searchQuery.isEmpty,
              var comps = URLComponents(string: "https://www.youtube.com/results") else { return [] }
        comps.queryItems = [URLQueryItem(name: "search_query", value: searchQuery)]
        guard let url = comps.url else { return [] }

        var req = URLRequest(url: url)
        req.setValue("Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36", forHTTPHeaderField: "User-Agent")
        req.setValue("en-US,en;q=0.9", forHTTPHeaderField: "Accept-Language")

        let initialDataMarkers = ["var ytInitialData = ", "window[\"ytInitialData\"] = ", "ytInitialData = "]
        guard let (data, resp) = try? await session.data(for: req),
              let http = resp as? HTTPURLResponse, http.statusCode == 200,
              let html = String(data: data, encoding: .utf8),
              let jsonData = initialDataMarkers.lazy.compactMap({ Self.extractBalancedJSONObject(in: html, after: $0) }).first,
              let root = try? JSONSerialization.jsonObject(with: jsonData) else {
            return []
        }

        var rawItems: [(videoId: String, title: String, channel: String, duration: Double)] = []
        Self.collectYouTubeVideoRenderers(from: root, out: &rawItems)

        let forbiddenInTitle = ["reaction", "review", "explained", "tutorial", "guitar", "type beat", "playlist", "full album", "jukebox"]
        var hits: [YouTubeVideoHit] = []
        for item in rawItems.prefix(20) {
            if targetDuration > 60.0 && item.duration < 45.0 { continue }
            if targetDuration > 15.0 && item.duration > 5.0 && abs(item.duration - targetDuration) > 22.0 { continue }

            let lowerVid = item.title.lowercased()
            let lowerQuery = queryMeta.title.lowercased()
            if forbiddenInTitle.contains(where: { lowerVid.contains($0) && !lowerQuery.contains($0) }) {
                continue
            }

            // Evaluate metadata against both explicit (title, channel) and parsed "Artist - Title"
            let parsedDirect = TrackMetadataMatcher.matchScore(
                query: queryMeta,
                queryDuration: targetDuration,
                candidateTitle: item.title,
                candidateArtist: item.channel,
                candidateDuration: item.duration,
                maxDurationDriftSeconds: 22.0
            )
            let cleanedVideo = TrackMetadataMatcher.clean(title: item.title, artist: "", album: "")
            let combinedArtist = [cleanedVideo.artist, item.channel].filter { !$0.isEmpty }.joined(separator: ", ")
            let parsedSplit = TrackMetadataMatcher.matchScore(
                query: queryMeta,
                queryDuration: targetDuration,
                candidateTitle: cleanedVideo.title,
                candidateArtist: combinedArtist.isEmpty ? item.channel : combinedArtist,
                candidateDuration: item.duration,
                maxDurationDriftSeconds: 22.0
            )

            // Fallback heuristic when YouTube packs "Track | Artist1 | Artist2" onto an unrelated uploader channel
            let looseMatch: Double? = {
                let titleSim = TrackMetadataMatcher.tokenSimilarity(queryMeta.title, cleanedVideo.title)
                guard titleSim >= 0.72 else { return nil }
                // Confirm no remix/lofi/live mismatch via matchScore check with exact artist
                let fullCandText = TrackMetadataMatcher.normalizeForComparison("\(item.title) \(item.channel)")
                let hasArtistMention = queryMeta.artistTokens.isEmpty || queryMeta.artistTokens.contains { tok in
                    let nt = TrackMetadataMatcher.normalizeForComparison(tok)
                    return nt.count >= 3 && fullCandText.contains(nt)
                }
                guard hasArtistMention else { return nil }
                // Validate version tag compatibility
                guard TrackMetadataMatcher.matchScore(
                    query: queryMeta,
                    queryDuration: targetDuration,
                    candidateTitle: cleanedVideo.title,
                    candidateArtist: queryMeta.artist,
                    candidateDuration: item.duration,
                    maxDurationDriftSeconds: 22.0
                ) != nil else { return nil }
                let diff = abs(item.duration - targetDuration)
                let durBonus = diff <= 3.0 ? 0.35 : (diff <= 8.0 ? 0.20 : 0.0)
                return titleSim + 0.70 + durBonus
            }()

            guard let score = [parsedDirect, parsedSplit, looseMatch].compactMap({ $0 }).max() else {
                continue
            }
            hits.append(YouTubeVideoHit(
                videoId: item.videoId,
                title: item.title,
                channel: item.channel,
                duration: item.duration,
                score: score
            ))
        }
        return hits
    }

    private func fetchAndroidPlayerTimedText(videoId: String, targetDuration: Double) async -> [LyricLine]? {
        guard let playerURL = URL(string: "https://www.youtube.com/youtubei/v1/player") else { return nil }
        let clients: [(name: String, version: String, userAgent: String)] = [
            ("ANDROID", "20.10.38", "com.google.android.youtube/20.10.38 (Linux; U; Android 14)"),
            ("ANDROID_VR", "1.60.19", "com.google.android.apps.youtube.vr.oculus/1.60.19 (Linux; U; Android 14)")
        ]

        for client in clients {
            let body: [String: Any] = [
                "context": [
                    "client": [
                        "clientName": client.name,
                        "clientVersion": client.version,
                        "androidSdkVersion": 34,
                        "hl": "en",
                        "gl": "US"
                    ]
                ],
                "videoId": videoId
            ]
            guard let bodyData = try? JSONSerialization.data(withJSONObject: body) else { continue }

            var req = URLRequest(url: playerURL)
            req.httpMethod = "POST"
            req.httpBody = bodyData
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.setValue(client.userAgent, forHTTPHeaderField: "User-Agent")

            guard let (data, resp) = try? await session.data(for: req),
                  let http = resp as? HTTPURLResponse, http.statusCode == 200,
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                continue
            }

            if targetDuration > 15.0,
               let details = json["videoDetails"] as? [String: Any],
               let lenStr = details["lengthSeconds"] as? String,
               let lenSec = Double(lenStr),
               lenSec > 10.0,
               abs(lenSec - targetDuration) > 22.0 {
                return nil
            }

            guard let captions = json["captions"] as? [String: Any],
                  let renderer = captions["playerCaptionsTracklistRenderer"] as? [String: Any],
                  let tracks = renderer["captionTracks"] as? [[String: Any]],
                  !tracks.isEmpty else {
                continue
            }

            // Prefer ASR word-by-word `<s t="...">` speech alignment first so Genius lyrics align directly onto vocal audio cues;
            // fall back to manual subtitle tracks if no ASR track exists.
            let sortedTracks = tracks.sorted { lhs, rhs in
                let lIsAsr = (lhs["kind"] as? String) == "asr"
                let rIsAsr = (rhs["kind"] as? String) == "asr"
                return lIsAsr && !rIsAsr
            }

            for track in sortedTracks {
                guard let baseStr = track["baseUrl"] as? String,
                      let capURL = URL(string: baseStr) else { continue }
                var capReq = URLRequest(url: capURL)
                capReq.setValue(client.userAgent, forHTTPHeaderField: "User-Agent")

                guard let (xmlData, capResp) = try? await session.data(for: capReq),
                      let capHttp = capResp as? HTTPURLResponse, capHttp.statusCode == 200,
                      !xmlData.isEmpty else { continue }

                let parsedLines = Self.parseYouTubeTimedTextXML(xmlData)
                let wordCount = parsedLines.reduce(0) { $0 + $1.words.count }
                if wordCount >= 12 {
                    return parsedLines
                }
            }
        }
        return nil
    }

    private static func extractBalancedJSONObject(in text: String, after marker: String) -> Data? {
        guard let markerRange = text.range(of: marker),
              let startIdx = text[markerRange.upperBound...].firstIndex(of: "{") else {
            return nil
        }
        var depth = 0
        var inString = false
        var escaped = false
        var idx = startIdx
        let utf8End = text.endIndex

        while idx < utf8End {
            let ch = text[idx]
            if escaped {
                escaped = false
            } else if inString {
                if ch == "\\" { escaped = true }
                else if ch == "\"" { inString = false }
            } else {
                if ch == "\"" { inString = true }
                else if ch == "{" { depth += 1 }
                else if ch == "}" {
                    depth -= 1
                    if depth == 0 {
                        let jsonSlice = text[startIdx...idx]
                        return String(jsonSlice).data(using: .utf8)
                    }
                }
            }
            idx = text.index(after: idx)
        }
        return nil
    }

    private static func collectYouTubeVideoRenderers(
        from node: Any,
        out: inout [(videoId: String, title: String, channel: String, duration: Double)]
    ) {
        if let dict = node as? [String: Any] {
            if let vid = dict["videoId"] as? String,
               vid.count == 11,
               let lenObj = dict["lengthText"] as? [String: Any],
               let lenText = lenObj["simpleText"] as? String,
               let dur = parseYouTubeDurationText(lenText) {
                let title: String = {
                    if let tObj = dict["title"] as? [String: Any] {
                        if let s = tObj["simpleText"] as? String { return s }
                        if let runs = tObj["runs"] as? [[String: Any]] {
                            return runs.compactMap { $0["text"] as? String }.joined()
                        }
                    }
                    return ""
                }()
                let channel: String = {
                    for key in ["ownerText", "longBylineText", "shortBylineText"] {
                        if let bObj = dict[key] as? [String: Any],
                           let runs = bObj["runs"] as? [[String: Any]],
                           let first = runs.first?["text"] as? String {
                            return first
                        }
                    }
                    return ""
                }()
                if !title.isEmpty {
                    out.append((vid, title, channel, dur))
                }
            }
            for (_, v) in dict {
                collectYouTubeVideoRenderers(from: v, out: &out)
            }
        } else if let arr = node as? [Any] {
            for item in arr {
                collectYouTubeVideoRenderers(from: item, out: &out)
            }
        }
    }

    private static func parseYouTubeDurationText(_ text: String) -> Double? {
        let parts = text.trimmingCharacters(in: .whitespacesAndNewlines)
            .split(separator: ":")
            .compactMap { Double($0) }
        guard !parts.isEmpty else { return nil }
        if parts.count == 2 { return parts[0] * 60.0 + parts[1] }
        if parts.count == 3 { return parts[0] * 3600.0 + parts[1] * 60.0 + parts[2] }
        return nil
    }

    private final class TimedTextXMLParserDelegate: NSObject, XMLParserDelegate {
        struct RawParagraph {
            let startSec: Double
            let durSec: Double
            var words: [(start: Double, text: String)]
            var fallbackText: String
            var hasSpanChildren: Bool
        }

        var paragraphs: [RawParagraph] = []
        private var activeP: RawParagraph?
        private var inSpan = false
        private var spanStartSec: Double = 0
        private var spanBuffer = ""

        func parser(
            _ parser: XMLParser,
            didStartElement elementName: String,
            namespaceURI: String?,
            qualifiedName qName: String?,
            attributes attributeDict: [String: String] = [:]
        ) {
            if elementName == "p" {
                guard let tStr = attributeDict["t"], let tMs = Double(tStr) else {
                    activeP = nil
                    return
                }
                let dMs = Double(attributeDict["d"] ?? "") ?? 2400.0
                activeP = RawParagraph(
                    startSec: tMs / 1000.0,
                    durSec: max(0.3, dMs / 1000.0),
                    words: [],
                    fallbackText: "",
                    hasSpanChildren: false
                )
            } else if elementName == "s", activeP != nil {
                activeP?.hasSpanChildren = true
                inSpan = true
                let offMs = Double(attributeDict["t"] ?? "0") ?? 0.0
                spanStartSec = activeP!.startSec + max(0.0, offMs) / 1000.0
                spanBuffer = ""
            }
        }

        func parser(_ parser: XMLParser, foundCharacters string: String) {
            if inSpan {
                spanBuffer += string
            } else if activeP != nil {
                activeP?.fallbackText += string
            }
        }

        func parser(
            _ parser: XMLParser,
            didEndElement elementName: String,
            namespaceURI: String?,
            qualifiedName qName: String?
        ) {
            if elementName == "s" {
                if inSpan {
                    let cleanedSpan = spanBuffer
                        .replacingOccurrences(of: #"\[[^\]]*\]"#, with: " ", options: .regularExpression)
                        .replacingOccurrences(of: "♪", with: " ")
                    let tokens = cleanedSpan.split(whereSeparator: { $0.isWhitespace }).map(String.init)
                    for (idx, tok) in tokens.enumerated() {
                        if !Self.isStageMarkerToken(tok) {
                            activeP?.words.append((spanStartSec + Double(idx) * 0.14, tok))
                        }
                    }
                }
                inSpan = false
                spanBuffer = ""
            } else if elementName == "p" {
                if let p = activeP {
                    paragraphs.append(p)
                }
                activeP = nil
            }
        }

        private static func isStageMarkerToken(_ tok: String) -> Bool {
            let trimmed = tok.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty || trimmed == "♪" || trimmed == "__" { return true }
            if (trimmed.hasPrefix("[") && trimmed.hasSuffix("]")) || trimmed.hasPrefix("[") || trimmed.hasSuffix("]") {
                return true
            }
            return false
        }
    }

    static func parseYouTubeTimedTextXML(_ data: Data) -> [LyricLine] {
        let delegate = TimedTextXMLParserDelegate()
        let parser = XMLParser(data: data)
        parser.delegate = delegate
        guard parser.parse() else { return [] }

        var flatWords: [(start: Double, text: String)] = []
        for p in delegate.paragraphs {
            if p.hasSpanChildren {
                for w in p.words {
                    flatWords.append(w)
                }
            } else {
                // Remove `[Music]` / `[संगीत]` markers and parenthetical bilingual translation lines in manual subtitles
                let stripped = p.fallbackText
                    .replacingOccurrences(of: #"\n\s*\([^\)]*\)"#, with: " ", options: .regularExpression)
                    .replacingOccurrences(of: #"\[[^\]]*\]"#, with: " ", options: .regularExpression)
                    .replacingOccurrences(of: "♪", with: " ")
                let toks = stripped.split(whereSeparator: { $0.isWhitespace }).map(String.init)
                guard !toks.isEmpty else { continue }
                let step = min(0.45, p.durSec / Double(max(1, toks.count)))
                for (wi, tok) in toks.enumerated() {
                    flatWords.append((p.startSec + Double(wi) * step, tok))
                }
            }
        }

        flatWords.sort { $0.start < $1.start }
        guard !flatWords.isEmpty else { return [] }

        // Group into natural lines around gaps >= 0.75s or <= 9 words per line
        var lineChunks: [[(start: Double, text: String)]] = []
        var cur: [(start: Double, text: String)] = []
        for w in flatWords {
            if let prev = cur.last {
                let gap = w.start - prev.start
                if gap >= 0.75 || cur.count >= 9 {
                    lineChunks.append(cur)
                    cur = [w]
                    continue
                }
            }
            cur.append(w)
        }
        if !cur.isEmpty { lineChunks.append(cur) }

        var out: [LyricLine] = []
        for (li, chunk) in lineChunks.enumerated() {
            let lineText = chunk.map(\.text).joined(separator: " ")
            let spans = PhoneticLyricAligner.extractWordRanges(in: lineText)
            guard !spans.isEmpty else { continue }

            let tStart = chunk[0].start
            let nextChunkStart: Double = (li + 1 < lineChunks.count) ? lineChunks[li + 1][0].start : (chunk.last!.start + 2.2)
            let tEnd = max(tStart + 0.45, min(nextChunkStart, chunk.last!.start + 0.6))

            var lyricWords: [LyricWord] = []
            for (wi, sp) in spans.enumerated() {
                let wStart = (wi < chunk.count) ? chunk[wi].start : tStart
                let wEnd: Double = (wi + 1 < chunk.count)
                    ? max(wStart + 0.06, chunk[wi + 1].start)
                    : max(wStart + 0.12, tEnd)
                lyricWords.append(LyricWord(
                    id: wi,
                    text: sp.word,
                    utf16Start: sp.utf16Start,
                    utf16Length: sp.utf16Length,
                    startTime: wStart,
                    endTime: wEnd
                ))
            }

            out.append(LyricLine(
                id: out.count,
                time: tStart,
                endTime: tEnd,
                text: lineText,
                words: lyricWords,
                isRTL: LyricsPayload.containsRTL(lineText)
            ))
        }
        return out
    }

    // MARK: - Disk Cache

    private func diskFileURL(for trackKey: String) -> URL? {
        guard let dir = cacheDirectory else { return nil }
        let digest = SHA256.hash(data: Data(trackKey.utf8))
        let hex = digest.map { String(format: "%02x", $0) }.joined()
        return dir.appendingPathComponent("\(hex).json")
    }

    private func loadFromDisk(trackKey: String) -> LyricsPayload? {
        guard let url = diskFileURL(for: trackKey),
              FileManager.default.fileExists(atPath: url.path),
              let data = try? Data(contentsOf: url),
              let payload = try? JSONDecoder().decode(LyricsPayload.self, from: data) else {
            return nil
        }
        DiskCacheUtility.touch(url)
        return payload
    }

    private func saveToDisk(_ payload: LyricsPayload, trackKey: String) {
        guard let url = diskFileURL(for: trackKey),
              let data = try? JSONEncoder().encode(payload) else {
            return
        }
        try? data.write(to: url, options: .atomic)
    }
}
