import AppKit
import CryptoKit
import Foundation

actor ArtworkEnrichmentService {
    static let shared = ArtworkEnrichmentService()

    private struct Candidate {
        let imageURL: URL
        let score: Double
        let source: String
        let isLikelySquare: Bool
    }

    private struct DownloadedArt {
        let data: Data
        let image: NSImage
        let width: Int
        let height: Int
        let qualityScore: Double

        var minDim: Int { min(width, height) }
        var aspectRatio: Double {
            guard minDim > 0 else { return 99.0 }
            return Double(max(width, height)) / Double(minDim)
        }
        var isSquare: Bool { aspectRatio <= 1.15 }
    }

    private struct SearchOutcome {
        let candidates: [Candidate]
        let hadNetworkError: Bool
    }

    private var memoryCache = BoundedMemoryCache<NSImage>(maxItems: 24, negativeTTL: 300)
    private var inFlightTasks: [String: Task<NSImage?, Never>] = [:]
    private var didScheduleDiskPrune = false
    private let session: URLSession

    private static let maxDiskCacheFiles = 180

    private lazy var cacheDirectory: URL? = {
        guard let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first else {
            return nil
        }
        let dir = base.appendingPathComponent("com.armank.vinyl/v5/artwork", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }()

    private init() {
        let cfg = URLSessionConfiguration.default
        cfg.timeoutIntervalForRequest = 7.5
        cfg.timeoutIntervalForResource = 12.0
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

    func cachedArtworkIfAvailable(
        title: String,
        artist: String,
        album: String
    ) -> NSImage? {
        let cleaned = TrackMetadataMatcher.clean(title: title, artist: artist, album: album)
        guard !cleaned.title.isEmpty else { return nil }
        let key = "\(cleaned.artist.lowercased())|\(cleaned.title.lowercased())|\(cleaned.album.lowercased())"
        if let hit = memoryCache.get(key) { return hit }
        if let diskHit = loadFromDisk(key: key) {
            memoryCache.set(diskHit, forKey: key)
            return diskHit
        }
        return nil
    }

    func fetchVerifiedArtwork(
        title: String,
        artist: String,
        album: String,
        duration: Double
    ) async -> NSImage? {
        scheduleDiskPruneIfNeeded()
        let cleaned = TrackMetadataMatcher.clean(title: title, artist: artist, album: album)
        guard !cleaned.title.isEmpty else { return nil }

        let key = "\(cleaned.artist.lowercased())|\(cleaned.title.lowercased())|\(cleaned.album.lowercased())"
        if let hit = memoryCache.get(key) { return hit }
        if memoryCache.isNegativelyCached(key) { return nil }
        if let diskHit = loadFromDisk(key: key) {
            memoryCache.set(diskHit, forKey: key)
            return diskHit
        }
        if let existingTask = inFlightTasks[key] {
            return await existingTask.value
        }

        let task = Task<NSImage?, Never> {
            await self.performFetchVerifiedArtwork(cleaned: cleaned, key: key, duration: duration)
        }
        inFlightTasks[key] = task
        let result = await task.value
        inFlightTasks.removeValue(forKey: key)
        return result
    }

    private func performFetchVerifiedArtwork(
        cleaned: TrackMetadataMatcher.CleanedMetadata,
        key: String,
        duration: Double
    ) async -> NSImage? {
        // Run iTunes (2000px+), NetEase Raw Master (up to 3000px), Genius (1000px PNG), Deezer (1000px), and Web Music Fallback in parallel
        var candidates: [Candidate] = []
        var anyNetworkError = false
        await withTaskGroup(of: SearchOutcome.self) { group in
            group.addTask { await self.searchITunes(query: cleaned, duration: duration) }
            group.addTask { await self.searchNetEase(query: cleaned, duration: duration) }
            group.addTask { await self.searchGenius(query: cleaned) }
            group.addTask { await self.searchDeezer(query: cleaned, duration: duration) }
            for await batch in group {
                candidates.append(contentsOf: batch.candidates)
                if batch.hadNetworkError { anyNetworkError = true }
            }
        }

        // If primary music APIs yielded no high-confidence square match, search DuckDuckGo with full song + artist across Apple Music / Spotify / Genius / YouTube
        if !candidates.contains(where: { $0.score >= 1.60 && $0.isLikelySquare }) {
            let webFallback = await searchDuckDuckGoMusicArtwork(query: cleaned)
            candidates.append(contentsOf: webFallback.candidates)
            if webFallback.hadNetworkError { anyNetworkError = true }
        }

        let sorted = candidates
            .filter { $0.score >= 1.40 }
            .sorted {
                if $0.isLikelySquare != $1.isLikelySquare {
                    return $0.isLikelySquare
                }
                return $0.score > $1.score
            }

        guard !sorted.isEmpty else {
            if !anyNetworkError {
                memoryCache.markNegative(key)
            }
            return nil
        }

        var bestArt: DownloadedArt?
        for cand in sorted.prefix(5) {
            guard let dl = await downloadVerifiedImage(from: cand.imageURL, matchScore: cand.score) else {
                continue
            }
            if bestArt == nil || dl.qualityScore > bestArt!.qualityScore {
                bestArt = dl
            }
            // Stop as soon as we have a crisp high-res square studio master
            if dl.isSquare && dl.minDim >= 950 && dl.data.count >= 60_000 {
                break
            }
        }

        guard let chosen = bestArt else {
            return nil
        }
        memoryCache.set(chosen.image, forKey: key)
        saveToDisk(chosen.data, key: key)
        return chosen.image
    }

    private func downloadVerifiedImage(from url: URL, matchScore: Double) async -> DownloadedArt? {
        do {
            var req = URLRequest(url: url)
            req.setValue("Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36", forHTTPHeaderField: "User-Agent")
            if let host = url.host?.lowercased(), host.contains("music.126.net") {
                req.setValue("https://music.163.com/", forHTTPHeaderField: "Referer")
            }
            let (data, resp) = try await session.data(for: req)
            guard let http = resp as? HTTPURLResponse, http.statusCode == 200,
                  let image = NSImage(data: data),
                  let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
                return nil
            }
            let w = cg.width
            let h = cg.height
            let minDim = min(w, h)
            guard minDim >= 280 else { return nil }

            let ratio = Double(max(w, h)) / Double(minDim)
            let isSquare = ratio <= 1.15
            let resBonus: Double = minDim >= 1000 ? 0.55 : (minDim >= 750 ? 0.35 : (minDim >= 500 ? 0.12 : -0.35))
            let shapeBonus: Double = isSquare ? 0.45 : (ratio <= 1.35 ? 0.0 : -0.35)
            let total = matchScore + resBonus + shapeBonus
            return DownloadedArt(data: data, image: image, width: w, height: h, qualityScore: total)
        } catch {
            return nil
        }
    }

    private func diskFileURL(for key: String) -> URL? {
        guard let dir = cacheDirectory else { return nil }
        let digest = SHA256.hash(data: Data(key.utf8))
        let hex = digest.map { String(format: "%02x", $0) }.joined()
        return dir.appendingPathComponent("\(hex).img")
    }

    private func loadFromDisk(key: String) -> NSImage? {
        guard let url = diskFileURL(for: key),
              let data = try? Data(contentsOf: url),
              let image = NSImage(data: data),
              let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil),
              min(cg.width, cg.height) >= 480 else {
            return nil
        }
        DiskCacheUtility.touch(url)
        return image
    }

    private func saveToDisk(_ data: Data, key: String) {
        guard let url = diskFileURL(for: key) else { return }
        try? data.write(to: url, options: .atomic)
    }

    // MARK: - Provider 1: iTunes Search (Up to 2000x2000 Apple MZStatic Masters)

    private func searchITunes(query: TrackMetadataMatcher.CleanedMetadata, duration: Double) async -> SearchOutcome {
        let localCountry = Locale.current.region?.identifier ?? "US"
        let countries = Array(Set([localCountry, "US"]))
        let terms = Array(Set([
            [query.title, query.artist].filter { !$0.isEmpty }.joined(separator: " "),
            [query.primaryArtist, query.title].filter { !$0.isEmpty }.joined(separator: " "),
            query.title
        ])).filter { !$0.isEmpty }

        var results: [Candidate] = []
        var hadError = false
        for country in countries {
            for term in terms {
                guard var comps = URLComponents(string: "https://itunes.apple.com/search") else { continue }
                comps.queryItems = [
                    URLQueryItem(name: "term", value: term),
                    URLQueryItem(name: "media", value: "music"),
                    URLQueryItem(name: "entity", value: "song"),
                    URLQueryItem(name: "country", value: country),
                    URLQueryItem(name: "limit", value: "8")
                ]
                guard let url = comps.url,
                      let (data, resp) = try? await session.data(from: url),
                      let http = resp as? HTTPURLResponse else {
                    hadError = true
                    continue
                }
                guard http.statusCode == 200 else {
                    if http.statusCode >= 500 || http.statusCode == 429 { hadError = true }
                    continue
                }
                guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                      let items = json["results"] as? [[String: Any]] else { continue }

                for item in items {
                    guard let candTitle = item["trackName"] as? String,
                          let candArtist = item["artistName"] as? String,
                          let rawArt = (item["artworkUrl100"] as? String) ?? (item["artworkUrl60"] as? String) else { continue }
                    let candAlbum = (item["collectionName"] as? String) ?? ""
                    let candDur = (item["trackTimeMillis"] as? Double).map { $0 / 1000.0 }

                    if let score = TrackMetadataMatcher.matchScore(
                        query: query,
                        queryDuration: duration,
                        candidateTitle: candTitle,
                        candidateArtist: candArtist,
                        candidateAlbum: candAlbum,
                        candidateDuration: candDur
                    ) {
                        let masterURLStr = rawArt.replacingOccurrences(
                            of: #"\d+x\d+bb"#,
                            with: "2000x2000bb",
                            options: .regularExpression
                        )
                        if let artURL = URL(string: masterURLStr) {
                            results.append(Candidate(imageURL: artURL, score: score + 0.16, source: "itunes", isLikelySquare: true))
                        }
                    }
                }
                if !results.isEmpty { return SearchOutcome(candidates: results, hadNetworkError: false) }
            }
        }
        return SearchOutcome(candidates: results, hadNetworkError: hadError)
    }

    // MARK: - Provider 2: NetEase Cloud Music Raw Master (Up to 3000x3000 Uncompressed)

    private func searchNetEase(query: TrackMetadataMatcher.CleanedMetadata, duration: Double) async -> SearchOutcome {
        let terms = Array(Set([
            [query.title, query.artist].filter { !$0.isEmpty }.joined(separator: " "),
            [query.title, query.primaryArtist].filter { !$0.isEmpty }.joined(separator: " ")
        ])).filter { !$0.isEmpty }

        var results: [Candidate] = []
        var hadError = false

        for term in terms {
            guard let searchURL = URL(string: "https://music.163.com/api/cloudsearch/pc") else { continue }
            var comps = URLComponents()
            comps.queryItems = [
                URLQueryItem(name: "s", value: term),
                URLQueryItem(name: "type", value: "1"),
                URLQueryItem(name: "limit", value: "6"),
                URLQueryItem(name: "offset", value: "0")
            ]
            guard let bodyData = comps.percentEncodedQuery?.data(using: .utf8) else { continue }

            var req = URLRequest(url: searchURL)
            req.httpMethod = "POST"
            req.httpBody = bodyData
            req.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
            req.setValue("https://music.163.com/", forHTTPHeaderField: "Referer")
            req.setValue("Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36", forHTTPHeaderField: "User-Agent")

            guard let (data, resp) = try? await session.data(for: req),
                  let http = resp as? HTTPURLResponse else {
                hadError = true
                continue
            }
            guard http.statusCode == 200 else {
                if http.statusCode >= 500 || http.statusCode == 429 || http.statusCode == 403 { hadError = true }
                continue
            }
            guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let result = json["result"] as? [String: Any],
                  let songs = result["songs"] as? [[String: Any]] else { continue }

            var scoredSongs: [(id: Int, score: Double, picUrl: String?)] = []
            for song in songs.prefix(5) {
                guard let songId = song["id"] as? Int,
                      let candTitle = song["name"] as? String else { continue }
                let arList = (song["ar"] as? [[String: Any]]) ?? (song["artists"] as? [[String: Any]]) ?? []
                let artists = arList.compactMap { $0["name"] as? String }
                let candArtist = artists.joined(separator: ", ")
                let albumDict = (song["al"] as? [String: Any]) ?? (song["album"] as? [String: Any])
                let candAlbum = (albumDict?["name"] as? String) ?? ""
                let directPic = albumDict?["picUrl"] as? String
                let candDur = ((song["dt"] as? Double) ?? (song["duration"] as? Double)).map { $0 / 1000.0 }

                if let score = TrackMetadataMatcher.matchScore(
                    query: query,
                    queryDuration: duration,
                    candidateTitle: candTitle,
                    candidateArtist: candArtist,
                    candidateAlbum: candAlbum,
                    candidateDuration: candDur,
                    maxDurationDriftSeconds: 20.0
                ) {
                    scoredSongs.append((songId, score, directPic))
                }
            }
            scoredSongs.sort { $0.score > $1.score }

            for match in scoredSongs.prefix(2) {
                var picUrl = match.picUrl ?? ""
                if picUrl.isEmpty || picUrl.hasSuffix("/0.jpg") {
                    guard let detailURL = URL(string: "https://music.163.com/api/song/detail/?id=\(match.id)&ids=%5B\(match.id)%5D") else { continue }
                    var dreq = URLRequest(url: detailURL)
                    dreq.setValue("https://music.163.com/", forHTTPHeaderField: "Referer")
                    dreq.setValue("Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7)", forHTTPHeaderField: "User-Agent")
                    guard let (ddata, dresp) = try? await session.data(for: dreq),
                          let dhttp = dresp as? HTTPURLResponse, dhttp.statusCode == 200,
                          let djson = try? JSONSerialization.jsonObject(with: ddata) as? [String: Any],
                          let detailSongs = djson["songs"] as? [[String: Any]],
                          let firstSong = detailSongs.first,
                          let albumObj = firstSong["album"] as? [String: Any],
                          let fetchedPic = albumObj["picUrl"] as? String else { continue }
                    picUrl = fetchedPic
                }
                guard !picUrl.isEmpty, !picUrl.hasSuffix("/0.jpg") else { continue }

                if picUrl.hasPrefix("http://") {
                    picUrl = "https://" + picUrl.dropFirst("http://".count)
                }
                // Request full uncompressed NetEase master (without ?param= downscaling/recompression)
                if let artURL = URL(string: picUrl) {
                    results.append(Candidate(imageURL: artURL, score: match.score + 0.14, source: "netease-raw", isLikelySquare: true))
                }
            }
            if !results.isEmpty { break }
        }
        return SearchOutcome(candidates: results, hadNetworkError: hadError)
    }

    // MARK: - Provider 3: Genius High-Res Cover Search

    private func searchGenius(query: TrackMetadataMatcher.CleanedMetadata) async -> SearchOutcome {
        let searchTerms = Array(Set([
            [query.title, query.artist].filter { !$0.isEmpty }.joined(separator: " "),
            [query.title, query.primaryArtist].filter { !$0.isEmpty }.joined(separator: " ")
        ])).filter { !$0.isEmpty }

        var results: [Candidate] = []
        var hadError = false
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
                hadError = true
                continue
            }
            guard http.statusCode == 200 else {
                if http.statusCode == 403 || http.statusCode == 429 || http.statusCode >= 500 {
                    hadError = true
                }
                continue
            }
            guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let response = json["response"] as? [String: Any],
                  let sections = response["sections"] as? [[String: Any]] else { continue }

            for sec in sections where sec["type"] as? String == "song" || sec["type"] as? String == "top_hit" {
                guard let hits = sec["hits"] as? [[String: Any]] else { continue }
                for hit in hits {
                    guard let res = hit["result"] as? [String: Any],
                          let rawTitle = res["title"] as? String else { continue }

                    let primary = (res["primary_artist"] as? [String: Any])?["name"] as? String ?? ""
                    let rawArtists = (res["artist_names"] as? String) ?? primary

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

                    guard let score = TrackMetadataMatcher.matchScore(
                        query: query,
                        queryDuration: 0,
                        candidateTitle: evalTitle,
                        candidateArtist: evalArtists
                    ) else { continue }

                    let songArt = res["song_art_image_url"] as? String
                    let headerArt = res["header_image_url"] as? String
                    if let sArt = songArt, !sArt.contains("default_cover"), let u = URL(string: sArt) {
                        results.append(Candidate(imageURL: u, score: score + 0.12, source: "genius-song", isLikelySquare: true))
                    } else if let hArt = headerArt, !hArt.contains("default_cover"), let u = URL(string: hArt) {
                        results.append(Candidate(imageURL: u, score: score + 0.02, source: "genius-header", isLikelySquare: false))
                    }
                }
            }
            if !results.isEmpty { break }
        }
        return SearchOutcome(candidates: results, hadNetworkError: hadError)
    }

    // MARK: - Provider 4: Deezer XL Artwork (1000x1000)

    private func searchDeezer(query: TrackMetadataMatcher.CleanedMetadata, duration: Double) async -> SearchOutcome {
        let term = [query.title, query.primaryArtist].filter { !$0.isEmpty }.joined(separator: " ")
        guard !term.isEmpty,
              var comps = URLComponents(string: "https://api.deezer.com/search") else {
            return SearchOutcome(candidates: [], hadNetworkError: false)
        }
        comps.queryItems = [
            URLQueryItem(name: "q", value: term),
            URLQueryItem(name: "limit", value: "6")
        ]
        guard let url = comps.url,
              let (data, resp) = try? await session.data(from: url),
              let http = resp as? HTTPURLResponse else {
            return SearchOutcome(candidates: [], hadNetworkError: true)
        }
        guard http.statusCode == 200,
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let items = json["data"] as? [[String: Any]] else {
            return SearchOutcome(candidates: [], hadNetworkError: http.statusCode >= 500 || http.statusCode == 429)
        }

        var results: [Candidate] = []
        for item in items {
            guard let candTitle = item["title"] as? String,
                  let artistObj = item["artist"] as? [String: Any],
                  let candArtist = artistObj["name"] as? String,
                  let albumObj = item["album"] as? [String: Any],
                  let xl = (albumObj["cover_xl"] as? String) ?? (albumObj["cover_big"] as? String),
                  let artURL = URL(string: xl) else { continue }
            let candAlbum = (albumObj["title"] as? String) ?? ""
            let candDur = item["duration"] as? Double

            if let score = TrackMetadataMatcher.matchScore(
                query: query,
                queryDuration: duration,
                candidateTitle: candTitle,
                candidateArtist: candArtist,
                candidateAlbum: candAlbum,
                candidateDuration: candDur
            ) {
                results.append(Candidate(imageURL: artURL, score: score + 0.10, source: "deezer", isLikelySquare: true))
            }
        }
        return SearchOutcome(candidates: results, hadNetworkError: false)
    }

    // MARK: - Provider 5: Internet Music Page Artwork Fallback (DuckDuckGo -> Apple Music / Spotify / Genius / YouTube maxres)

    private func searchDuckDuckGoMusicArtwork(query: TrackMetadataMatcher.CleanedMetadata) async -> SearchOutcome {
        let fullQuery = [query.title, query.artist.isEmpty ? query.primaryArtist : query.artist, "song"]
            .filter { !$0.isEmpty }
            .joined(separator: " ")
        guard !fullQuery.isEmpty,
              var comps = URLComponents(string: "https://html.duckduckgo.com/html/") else {
            return SearchOutcome(candidates: [], hadNetworkError: false)
        }
        comps.queryItems = [URLQueryItem(name: "q", value: fullQuery)]
        guard let url = comps.url else { return SearchOutcome(candidates: [], hadNetworkError: false) }

        var req = URLRequest(url: url)
        req.setValue("Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36", forHTTPHeaderField: "User-Agent")
        req.setValue("en-US,en;q=0.9", forHTTPHeaderField: "Accept-Language")

        guard let (data, resp) = try? await session.data(for: req),
              let http = resp as? HTTPURLResponse, http.statusCode == 200,
              let html = String(data: data, encoding: .utf8) else {
            return SearchOutcome(candidates: [], hadNetworkError: true)
        }

        guard let linkRegex = try? NSRegularExpression(pattern: #"uddg=([^"&]+)"#),
              let ogRegex = try? NSRegularExpression(pattern: #"<meta[^>]*property=["']og:image["'][^>]*content=["']([^"']+)["']"#) else {
            return SearchOutcome(candidates: [], hadNetworkError: false)
        }

        let matches = linkRegex.matches(in: html, range: NSRange(html.startIndex..., in: html))
        var musicPages: [URL] = []
        var youtubeIDs: [String] = []

        for m in matches {
            guard let r = Range(m.range(at: 1), in: html),
                  let decoded = String(html[r]).removingPercentEncoding,
                  let pageURL = URL(string: decoded),
                  let host = pageURL.host?.lowercased() else { continue }

            if host.contains("genius.com") || host.contains("music.apple.com") || host.contains("open.spotify.com") {
                if !musicPages.contains(pageURL) && musicPages.count < 3 {
                    musicPages.append(pageURL)
                }
            } else if (host.contains("youtube.com") || host.contains("youtu.be")),
                      youtubeIDs.isEmpty {
                if let uc = URLComponents(url: pageURL, resolvingAgainstBaseURL: false),
                   let vid = uc.queryItems?.first(where: { $0.name == "v" })?.value,
                   !vid.isEmpty {
                    youtubeIDs.append(vid)
                } else if host.contains("youtu.be") {
                    let vid = pageURL.lastPathComponent
                    if !vid.isEmpty { youtubeIDs.append(vid) }
                }
            }
        }

        var results: [Candidate] = []
        for pageURL in musicPages {
            var pReq = URLRequest(url: pageURL)
            pReq.setValue("Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36", forHTTPHeaderField: "User-Agent")
            guard let (pdata, presp) = try? await session.data(for: pReq),
                  let phttp = presp as? HTTPURLResponse, phttp.statusCode == 200,
                  let pHtml = String(data: pdata, encoding: .utf8),
                  let ogMatch = ogRegex.firstMatch(in: pHtml, range: NSRange(pHtml.startIndex..., in: pHtml)),
                  let ogRange = Range(ogMatch.range(at: 1), in: pHtml) else { continue }

            var artStr = String(pHtml[ogRange]).replacingOccurrences(of: "&amp;", with: "&")
            if artStr.contains("mzstatic.com") {
                artStr = artStr.replacingOccurrences(of: #"\d+x\d+bb"#, with: "2000x2000bb", options: .regularExpression)
            }
            if !artStr.contains("default_cover"), let artURL = URL(string: artStr) {
                results.append(Candidate(imageURL: artURL, score: 1.72, source: "ddg-music-og", isLikelySquare: true))
                break
            }
        }

        for vid in youtubeIDs.prefix(1) {
            if let ytURL = URL(string: "https://i.ytimg.com/vi/\(vid)/maxresdefault.jpg") {
                results.append(Candidate(imageURL: ytURL, score: 1.48, source: "ddg-yt-maxres", isLikelySquare: false))
            }
        }

        return SearchOutcome(candidates: results, hadNetworkError: false)
    }
}
