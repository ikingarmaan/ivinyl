import AppKit
import Combine
import Foundation
import SwiftUI

@MainActor
final class MenuBarController: NSObject, NSMenuDelegate, NSWindowDelegate {
    static let shared = MenuBarController()
    static let controlWindowVisibilityDidChange = Notification.Name("iVinylControlWindowVisibilityDidChange")

    private var statusItem: NSStatusItem?
    private var controlWindow: NSWindow?
    private var cancellables: Set<AnyCancellable> = []

    var isControlWindowVisible: Bool {
        controlWindow?.isVisible == true
    }

    func isPointInsideControlWindow(_ screenPoint: NSPoint) -> Bool {
        guard let win = controlWindow, win.isVisible else { return false }
        return win.frame.contains(screenPoint)
    }

    private override init() {
        super.init()
    }

    func setup() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let button = item.button {
            button.image = makeVinylStatusIcon()
            button.toolTip = "iVinyl — Desktop Turntable"
        }

        let menu = NSMenu()
        menu.delegate = self
        item.menu = menu
        self.statusItem = item
    }

    func showControlWindow() {
        if let win = controlWindow {
            win.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            NotificationCenter.default.post(name: Self.controlWindowVisibilityDidChange, object: nil)
            return
        }

        let view = ControlPanelView(state: VinylState.shared)
        let hosting = NSHostingController(rootView: view)
        hosting.sizingOptions = []

        let win = NSWindow(contentViewController: hosting)
        win.title = "iVinyl"
        win.titleVisibility = .hidden
        win.titlebarAppearsTransparent = true
        win.styleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
        win.isMovableByWindowBackground = true
        win.backgroundColor = .clear
        win.isOpaque = false
        win.appearance = NSAppearance(named: .darkAqua)
        win.isReleasedWhenClosed = false
        win.level = .floating
        win.collectionBehavior = [.moveToActiveSpace]
        win.contentMinSize = NSSize(width: 344, height: 420)
        win.contentMaxSize = NSSize(width: 820, height: 1120)

        let autosaveName = NSWindow.FrameAutosaveName("VinylControlPanelFrame")
        if !win.setFrameUsingName(autosaveName) {
            let maxScreenH = (NSScreen.main ?? NSScreen.screens.first)?.visibleFrame.height ?? 820
            let contentHeight = min(736, maxScreenH - 28)
            let winSize = NSSize(width: 378, height: max(560, contentHeight))
            win.setContentSize(winSize)
            if let screen = NSScreen.main ?? NSScreen.screens.first {
                let vf = screen.visibleFrame
                let frameSize = win.frameRect(forContentRect: CGRect(origin: .zero, size: winSize)).size
                let x = max(vf.minX + 12, vf.maxX - frameSize.width - 20)
                let y = max(vf.minY + 12, vf.maxY - frameSize.height - 16)
                win.setFrameOrigin(NSPoint(x: x, y: y))
            } else {
                win.center()
            }
        } else if let screen = win.screen ?? NSScreen.main ?? NSScreen.screens.first {
            let vf = screen.visibleFrame
            var clamped = win.frame
            clamped.size.width = min(max(344, clamped.size.width), vf.width - 24)
            clamped.size.height = min(max(420, clamped.size.height), vf.height - 24)
            clamped.origin.x = min(max(vf.minX + 8, clamped.origin.x), vf.maxX - clamped.size.width - 8)
            clamped.origin.y = min(max(vf.minY + 8, clamped.origin.y), vf.maxY - clamped.size.height - 8)
            win.setFrame(clamped, display: false)
        }
        win.setFrameAutosaveName(autosaveName)

        self.controlWindow = win
        win.delegate = self
        win.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        NotificationCenter.default.post(name: Self.controlWindowVisibilityDidChange, object: nil)
    }

    func toggleControlWindow() {
        if let win = controlWindow, win.isVisible {
            win.orderOut(nil)
            NotificationCenter.default.post(name: Self.controlWindowVisibilityDidChange, object: nil)
        } else {
            showControlWindow()
        }
    }

    func windowWillClose(_ notification: Notification) {
        if let win = notification.object as? NSWindow, win === controlWindow {
            DispatchQueue.main.async {
                NotificationCenter.default.post(name: Self.controlWindowVisibilityDidChange, object: nil)
            }
        }
    }

    // MARK: - NSMenuDelegate

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let state = VinylState.shared
        let track = state.effectiveTrack

        if track.hasTrack {
            let header = NSMenuItem(
                title: "\(track.title) — \(track.artist.isEmpty ? track.appName : track.artist)",
                action: nil,
                keyEquivalent: ""
            )
            header.isEnabled = false
            menu.addItem(header)

            if !track.isDemo {
                let playPause = NSMenuItem(
                    title: track.isPlaying ? "Pause" : "Play",
                    action: #selector(togglePlayback),
                    keyEquivalent: ""
                )
                playPause.target = self
                menu.addItem(playPause)

                let next = NSMenuItem(title: "Next Track", action: #selector(nextTrack), keyEquivalent: "")
                next.target = self
                menu.addItem(next)

                let prev = NSMenuItem(title: "Previous Track", action: #selector(prevTrack), keyEquivalent: "")
                prev.target = self
                menu.addItem(prev)
            }
        } else {
            let idle = NSMenuItem(title: "Nothing Playing", action: nil, keyEquivalent: "")
            idle.isEnabled = false
            menu.addItem(idle)

            let demo = NSMenuItem(
                title: state.demoModeActive ? "Stop Preview Spin" : "Preview Demo Spin",
                action: #selector(toggleDemo),
                keyEquivalent: ""
            )
            demo.target = self
            menu.addItem(demo)
        }

        menu.addItem(.separator())

        let desktopToggle = NSMenuItem(
            title: "Desktop Artwork",
            action: #selector(toggleDesktopArtwork),
            keyEquivalent: ""
        )
        desktopToggle.target = self
        desktopToggle.state = state.desktopArtworkEnabled ? .on : .off
        menu.addItem(desktopToggle)

        let lyricsToggle = NSMenuItem(
            title: "Desktop Lyrics",
            action: #selector(toggleDesktopLyrics),
            keyEquivalent: ""
        )
        lyricsToggle.target = self
        lyricsToggle.state = state.desktopLyricsEnabled ? .on : .off
        menu.addItem(lyricsToggle)

        let quranToggle = NSMenuItem(
            title: "Background Quran Verses",
            action: #selector(toggleBackgroundQuran),
            keyEquivalent: ""
        )
        quranToggle.target = self
        quranToggle.state = state.backgroundQuranEnabled ? .on : .off
        menu.addItem(quranToggle)

        if state.backgroundQuranEnabled {
            let nextVerse = NSMenuItem(
                title: "Next Quran Verse (\(state.activeQuranVerse.reference))",
                action: #selector(nextQuranVerse),
                keyEquivalent: ""
            )
            nextVerse.target = self
            menu.addItem(nextVerse)
        }

        let controlsToggle = NSMenuItem(
            title: "Desktop Poster Controls",
            action: #selector(toggleDesktopControls),
            keyEquivalent: ""
        )
        controlsToggle.target = self
        controlsToggle.state = state.desktopControlsEnabled ? .on : .off
        menu.addItem(controlsToggle)

        let transparentToggle = NSMenuItem(
            title: "Transparent Background",
            action: #selector(toggleTransparent),
            keyEquivalent: ""
        )
        transparentToggle.target = self
        transparentToggle.state = state.transparentBackground ? .on : .off
        menu.addItem(transparentToggle)

        let allDisplaysToggle = NSMenuItem(
            title: "Show on All Displays",
            action: #selector(toggleAllDisplays),
            keyEquivalent: ""
        )
        allDisplaysToggle.target = self
        allDisplaysToggle.state = state.showOnAllDisplays ? .on : .off
        menu.addItem(allDisplaysToggle)

        // Scene submenu
        let sceneMenu = NSMenu()
        for preset in VinylScenePreset.allCases {
            let item = NSMenuItem(title: preset.displayName, action: #selector(selectScene(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = preset.rawValue
            item.state = (state.selectedScene == preset) ? .on : .off
            sceneMenu.addItem(item)
        }
        let sceneParent = NSMenuItem(title: "Scene", action: nil, keyEquivalent: "")
        sceneParent.submenu = sceneMenu
        menu.addItem(sceneParent)

        // Vinyl Pressing submenu
        let discMenu = NSMenu()
        for disc in VinylDiscStyle.allCases {
            let item = NSMenuItem(title: disc.displayName, action: #selector(selectDiscStyle(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = disc.rawValue
            item.state = (state.vinylDiscStyle == disc) ? .on : .off
            discMenu.addItem(item)
        }
        let discParent = NSMenuItem(title: "Vinyl Pressing", action: nil, keyEquivalent: "")
        discParent.submenu = discMenu
        menu.addItem(discParent)

        // Framing submenu
        let framingMenu = NSMenu()
        for mode in FramingMode.allCases {
            let item = NSMenuItem(title: mode.displayName, action: #selector(selectFraming(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = mode.rawValue
            item.state = (state.framingMode == mode) ? .on : .off
            framingMenu.addItem(item)
        }
        let framingParent = NSMenuItem(title: "Framing", action: nil, keyEquivalent: "")
        framingParent.submenu = framingMenu
        menu.addItem(framingParent)

        // Lyrics Format submenu (Instagram-style formats)
        let styleMenu = NSMenu()
        for style in LyricDisplayStyle.allCases {
            let item = NSMenuItem(title: style.displayName, action: #selector(selectLyricStyle(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = style.rawValue
            item.state = (state.lyricStyle == style) ? .on : .off
            styleMenu.addItem(item)
        }
        let styleParent = NSMenuItem(title: "Lyrics Format", action: nil, keyEquivalent: "")
        styleParent.submenu = styleMenu
        menu.addItem(styleParent)

        // Lyrics Sync timing submenu
        let syncMenu = NSMenu()
        let syncLater = NSMenuItem(title: "Delay Lyrics (-0.25s)", action: #selector(nudgeSyncLater), keyEquivalent: "")
        syncLater.target = self
        syncMenu.addItem(syncLater)
        let syncEarlier = NSMenuItem(title: "Advance Lyrics (+0.25s)", action: #selector(nudgeSyncEarlier), keyEquivalent: "")
        syncEarlier.target = self
        syncMenu.addItem(syncEarlier)
        let sign = state.lyricSyncOffset > 0 ? "+" : ""
        let resetTitle = String(format: "Reset Sync (%@%.2fs)", sign, state.lyricSyncOffset)
        let syncReset = NSMenuItem(title: resetTitle, action: #selector(resetLyricSync), keyEquivalent: "")
        syncReset.target = self
        syncReset.isEnabled = (state.lyricSyncOffset != 0)
        syncMenu.addItem(syncReset)
        let syncParent = NSMenuItem(title: "Lyrics Sync", action: nil, keyEquivalent: "")
        syncParent.submenu = syncMenu
        menu.addItem(syncParent)

        menu.addItem(.separator())

        let openItem = NSMenuItem(title: "Open iVinyl Settings…", action: #selector(openSettings), keyEquivalent: ",")
        openItem.target = self
        menu.addItem(openItem)

        let quitItem = NSMenuItem(title: "Quit iVinyl", action: #selector(quitApp), keyEquivalent: "q")
        quitItem.target = self
        menu.addItem(quitItem)
    }

    // MARK: - Actions

    @objc private func togglePlayback() { NowPlayingService.shared.togglePlayPause() }
    @objc private func nextTrack() { NowPlayingService.shared.nextTrack() }
    @objc private func prevTrack() { NowPlayingService.shared.previousTrack() }
    @objc private func toggleDemo() { VinylState.shared.toggleDemoMode() }
    @objc private func toggleDesktopArtwork() { VinylState.shared.desktopArtworkEnabled.toggle() }
    @objc private func toggleDesktopLyrics() { VinylState.shared.desktopLyricsEnabled.toggle() }
    @objc private func toggleBackgroundQuran() { VinylState.shared.backgroundQuranEnabled.toggle() }
    @objc private func nextQuranVerse() { VinylState.shared.advanceQuranVerse() }
    @objc private func toggleDesktopControls() { VinylState.shared.desktopControlsEnabled.toggle() }
    @objc private func toggleTransparent() { VinylState.shared.transparentBackground.toggle() }
    @objc private func toggleAllDisplays() { VinylState.shared.showOnAllDisplays.toggle() }
    @objc private func openSettings() { showControlWindow() }
    @objc private func quitApp() {
        AutoLaunchWatcherService.postDarwinNotification("com.armank.vinyl.manualQuit")
        NSApp.terminate(nil)
    }

    @objc private func selectScene(_ sender: NSMenuItem) {
        if let raw = sender.representedObject as? String,
           let preset = VinylScenePreset(rawValue: raw) {
            VinylState.shared.selectedScene = preset
        }
    }

    @objc private func selectDiscStyle(_ sender: NSMenuItem) {
        if let raw = sender.representedObject as? String,
           let disc = VinylDiscStyle(rawValue: raw) {
            VinylState.shared.vinylDiscStyle = disc
        }
    }

    @objc private func nudgeSyncLater() { VinylState.shared.nudgeLyricSync(by: -0.25) }
    @objc private func nudgeSyncEarlier() { VinylState.shared.nudgeLyricSync(by: 0.25) }
    @objc private func resetLyricSync() { VinylState.shared.resetLyricSync() }

    @objc private func selectFraming(_ sender: NSMenuItem) {
        if let raw = sender.representedObject as? String,
           let mode = FramingMode(rawValue: raw) {
            VinylState.shared.framingMode = mode
        }
    }

    @objc private func selectLyricStyle(_ sender: NSMenuItem) {
        if let raw = sender.representedObject as? String,
           let style = LyricDisplayStyle(rawValue: raw) {
            VinylState.shared.lyricStyle = style
        }
    }

    // MARK: - Monochrome Vector Vinyl Menu Bar Icon

    private func makeVinylStatusIcon() -> NSImage {
        let size = NSSize(width: 18, height: 18)
        let img = NSImage(size: size, flipped: false) { rect in
            NSColor.black.setStroke()
            NSColor.black.setFill()

            // Outer vinyl disc outline
            let outer = NSBezierPath(ovalIn: NSRect(x: 1.8, y: 1.8, width: 14.4, height: 14.4))
            outer.lineWidth = 1.5
            outer.stroke()

            // Mid groove arc
            let groove = NSBezierPath()
            groove.appendArc(withCenter: NSPoint(x: 9, y: 9), radius: 5.0, startAngle: 25, endAngle: 120)
            groove.lineWidth = 0.9
            groove.stroke()

            let groove2 = NSBezierPath()
            groove2.appendArc(withCenter: NSPoint(x: 9, y: 9), radius: 5.0, startAngle: 205, endAngle: 300)
            groove2.lineWidth = 0.9
            groove2.stroke()

            // Center label ring + spindle hole
            let labelRing = NSBezierPath(ovalIn: NSRect(x: 6.4, y: 6.4, width: 5.2, height: 5.2))
            labelRing.lineWidth = 1.15
            labelRing.stroke()

            let spindle = NSBezierPath(ovalIn: NSRect(x: 8.2, y: 8.2, width: 1.6, height: 1.6))
            spindle.fill()
            return true
        }
        img.isTemplate = true
        return img
    }
}
