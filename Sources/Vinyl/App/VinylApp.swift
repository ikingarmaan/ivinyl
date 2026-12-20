import AppKit
import Darwin
import SwiftUI

@main
final class VinylAppDelegate: NSObject, NSApplicationDelegate {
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
                defer {
                    state.selectedScene = savedScene
                    state.transparentBackground = savedTransparent
                    state.desktopArtworkEnabled = savedDesktop
                    state.desktopLyricsEnabled = savedLyrics
                    state.lyricStyle = savedStyle
                    state.hideArtworkOnPause = savedHide
                }

                state.sceneThumbnails = VinylSceneController.loadOrRenderSceneThumbnails(sampleArtwork: ProceduralArtwork.demoCoverImage())
                state.demoModeActive = true
                state.desktopArtworkEnabled = true
                state.desktopLyricsEnabled = true
                state.hideArtworkOnPause = false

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

                // Render composite desktop overlays (left vertical controls rail + bottom lyrics when active)
                for (name, bgFile, preset, transparent, style, hoverControls) in [
                    ("listening_controls.png", "listening_room.png", VinylScenePreset.listeningRoom, false, LyricDisplayStyle.editorial, false),
                    ("listening_controls_hover.png", "listening_room.png", VinylScenePreset.listeningRoom, false, LyricDisplayStyle.editorial, true),
                    ("lyrics_turntable.png", "turntable.png", VinylScenePreset.turntable, false, LyricDisplayStyle.editorial, false),
                    ("style_karaoke_turntable.png", "turntable.png", VinylScenePreset.turntable, false, LyricDisplayStyle.karaoke, false),
                    ("style_typewriter_turntable.png", "turntable.png", VinylScenePreset.turntable, false, LyricDisplayStyle.typewriter, false),
                    ("style_neon_turntable.png", "turntable.png", VinylScenePreset.turntable, false, LyricDisplayStyle.neon, false),
                    ("style_card_turntable.png", "turntable.png", VinylScenePreset.turntable, false, LyricDisplayStyle.card, false),
                    ("lyrics_transparent.png", "transparent.png", VinylScenePreset.listeningRoom, true, LyricDisplayStyle.editorial, false)
                ] {
                    state.selectedScene = preset
                    state.transparentBackground = transparent
                    state.lyricStyle = style
                    let bgURL = outURL.appendingPathComponent(bgFile)
                    if let bgImg = NSImage(contentsOf: bgURL) {
                        let interaction = DesktopControlsInteractionModel()
                        interaction.isBarHovered = hoverControls
                        let composite = ZStack {
                            Image(nsImage: bgImg)
                                .resizable()
                                .frame(width: 1440, height: 900)
                            DesktopLyricsOverlayView(
                                state: state,
                                dockBottomInset: 92,
                                viewportSize: CGSize(width: 1440, height: 900)
                            )
                            HStack {
                                DesktopControlsBarView(state: state, interaction: interaction, viewportWidth: 1440)
                                    .frame(width: 310, height: 380)
                                    .padding(.leading, 8)
                                Spacer()
                            }
                            .frame(width: 1440, height: 900, alignment: .leading)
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
                    ("The.Maze.Runner.2014.1080p.BluRay.Hindi.English.DD2.0.x264.ESubs.mkv", "", "", 6806.8, "com.colliderli.iina")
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
        MenuBarController.shared.showControlWindow()
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        MenuBarController.shared.showControlWindow()
        return true
    }

    func applicationWillTerminate(_ notification: Notification) {
        DesktopWallpaperManager.shared.stop()
        NowPlayingService.shared.stop()
    }
}
