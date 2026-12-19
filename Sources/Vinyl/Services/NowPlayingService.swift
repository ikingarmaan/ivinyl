import AppKit
import CoreGraphics
import CoreImage
import Foundation

@MainActor
final class NowPlayingService {
    static let shared = NowPlayingService()

    private var process: Process?
    private var stdinPipe: Pipe?
    private var stdoutPipe: Pipe?
    private let pipeQueue = DispatchQueue(label: "com.armank.vinyl.mediapipe")
    private var lastArtworkImage: NSImage?
    private var lastArtworkKey: String = ""
    private var lastRawArtworkMinDim: Int = 0
    private var lastRawArtworkRectangular: Bool = false
    private var lastEnrichedBaseIdentity: String = ""
    private var lastEnrichedImage: NSImage?
    private var lastTrackIdentity: String = ""
    private var lastBaseIdentity: String = ""
    private var lastEnrichmentQuery: String = ""
    private var lastLyricsQuery: String = ""
    private var lastLyricsTrackIdentity: String = ""
    private var lyricsDebounceTask: Task<Void, Never>?
    private var enrichmentDebounceTask: Task<Void, Never>?
    private var playbackOverride: (isPlaying: Bool, trackBase: String, expiresAt: Date)?
    private var isStopped = false
    private var observersInstalled = false
    private var bridgeRestartAttempt = 0
    private var bridgeRestartTask: Task<Void, Never>?
    private var dncObserverTokens: [NSObjectProtocol] = []
    private var wakeObserverToken: NSObjectProtocol?

    nonisolated private static let sharedCIContext: CIContext = {
        let srgb = CGColorSpace(name: CGColorSpace.sRGB)
        var opts: [CIContextOption: Any] = [.cacheIntermediates: false]
        if let srgb { opts[.workingColorSpace] = srgb }
        return CIContext(options: opts)
    }()

    private init() {}

    func start() {
        isStopped = false
        installPlayerObservers()
        launchBridge()
    }

    func stop() {
        isStopped = true
        bridgeRestartTask?.cancel()
        bridgeRestartTask = nil
        lyricsDebounceTask?.cancel()
        lyricsDebounceTask = nil
        enrichmentDebounceTask?.cancel()
        enrichmentDebounceTask = nil
        let dnc = DistributedNotificationCenter.default()
        for token in dncObserverTokens { dnc.removeObserver(token) }
        dncObserverTokens.removeAll()
        if let wakeToken = wakeObserverToken {
            NSWorkspace.shared.notificationCenter.removeObserver(wakeToken)
            wakeObserverToken = nil
        }
        observersInstalled = false
        stdinPipe?.fileHandleForWriting.closeFile()
        stdoutPipe?.fileHandleForReading.readabilityHandler = nil
        if let proc = process, proc.isRunning {
            proc.terminate()
        }
        process = nil
        stdinPipe = nil
        stdoutPipe = nil
    }

    func togglePlayPause() { VinylState.shared.requestTogglePlayback() }
    func play() {
        let cleaned = TrackMetadataMatcher.clean(
            title: VinylState.shared.track.title,
            artist: VinylState.shared.track.artist,
            album: VinylState.shared.track.album
        )
        let base = "\(cleaned.title.lowercased())|\(cleaned.primaryArtist.lowercased())"
        playbackOverride = (true, base, Date().addingTimeInterval(0.55))
        sendCommand("play")
    }
    func pause() {
        let cleaned = TrackMetadataMatcher.clean(
            title: VinylState.shared.track.title,
            artist: VinylState.shared.track.artist,
            album: VinylState.shared.track.album
        )
        let base = "\(cleaned.title.lowercased())|\(cleaned.primaryArtist.lowercased())"
        playbackOverride = (false, base, Date().addingTimeInterval(0.55))
        sendCommand("pause")
    }
    func nextTrack() { sendCommand("next") }
    func previousTrack() { sendCommand("previous") }
    func refresh() { sendCommand("refresh") }
    func seek(to seconds: Double) {
        let clamped = max(0, seconds)
        var current = VinylState.shared.track
        if current.hasTrack && !current.isDemo {
            let newElapsed = current.duration > 0 ? min(current.duration, clamped) : clamped
            current = NowPlayingTrack(
                title: current.title,
                artist: current.artist,
                album: current.album,
                duration: current.duration,
                elapsed: newElapsed,
                rate: current.rate,
                timestamp: Date().timeIntervalSince1970,
                isPlaying: current.isPlaying,
                bundleId: current.bundleId,
                appName: current.appName,
                pid: current.pid,
                artwork: current.artwork,
                artworkKey: current.artworkKey,
                isDemo: false
            )
            VinylState.shared.track = current
        }
        sendCommand(String(format: "seek %.3f", clamped))
    }

    private func sendCommand(_ command: String) {
        guard !isStopped,
              let proc = process, proc.isRunning,
              let pipe = stdinPipe,
              let data = "\(command)\n".data(using: .utf8) else { return }
        try? pipe.fileHandleForWriting.write(contentsOf: data)
    }

    private func installPlayerObservers() {
        guard !observersInstalled else { return }
        observersInstalled = true

        let dnc = DistributedNotificationCenter.default()
        for name in ["com.apple.Music.playerInfo", "com.spotify.client.PlaybackStateChanged"] {
            let token = dnc.addObserver(forName: Notification.Name(name), object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.refresh()
                }
            }
            dncObserverTokens.append(token)
        }

        wakeObserverToken = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, !self.isStopped else { return }
                self.bridgeRestartAttempt = 0
                if self.process == nil || !(self.process?.isRunning ?? false) {
                    self.bridgeRestartTask?.cancel()
                    self.bridgeRestartTask = nil
                    self.launchBridge()
                } else {
                    try? await Task.sleep(nanoseconds: 450_000_000)
                    guard !self.isStopped else { return }
                    self.refresh()
                }
            }
        }
    }

    private func locateBridgeFiles() -> (script: String, dylib: String)? {
        guard let scriptURL = ResourceLocator.url(for: "vinyl_media_bridge.pl"),
              let dylibURL = ResourceLocator.url(for: "libVinylMediaBridge.dylib") else {
            return nil
        }
        return (scriptURL.path, dylibURL.path)
    }

    private func launchBridge() {
        guard !isStopped else { return }
        if let existing = process, existing.isRunning { return }
        guard let paths = locateBridgeFiles() else {
            NSLog("iVinyl: Could not locate vinyl_media_bridge.pl / libVinylMediaBridge.dylib")
            return
        }

        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/perl")
        proc.arguments = [paths.script, paths.dylib]

        let inPipe = Pipe()
        let outPipe = Pipe()
        proc.standardInput = inPipe
        proc.standardOutput = outPipe
        proc.standardError = FileHandle.nullDevice

        self.process = proc
        self.stdinPipe = inPipe
        self.stdoutPipe = outPipe

        // Accumulate chunks strictly FIFO on a serial queue so >64KB Base64 JSON lines never scramble
        var serialBuffer = Data()
        let queue = self.pipeQueue
        outPipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let chunk = handle.availableData
            if chunk.isEmpty {
                return
            }
            queue.async {
                serialBuffer.append(chunk)
                while let newlineIndex = serialBuffer.firstIndex(of: 0x0A) {
                    let lineData = serialBuffer.subdata(in: 0..<newlineIndex)
                    serialBuffer.removeSubrange(0...newlineIndex)
                    if !lineData.isEmpty {
                        DispatchQueue.main.async {
                            self?.handleJSONLine(lineData)
                        }
                    }
                }
            }
        }

        proc.terminationHandler = { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.stdoutPipe?.fileHandleForReading.readabilityHandler = nil
                self.stdoutPipe = nil
                self.stdinPipe = nil
                self.process = nil
                guard !self.isStopped else { return }
                let backoffSchedule: [Double] = [1.5, 3.0, 6.0, 15.0, 30.0]
                let delaySec = backoffSchedule[min(self.bridgeRestartAttempt, backoffSchedule.count - 1)]
                self.bridgeRestartAttempt += 1
                self.bridgeRestartTask?.cancel()
                self.bridgeRestartTask = Task { @MainActor [weak self] in
                    try? await Task.sleep(nanoseconds: UInt64(delaySec * 1_000_000_000))
                    guard let self, !Task.isCancelled, !self.isStopped else { return }
                    self.launchBridge()
                }
            }
        }

        do {
            try proc.run()
        } catch {
            NSLog("iVinyl: Failed to launch Perl MediaRemote bridge: \(error)")
        }
    }

    private func handleJSONLine(_ data: Data) {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            NSLog("iVinyl: Failed to parse MediaBridge JSON line (\(data.count) bytes)")
            return
        }
        if let err = json["error"] as? String {
            NSLog("iVinyl MediaBridge error: \(err)")
            return
        }
        bridgeRestartAttempt = 0

        let hasTrack = (json["hasTrack"] as? Bool) ?? ((json["hasTrack"] as? Int ?? 0) != 0)
        guard hasTrack else {
            lastArtworkImage = nil
            lastArtworkKey = ""
            lastRawArtworkMinDim = 0
            lastRawArtworkRectangular = false
            lastEnrichedBaseIdentity = ""
            lastEnrichedImage = nil
            lastTrackIdentity = ""
            lastBaseIdentity = ""
            lastLyricsQuery = ""
            lastLyricsTrackIdentity = ""
            VinylState.shared.track = .empty
            VinylState.shared.lyrics = nil
            return
        }

        let title = (json["title"] as? String) ?? ""
        let artist = (json["artist"] as? String) ?? ""
        let album = (json["album"] as? String) ?? ""
        let duration = (json["duration"] as? Double) ?? 0
        let elapsed = (json["elapsed"] as? Double) ?? 0
        let rate = (json["rate"] as? Double) ?? 0
        let rawTS = (json["timestamp"] as? Double) ?? 0
        let timestamp = rawTS > 0 ? rawTS : Date().timeIntervalSince1970
        let rawPlaying = (json["playing"] as? Bool) ?? false
        let playing: Bool
        if let ov = playbackOverride, Date() < ov.expiresAt {
            let cleanedCur = TrackMetadataMatcher.clean(
                title: (json["title"] as? String) ?? "",
                artist: (json["artist"] as? String) ?? "",
                album: (json["album"] as? String) ?? ""
            )
            let curBase = "\(cleanedCur.title.lowercased())|\(cleanedCur.primaryArtist.lowercased())"
            if rawPlaying == ov.isPlaying {
                playbackOverride = nil
                playing = rawPlaying
            } else if curBase == ov.trackBase {
                playing = ov.isPlaying
            } else {
                playbackOverride = nil
                playing = rawPlaying
            }
        } else {
            playbackOverride = nil
            playing = rawPlaying
        }
        let bundleId = (json["bundleId"] as? String) ?? ""
        let rawAppName = (json["appName"] as? String) ?? ""
        let pid = Int32((json["pid"] as? Int) ?? 0)
        let artworkHash = (json["artworkHash"] as? String) ?? ""
        let artworkUpdated = (json["artworkUpdated"] as? Bool) ?? false
        let trackIdentity = "\(title)|\(artist)|\(album)"
        let cleanedMeta = TrackMetadataMatcher.clean(title: title, artist: artist, album: album)
        let baseIdentity = "\(cleanedMeta.title.lowercased())|\(cleanedMeta.primaryArtist.lowercased())"

        let friendlySource = Self.friendlySourceName(bundleId: bundleId, rawAppName: rawAppName, pid: pid)
        let isNonMusicVideo = TrackMetadataMatcher.isLikelyNonMusicVideo(
            bundleId: bundleId,
            appName: friendlySource,
            title: title,
            artist: artist,
            album: album,
            duration: duration
        )
        if isNonMusicVideo {
            lastArtworkImage = nil
            lastArtworkKey = ""
            lastRawArtworkMinDim = 0
            lastRawArtworkRectangular = false
            lastEnrichedBaseIdentity = ""
            lastEnrichedImage = nil
            lastTrackIdentity = trackIdentity
            lastBaseIdentity = baseIdentity
            lastLyricsQuery = "\(title)|\(artist)|\(album)|\(Int(duration.rounded()))"
            lastLyricsTrackIdentity = trackIdentity
            VinylState.shared.lyrics = nil
            VinylState.shared.track = .empty
            return
        }

        if baseIdentity != lastBaseIdentity {
            lastEnrichedBaseIdentity = ""
            lastEnrichedImage = nil
            lastRawArtworkMinDim = 0
            lastRawArtworkRectangular = false
            if !artworkUpdated && artworkHash.isEmpty {
                // Track changed to one without embedded MediaRemote artwork; don't bleed previous track's art
                lastArtworkImage = nil
                lastArtworkKey = ""
            }
        }

        var pendingLowResFallback: NSImage? = nil
        if artworkUpdated {
            if let b64 = json["artworkBase64"] as? String, !b64.isEmpty,
               let imgData = Data(base64Encoded: b64),
               let rawImg = NSImage(data: imgData) {
                var rawW = 0
                var rawH = 0
                if let cg = rawImg.cgImage(forProposedRect: nil, context: nil, hints: nil) {
                    rawW = cg.width
                    rawH = cg.height
                }
                lastRawArtworkMinDim = min(rawW, rawH)
                lastRawArtworkRectangular = rawW > 0 && rawH > 0 && abs(rawW - rawH) > max(rawW, rawH) / 6

                if lastEnrichedBaseIdentity == baseIdentity, let enriched = lastEnrichedImage {
                    lastArtworkImage = enriched
                    lastArtworkKey = "enriched:\(baseIdentity)"
                } else {
                    let framed = Self.normalizedSquareCoverImage(rawImg)
                    // Avoid flashing pixelated <260px or 16:9 browser thumbnails when high-res lookup is pending
                    if lastRawArtworkMinDim >= 260 && !lastRawArtworkRectangular {
                        lastArtworkImage = framed
                        lastArtworkKey = artworkHash
                    } else {
                        pendingLowResFallback = framed
                        if baseIdentity != lastBaseIdentity {
                            lastArtworkImage = nil
                            lastArtworkKey = ""
                        } else if lastArtworkImage == nil {
                            lastArtworkImage = framed
                            lastArtworkKey = artworkHash
                        }
                    }
                }
            } else {
                lastRawArtworkMinDim = 0
                lastRawArtworkRectangular = false
                if lastEnrichedBaseIdentity == baseIdentity, let enriched = lastEnrichedImage {
                    lastArtworkImage = enriched
                    lastArtworkKey = "enriched:\(baseIdentity)"
                } else {
                    lastArtworkImage = nil
                    lastArtworkKey = ""
                }
            }
        } else if lastEnrichedBaseIdentity == baseIdentity, let enriched = lastEnrichedImage {
            lastArtworkImage = enriched
            lastArtworkKey = "enriched:\(baseIdentity)"
        }
        lastTrackIdentity = trackIdentity
        lastBaseIdentity = baseIdentity

        let track = NowPlayingTrack(
            title: title,
            artist: artist,
            album: album,
            duration: duration,
            elapsed: elapsed,
            rate: rate,
            timestamp: timestamp,
            isPlaying: playing,
            bundleId: bundleId,
            appName: friendlySource,
            pid: pid,
            artwork: lastArtworkImage,
            artworkKey: lastArtworkKey,
            isDemo: false
        )

        let needsEnrichment = (track.artwork == nil) ||
            (lastEnrichedBaseIdentity != baseIdentity && (lastRawArtworkRectangular || lastRawArtworkMinDim < 900))

        VinylState.shared.track = track

        let lyricsQueryKey = "\(title)|\(artist)|\(album)|\(Int(duration.rounded()))"
        if lyricsQueryKey != lastLyricsQuery {
            if trackIdentity != lastLyricsTrackIdentity {
                VinylState.shared.lyrics = nil
            }
            lastLyricsQuery = lyricsQueryKey
            lastLyricsTrackIdentity = trackIdentity
            lyricsDebounceTask?.cancel()
            lyricsDebounceTask = Task { [weak self] in
                // Wait 240ms for consecutive MediaRemote track/duration packets to settle during skips
                try? await Task.sleep(nanoseconds: 240_000_000)
                guard self != nil, !Task.isCancelled else { return }
                let fetched = await LyricsService.shared.fetchLyrics(
                    title: title,
                    artist: artist,
                    album: album,
                    duration: duration
                )
                guard !Task.isCancelled else { return }
                let current = VinylState.shared.track
                if current.title == title && current.artist == artist &&
                   (current.duration < 1 || duration < 1 || abs(current.duration - duration) < 4.0) {
                    VinylState.shared.lyrics = fetched
                }
            }
        }

        if needsEnrichment {
            let queryKey = "\(baseIdentity)|\(album.lowercased())"
            if queryKey != lastEnrichmentQuery || track.artwork == nil {
                lastEnrichmentQuery = queryKey
                let capturedRawMinDim = lastRawArtworkMinDim
                let capturedRectangular = lastRawArtworkRectangular
                let fallbackArt = pendingLowResFallback
                enrichmentDebounceTask?.cancel()
                enrichmentDebounceTask = Task { [weak self] in
                    try? await Task.sleep(nanoseconds: 180_000_000)
                    guard let self, !Task.isCancelled else { return }
                    let enrichedRaw = await ArtworkEnrichmentService.shared.fetchVerifiedArtwork(
                        title: title,
                        artist: artist,
                        album: album,
                        duration: duration
                    )
                    let current = VinylState.shared.track
                    let curClean = TrackMetadataMatcher.clean(title: current.title, artist: current.artist, album: current.album)
                    let curBase = "\(curClean.title.lowercased())|\(curClean.primaryArtist.lowercased())"
                    guard curBase == baseIdentity else { return }

                    if let enrichedRaw {
                        let enrichedDims: (w: Int, h: Int) = {
                            guard let cg = enrichedRaw.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return (0, 0) }
                            return (cg.width, cg.height)
                        }()
                        let enrichedMin = min(enrichedDims.w, enrichedDims.h)
                        let enrichedIsBetter = (capturedRawMinDim == 0)
                            || capturedRectangular
                            || enrichedMin >= 800
                            || enrichedMin > capturedRawMinDim
                        if enrichedIsBetter {
                            let enrichedSquare = Self.normalizedSquareCoverImage(enrichedRaw)
                            var updated = current
                            updated.artwork = enrichedSquare
                            updated.artworkKey = "enriched:\(baseIdentity)"
                            self.lastEnrichedBaseIdentity = baseIdentity
                            self.lastEnrichedImage = enrichedSquare
                            self.lastArtworkImage = enrichedSquare
                            self.lastArtworkKey = updated.artworkKey
                            VinylState.shared.track = updated
                            return
                        }
                    }

                    if current.artwork == nil, let fallbackArt {
                        var updated = current
                        updated.artwork = fallbackArt
                        updated.artworkKey = artworkHash
                        self.lastArtworkImage = fallbackArt
                        self.lastArtworkKey = artworkHash
                        VinylState.shared.track = updated
                    }
                }
            }
        }
    }

    /// Trims dark YouTube letterbox bars and returns crisp square/aspect-fitted sRGB art up to 1600px.
    nonisolated static func normalizedSquareCoverImage(_ image: NSImage) -> NSImage {
        guard let initialCG = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
            return image
        }
        let trimmed = trimLetterboxBarsIfNeeded(initialCG)
        let w = trimmed.width
        let h = trimmed.height
        guard w > 0, h > 0 else { return image }

        let minDim = min(w, h)
        let maxDim = max(w, h)
        let ratio = Double(maxDim) / Double(minDim)

        // Already a crisp native square cover within GPU texture budget -> preserve untouched without resampling!
        if abs(w - h) <= 6 && minDim >= 480 && maxDim <= 1800 {
            return NSImage(cgImage: trimmed, size: NSSize(width: w, height: h))
        }

        guard let srgb = CGColorSpace(name: CGColorSpace.sRGB) else { return image }

        // Slightly non-square or very high-res square (>1800px): render crisp 1:1 fill in sRGB
        if ratio <= 1.25 {
            let targetSide = min(1600, max(512, minDim))
            let cropRect = CGRect(x: (w - minDim) / 2, y: (h - minDim) / 2, width: minDim, height: minDim)
            let cropped = trimmed.cropping(to: cropRect) ?? trimmed
            guard let ctx = CGContext(
                data: nil,
                width: targetSide,
                height: targetSide,
                bitsPerComponent: 8,
                bytesPerRow: 0,
                space: srgb,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ) else { return image }
            ctx.interpolationQuality = .high
            ctx.draw(cropped, in: CGRect(x: 0, y: 0, width: targetSide, height: targetSide))
            if let outCG = ctx.makeImage() {
                return NSImage(cgImage: outCG, size: NSSize(width: targetSide, height: targetSide))
            }
            return image
        }

        // Wide/tall poster (e.g. 16:9 YouTube song poster): keep 100% original aspect ratio centered over color-matched blurred sleeve
        let targetSide = min(1400, max(768, maxDim))
        guard let ctx = CGContext(
            data: nil,
            width: targetSide,
            height: targetSide,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: srgb,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return image }

        let canvasRect = CGRect(x: 0, y: 0, width: targetSide, height: targetSide)
        ctx.setFillColor(NSColor(calibratedWhite: 0.07, alpha: 1.0).cgColor)
        ctx.fill(canvasRect)

        let ciInput = CIImage(cgImage: trimmed)
        let blurRadius = Double(targetSide) * 0.042
        let blurredCI = ciInput
            .clampedToExtent()
            .applyingGaussianBlur(sigma: blurRadius)
            .cropped(to: ciInput.extent)
        if let bgCG = Self.sharedCIContext.createCGImage(blurredCI, from: ciInput.extent) {
            let fillScale = max(Double(targetSide) / Double(w), Double(targetSide) / Double(h))
            let bgW = Double(w) * fillScale
            let bgH = Double(h) * fillScale
            let bgRect = CGRect(
                x: (Double(targetSide) - bgW) * 0.5,
                y: (Double(targetSide) - bgH) * 0.5,
                width: bgW,
                height: bgH
            )
            ctx.saveGState()
            ctx.interpolationQuality = .medium
            ctx.draw(bgCG, in: bgRect)
            ctx.setFillColor(NSColor.black.withAlphaComponent(0.38).cgColor)
            ctx.fill(canvasRect)
            ctx.restoreGState()
        }

        let pad = Double(targetSide) * 0.035
        let avail = Double(targetSide) - pad * 2.0
        let fitScale = min(avail / Double(w), avail / Double(h))
        let drawW = Double(w) * fitScale
        let drawH = Double(h) * fitScale
        let drawRect = CGRect(
            x: (Double(targetSide) - drawW) * 0.5,
            y: (Double(targetSide) - drawH) * 0.5,
            width: drawW,
            height: drawH
        )

        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: 0, height: -Double(targetSide) * 0.012), blur: Double(targetSide) * 0.025, color: NSColor.black.withAlphaComponent(0.55).cgColor)
        ctx.interpolationQuality = .high
        ctx.draw(trimmed, in: drawRect)
        ctx.restoreGState()

        if let outCG = ctx.makeImage() {
            return NSImage(cgImage: outCG, size: NSSize(width: targetSide, height: targetSide))
        }
        return image
    }

    nonisolated private static func trimLetterboxBarsIfNeeded(_ cg: CGImage) -> CGImage {
        let w = cg.width
        let h = cg.height
        let ratio = Double(w) / Double(max(1, h))
        guard w >= 120, h >= 120, ratio >= 1.15, ratio <= 1.50 else { return cg }

        guard let gray = CGColorSpace(name: CGColorSpace.linearGray),
              let ctx = CGContext(data: nil, width: 1, height: h, bitsPerComponent: 8, bytesPerRow: 1, space: gray, bitmapInfo: 0),
              let ptr = ctx.data else { return cg }
        ctx.interpolationQuality = .low
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: 1, height: h))

        let rows = ptr.assumingMemoryBound(to: UInt8.self)
        var topDark = 0
        while topDark < h / 4 && rows[topDark] < 16 { topDark += 1 }
        var botDark = 0
        while botDark < h / 4 && rows[h - 1 - botDark] < 16 { botDark += 1 }

        let trimEach = min(topDark, botDark)
        guard trimEach >= max(8, h / 14), h - trimEach * 2 >= h / 2 else { return cg }
        let cropRect = CGRect(x: 0, y: trimEach, width: w, height: h - trimEach * 2)
        return cg.cropping(to: cropRect) ?? cg
    }

    static func friendlySourceName(bundleId: String, rawAppName: String, pid: Int32) -> String {
        let lower = bundleId.lowercased()
        let map: [String: String] = [
            "com.spotify.client": "Spotify",
            "com.apple.music": "Apple Music",
            "com.apple.safari": "Safari",
            "com.google.chrome": "Chrome",
            "company.thebrowser.browser": "Arc",
            "company.thebrowser.dia": "Dia",
            "com.brave.browser": "Brave",
            "org.mozilla.firefox": "Firefox",
            "com.tidal.desktop": "TIDAL",
            "com.colliderli.iina": "IINA",
            "org.videolan.vlc": "VLC",
            "com.apple.quicktimeplayerx": "QuickTime",
            "com.roon.roon": "Roon"
        ]
        if let known = map[lower] { return known }
        if lower.contains("dia") || rawAppName.localizedCaseInsensitiveContains("Aperitif") || rawAppName.localizedCaseInsensitiveContains("Dia") {
            return "Dia"
        }
        if lower.contains("spotify") { return "Spotify" }
        if lower.contains("chrome") { return "Chrome" }
        if !rawAppName.isEmpty && !rawAppName.contains("Helper") {
            return rawAppName
        }
        if pid > 0, let app = NSRunningApplication(processIdentifier: pid), let name = app.localizedName {
            return name
        }
        return rawAppName.isEmpty ? "Now Playing" : rawAppName
    }

    static func iconForSource(bundleId: String, pid: Int32) -> NSImage? {
        if !bundleId.isEmpty,
           let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleId) {
            return NSWorkspace.shared.icon(forFile: url.path)
        }
        if pid > 0, let app = NSRunningApplication(processIdentifier: pid), let icon = app.icon {
            return icon
        }
        return nil
    }

    static func activateSourceApp(bundleId: String, pid: Int32) {
        if !bundleId.isEmpty,
           let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleId) {
            let config = NSWorkspace.OpenConfiguration()
            config.activates = true
            NSWorkspace.shared.openApplication(at: url, configuration: config)
            return
        }
        if pid > 0, let app = NSRunningApplication(processIdentifier: pid) {
            app.activate(options: [.activateAllWindows])
        }
    }
}
