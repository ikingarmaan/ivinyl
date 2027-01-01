import AppKit
import Combine
import Darwin
import SwiftUI

@main
final class VinylAppDelegate: NSObject, NSApplicationDelegate {
    private var idleQuitTimer: Timer?
    private var pausedSince: Date?
    private var lifecycleCancellables: Set<AnyCancellable> = []
    private static let autoQuitPauseDelay: TimeInterval = 60.0

    static func main() {
        // Ignore SIGPIPE so unexpected media bridge exits during sleep/player restarts never terminate the app
        signal(SIGPIPE, SIG_IGN)
        let args = CommandLine.arguments
        if let idx = args.firstIndex(of: "--render-audit"), idx + 1 < args.count {
            let outURL = URL(fileURLWithPath: args[idx + 1])
            VinylSceneController.renderAuditSnapshots(to: outURL)
            // Also render ControlPanelView + DesktopLyricsOverlayView composite snapshots for UI & lyrics audit
            MainActor.assumeIsolated {
                let state = VinylState.shared
                let savedScene = state.selectedScene
                let savedTransparent = state.transparentBackground
                let savedDesktop = state.desktopArtworkEnabled
                let savedLyrics = state.desktopLyricsEnabled
                let savedStyle = state.lyricStyle
                let savedHide = state.hideArtworkOnPause
                let savedQuran = state.backgroundQuranEnabled
                let savedQuranTrans = state.quranShowTranslation
                let savedQuranFade = state.quranFadeStyle
                let savedQuranIndex = state.activeQuranVerseIndex
                defer {
                    state.selectedScene = savedScene
                    state.transparentBackground = savedTransparent
                    state.desktopArtworkEnabled = savedDesktop
                    state.desktopLyricsEnabled = savedLyrics
                    state.lyricStyle = savedStyle
                    state.hideArtworkOnPause = savedHide
                    state.backgroundQuranEnabled = savedQuran
                    state.quranShowTranslation = savedQuranTrans
                    state.quranFadeStyle = savedQuranFade
                    state.activeQuranVerseIndex = savedQuranIndex
                }

                state.sceneThumbnails = VinylSceneController.loadOrRenderSceneThumbnails(sampleArtwork: ProceduralArtwork.demoCoverImage())
                state.demoModeActive = true
                state.desktopArtworkEnabled = true
                state.desktopLyricsEnabled = true
                state.hideArtworkOnPause = false
                state.backgroundQuranEnabled = true
                state.quranShowTranslation = true
                state.quranFadeStyle = .ambient
                state.activeQuranVerseIndex = 1

                let hosting = NSHostingView(rootView: ControlPanelView(state: state))
                for (panelFile, panelSize) in [
                    ("control_panel.png", CGSize(width: 378, height: 740)),
                    ("control_panel_wide.png", CGSize(width: 560, height: 820)),
                    ("control_panel_compact.png", CGSize(width: 350, height: 480))
                ] {
                    hosting.frame = CGRect(origin: .zero, size: panelSize)
                    hosting.layoutSubtreeIfNeeded()
                    if let rep = hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds) {
                        hosting.cacheDisplay(in: hosting.bounds, to: rep)
                        if let png = rep.representation(using: .png, properties: [:]) {
                            try? png.write(to: outURL.appendingPathComponent(panelFile))
                        }
                    }
                }

                state.selectedSettingsTab = .lyrics
                let lyricsHosting = NSHostingView(rootView: ControlPanelView(state: state))
                lyricsHosting.frame = CGRect(origin: .zero, size: CGSize(width: 378, height: 740))
                lyricsHosting.layoutSubtreeIfNeeded()
                if let lrep = lyricsHosting.bitmapImageRepForCachingDisplay(in: lyricsHosting.bounds) {
                    lyricsHosting.cacheDisplay(in: lyricsHosting.bounds, to: lrep)
                    if let png = lrep.representation(using: .png, properties: [:]) {
                        try? png.write(to: outURL.appendingPathComponent("control_panel_lyrics.png"))
                    }
                }

                state.selectedSettingsTab = .desktop
                let desktopHosting = NSHostingView(rootView: ControlPanelView(state: state))
                desktopHosting.frame = CGRect(origin: .zero, size: CGSize(width: 378, height: 740))
                desktopHosting.layoutSubtreeIfNeeded()
                if let drep = desktopHosting.bitmapImageRepForCachingDisplay(in: desktopHosting.bounds) {
                    desktopHosting.cacheDisplay(in: desktopHosting.bounds, to: drep)
                    if let png = drep.representation(using: .png, properties: [:]) {
                        try? png.write(to: outURL.appendingPathComponent("control_panel_desktop.png"))
                    }
                }
                state.selectedSettingsTab = .scene

                // Render composite desktop overlays (Quran background layer + bottom lyrics when active)
                for (name, bgFile, preset, transparent, style) in [
                    ("listening_controls.png", "listening_room.png", VinylScenePreset.listeningRoom, false, LyricDisplayStyle.editorial),
                    ("quran_after_hours.png", "after_hours.png", VinylScenePreset.afterHours, false, LyricDisplayStyle.editorial),
                    ("lyrics_turntable.png", "turntable.png", VinylScenePreset.turntable, false, LyricDisplayStyle.editorial),
                    ("style_karaoke_turntable.png", "turntable.png", VinylScenePreset.turntable, false, LyricDisplayStyle.karaoke),
                    ("style_typewriter_turntable.png", "turntable.png", VinylScenePreset.turntable, false, LyricDisplayStyle.typewriter),
                    ("style_neon_turntable.png", "turntable.png", VinylScenePreset.turntable, false, LyricDisplayStyle.neon),
                    ("style_card_turntable.png", "turntable.png", VinylScenePreset.turntable, false, LyricDisplayStyle.card),
                    ("lyrics_transparent.png", "transparent.png", VinylScenePreset.listeningRoom, true, LyricDisplayStyle.editorial)
                ] {
                    state.selectedScene = preset
                    state.transparentBackground = transparent
                    state.lyricStyle = style
                    let bgURL = outURL.appendingPathComponent(bgFile)
                    if let bgImg = NSImage(contentsOf: bgURL) {
                        let composite = ZStack {
                            if transparent {
                                LinearGradient(
                                    colors: [
                                        Color(red: 0.08, green: 0.09, blue: 0.13),
                                        Color(red: 0.14, green: 0.11, blue: 0.16),
                                        Color(red: 0.07, green: 0.08, blue: 0.11)
                                    ],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                )
                                DesktopQuranOverlayView(
                                    state: state,
                                    topMenuBarInset: 30,
                                    viewportSize: CGSize(width: 1440, height: 900)
                                )
                                Image(nsImage: bgImg)
                                    .resizable()
                                    .frame(width: 1440, height: 900)
                            } else {
                                Image(nsImage: bgImg)
                                    .resizable()
                                    .frame(width: 1440, height: 900)
                                DesktopQuranOverlayView(
                                    state: state,
                                    topMenuBarInset: 30,
                                    viewportSize: CGSize(width: 1440, height: 900)
                                )
                            }
                            DesktopLyricsOverlayView(
                                state: state,
                                dockBottomInset: 92,
                                viewportSize: CGSize(width: 1440, height: 900)
                            )
                        }
                        .frame(width: 1440, height: 900)
                        let compHost = NSHostingView(rootView: composite)
                        compHost.frame = CGRect(x: 0, y: 0, width: 1440, height: 900)
                        compHost.layoutSubtreeIfNeeded()
                        if let crep = compHost.bitmapImageRepForCachingDisplay(in: compHost.bounds) {
                            compHost.cacheDisplay(in: compHost.bounds, to: crep)
                            if let png = crep.representation(using: .png, properties: [:]) {
                                try? png.write(to: outURL.appendingPathComponent(name))
                            }
                        }
                    }
                }
            }
            exit(0)
        }

        if args.contains("--test-match") {
            let sem = DispatchSemaphore(value: 0)
            Task.detached {
                let cases: [(String, String, String, Double, String)] = [
                    ("Beqadar", "Jokhay, HAVI, JJ47 & Talhah Yunus", "Beqadar", 236.0, "company.thebrowser.dia"),
                    ("DESIGNERR", "Jokhay, Umair & CGF", "DESIGNERR", 118.0, "company.thebrowser.dia"),
                    ("Close Call - Freestyle", "JANI, Superdupersultan", "Close Call - Freestyle", 257.0, "company.thebrowser.dia"),
                    ("Sargoshi", "Talha Anjum, Talhah Yunus, Jokhay", "Sargoshi", 151.0, "company.thebrowser.dia"),
                    ("Ever Since", "XUG, SLA, Jokhay", "Ever Since", 165.0, "company.thebrowser.dia"),
                    ("Makeen", "Salem Sandhu, Taimour Baig", "Makeen", 228.0, "company.thebrowser.dia"),
                    ("We Don't Know You", "Talha Anjum, Jokhay", "We Don't Know You", 203.0, "company.thebrowser.dia"),
                    ("Chal Dil Mere", "Ali Zafar, Talha Anjum", "Chal Dil Mere", 240.0, "company.thebrowser.dia"),
                    ("Phool", "Talhah Yunus, Jokhay", "Phool", 229.0, "company.thebrowser.dia"),
                    ("Passionfruit", "Drake", "More Life", 298.0, "com.spotify.client"),
                    ("Video Games", "Lana Del Rey", "Born to Die", 281.0, "com.spotify.client"),
                    ("Good News", "Mac Miller", "Circles", 342.0, "com.spotify.client"),
                    ("The.Maze.Runner.2014.1080p.BluRay.Hindi.English.DD2.0.x264.ESubs.mkv", "", "", 6806.8, "com.colliderli.iina"),
                    ("HDHub4u.Tv", "", "", 3510.7, "com.colliderli.iina"),
                    ("Breaking Bad S05E14 Ozymandias 1080p WEB-DL", "", "", 2880.0, "org.videolan.vlc"),
                    ("Interstellar (2014) Full Movie Hindi Dubbed", "CinemaHub", "", 10140.0, "com.google.Chrome"),
                    ("Build a macOS App with SwiftUI - Full Course Tutorial", "Sean Allen", "", 3600.0, "com.apple.Safari"),
                    ("Oppenheimer Official Trailer", "Universal Pictures", "", 186.0, "company.thebrowser.dia"),
                    ("Joe Rogan Experience #2100 - Elon Musk Podcast", "PowerfulJRE", "", 10800.0, "com.spotify.client")
                ]
                for (t, a, alb, dur, b) in cases {
                    let isVideo = TrackMetadataMatcher.isLikelyNonMusicVideo(bundleId: b, appName: b, title: t, artist: a, album: alb, duration: dur)
                    if isVideo {
                        print("CASE '\(t)' -> SKIPPED (non-music video)")
                        continue
                    }
                    let art = await ArtworkEnrichmentService.shared.fetchVerifiedArtwork(title: t, artist: a, album: alb, duration: dur)
                    let lyr = await LyricsService.shared.fetchLyrics(title: t, artist: a, album: alb, duration: dur)
                    let artDesc: String = {
                        guard let art else { return "nil" }
                        let rawDim: String = {
                            guard let cg = art.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return "\(Int(art.size.width))x\(Int(art.size.height))" }
                            return "\(cg.width)x\(cg.height)"
                        }()
                        let norm = NowPlayingService.normalizedSquareCoverImage(art)
                        let normDim: String = {
                            guard let cg = norm.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return "nil" }
                            return "\(cg.width)x\(cg.height)"
                        }()
                        return "raw=\(rawDim) norm=\(normDim)"
                    }()
                    let lyrDesc = lyr.map { p in
                        let head = p.lines.prefix(2).map { String(format: "[%.2f|%dw]%@", $0.time, $0.words.count, $0.text) }.joined(separator: " ; ")
                        return "lines=\(p.lines.count) synced=\(p.isSynced) head=\(head)"
                    } ?? "nil"
                    print("CASE '\(t)' -> art(\(artDesc)) | lyrics=\(lyrDesc)")
                }
                sem.signal()
            }
            sem.wait()
            exit(0)
        }

        let app = NSApplication.shared
        let delegate = VinylAppDelegate()
        app.delegate = delegate
        app.run()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Prevent duplicate background instances
        if let bundleID = Bundle.main.bundleIdentifier {
            let running = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID)
            for other in running where other.processIdentifier != ProcessInfo.processInfo.processIdentifier {
                other.terminate()
            }
        }

        // Accessory mode keeps iVinyl cleanly in the menu bar + desktop layer without cluttering the Dock
        NSApp.setActivationPolicy(.accessory)

        NowPlayingService.shared.start()
        DesktopWallpaperManager.shared.start()
        MenuBarController.shared.setup()

        let autoLaunched = CommandLine.arguments.contains("--auto-launched")
        if !autoLaunched {
            MenuBarController.shared.showControlWindow()
        }

        AutoLaunchWatcherService.postDarwinNotification("com.armank.vinyl.appLaunched")
        AutoLaunchWatcherService.sync(enabled: VinylState.shared.autoOpenOnSong)
        MainActor.assumeIsolated {
            installLifecycleAutoQuitMonitor()
        }
    }

    @MainActor
    private func installLifecycleAutoQuitMonitor() {
        let state = VinylState.shared
        Publishers.CombineLatest3(
            state.$track.map(\.isPlaying),
            state.$demoModeActive,
            state.$autoQuitWhenPaused
        )
        .sink { [weak self] _, _, _ in
            self?.evaluateIdleQuitTimer()
        }
        .store(in: &lifecycleCancellables)

        NotificationCenter.default.publisher(for: MenuBarController.controlWindowVisibilityDidChange)
            .sink { [weak self] _ in
                self?.evaluateIdleQuitTimer()
            }
            .store(in: &lifecycleCancellables)

        evaluateIdleQuitTimer()
    }

    @MainActor
    @objc private func idleQuitTimerFired() {
        idleQuitTimer = nil
        let stillPaused = VinylState.shared.autoQuitWhenPaused
            && !VinylState.shared.effectiveTrack.isPlaying
            && !MenuBarController.shared.isControlWindowVisible
        guard stillPaused else {
            evaluateIdleQuitTimer()
            return
        }
        if let start = pausedSince, Date().timeIntervalSince(start) >= Self.autoQuitPauseDelay - 0.5 {
            NSApp.terminate(nil)
        } else {
            evaluateIdleQuitTimer()
        }
    }

    @MainActor
    private func evaluateIdleQuitTimer() {
        let state = VinylState.shared
        let shouldCountPause = state.autoQuitWhenPaused
            && !state.effectiveTrack.isPlaying
            && !MenuBarController.shared.isControlWindowVisible

        guard shouldCountPause else {
            pausedSince = nil
            idleQuitTimer?.invalidate()
            idleQuitTimer = nil
            return
        }

        if pausedSince == nil {
            pausedSince = Date()
        }
        guard idleQuitTimer == nil else { return }

        let since = pausedSince ?? Date()
        let remaining = max(0.5, Self.autoQuitPauseDelay - Date().timeIntervalSince(since))
        idleQuitTimer = Timer.scheduledTimer(
            timeInterval: remaining,
            target: self,
            selector: #selector(idleQuitTimerFired),
            userInfo: nil,
            repeats: false
        )
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        MenuBarController.shared.showControlWindow()
        return true
    }

    func applicationWillTerminate(_ notification: Notification) {
        idleQuitTimer?.invalidate()
        idleQuitTimer = nil
        lifecycleCancellables.removeAll()
        DesktopWallpaperManager.shared.stop()
        NowPlayingService.shared.stop()
    }
}
