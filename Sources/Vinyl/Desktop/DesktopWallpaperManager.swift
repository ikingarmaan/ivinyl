import AppKit
import Combine
import CoreGraphics
import Foundation
import SceneKit
import SwiftUI

@MainActor
final class DesktopWallpaperManager {
    static let shared = DesktopWallpaperManager()

    let sceneController = VinylSceneController()
    private var windows: [CGDirectDisplayID: DesktopWallpaperWindow] = [:]
    private var cancellables: Set<AnyCancellable> = []
    private var isScreenLocked = false
    private var isDisplayAsleep = false
    private var isCoveredByFullscreenApp = false
    private var occlusionTimer: Timer?
    private var quranRotationTimer: Timer?
    private var settleTimer: Timer?
    private var powerResumeDeadline: Date = .distantPast
    private var globalMouseMoveMonitor: Any?
    private var isDraggingTonearm = false
    private var ncObservers: [NSObjectProtocol] = []
    private var wsObservers: [NSObjectProtocol] = []
    private var dncObservers: [NSObjectProtocol] = []

    private init() {
        setupObservers()
    }

    func start() {
        let state = VinylState.shared

        Publishers.CombineLatest4(
            state.$selectedScene,
            state.$framingMode,
            state.$transparentBackground,
            state.$vinylDiscStyle
        )
        .sink { [weak self] preset, framing, transparent, discStyle in
            guard let self else { return }
            let metrics = self.primaryViewportMetrics()
            self.sceneController.applyVinylDiscStyle(discStyle, animated: true)
            self.sceneController.applyConfiguration(
                preset: preset,
                framing: framing,
                transparent: transparent,
                metrics: metrics,
                animated: true
            )
            for win in self.windows.values {
                win.applyQuranLayerOrder(transparent: transparent)
            }
            self.nudgeRenderLoop(duration: 0.9)
        }
        .store(in: &cancellables)

        Publishers.CombineLatest4(
            state.$track,
            state.$demoModeActive,
            state.$lyrics,
            Publishers.CombineLatest(state.$lyricSyncOffset, state.$lyricStyle)
        )
            .sink { [weak self] _, _, _, syncAndStyle in
                guard let self else { return }
                let (syncOffset, style) = syncAndStyle
                let track = state.effectiveTrack
                let attribution = track.hasTrack
                    ? (track.artist.isEmpty ? track.title : "\(track.title) • \(track.artist)")
                    : ""
                let wasAnimating = self.sceneController.isPhysicallyAnimating
                self.sceneController.updateTrack(track)
                self.sceneController.updateLyrics(
                    state.effectiveLyrics,
                    enabled: state.shouldShowDesktopLyrics,
                    style: style,
                    syncOffset: syncOffset,
                    attribution: attribution
                )
                if track.isPlaying {
                    self.nudgeRenderLoop(duration: 1.5)
                } else if wasAnimating {
                    // Allow brisk platter brake & tonearm return to finish smoothly, then stop GPU render loop
                    self.nudgeRenderLoop(duration: 1.2)
                } else {
                    self.nudgeRenderLoop(duration: 0.6)
                }
            }
            .store(in: &cancellables)

        Publishers.CombineLatest4(
            state.$desktopArtworkEnabled,
            state.$desktopLyricsEnabled,
            state.$desktopControlsEnabled,
            Publishers.CombineLatest(
                state.$backgroundQuranEnabled,
                Publishers.CombineLatest(state.$hideArtworkOnPause, state.$showOnAllDisplays)
            )
        )
        .sink { [weak self] _, _, _, _ in
            guard let self else { return }
            let track = state.effectiveTrack
            let attribution = track.hasTrack
                ? (track.artist.isEmpty ? track.title : "\(track.title) • \(track.artist)")
                : ""
            self.sceneController.updateLyrics(
                state.effectiveLyrics,
                enabled: state.shouldShowDesktopLyrics,
                style: state.lyricStyle,
                syncOffset: state.lyricSyncOffset,
                attribution: attribution
            )
            self.rebuildScreensIfNeeded()
            self.updateVisibilityAndPlayback()
            self.refreshInteractiveHoverFromCursor()
        }
        .store(in: &cancellables)

        rebuildScreensIfNeeded()
        sceneController.applyVinylDiscStyle(state.vinylDiscStyle, animated: false)
        sceneController.applyConfiguration(
            preset: state.selectedScene,
            framing: state.framingMode,
            transparent: state.transparentBackground,
            metrics: primaryViewportMetrics(),
            animated: false
        )
        let initTrack = state.effectiveTrack
        let initAttribution = initTrack.hasTrack
            ? (initTrack.artist.isEmpty ? initTrack.title : "\(initTrack.title) • \(initTrack.artist)")
            : ""
        sceneController.updateTrack(initTrack)
        sceneController.updateLyrics(
            state.effectiveLyrics,
            enabled: state.shouldShowDesktopLyrics,
            style: state.lyricStyle,
            syncOffset: state.lyricSyncOffset,
            attribution: initAttribution
        )
        // Brief initial frame draw, then settle immediately to 0% idle GPU if nothing is playing
        nudgeRenderLoop(duration: 0.5)

        let initialSample = state.effectiveTrack.artwork
        DispatchQueue.global(qos: .userInitiated).async {
            let thumbs = VinylSceneController.loadOrRenderSceneThumbnails(sampleArtwork: initialSample)
            DispatchQueue.main.async {
                VinylState.shared.sceneThumbnails = thumbs
            }
        }

        // Geometry-only Home Desktop & fullscreen coverage monitor (0 pixel capture, zero idle GPU)
        occlusionTimer = Timer.scheduledTimer(withTimeInterval: 0.65, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                if VinylState.shared.shouldShowDesktopWallpaper {
                    self.checkFullscreenCoverage()
                    self.updateVisibilityAndPlayback()
                    self.refreshInteractiveHoverFromCursor()
                }
            }
        }

        installDesktopTonearmMonitor()
        refreshInteractiveHoverFromCursor()
        syncQuranRotationTimer()
    }

    func stop() {
        occlusionTimer?.invalidate()
        occlusionTimer = nil
        quranRotationTimer?.invalidate()
        quranRotationTimer = nil
        settleTimer?.invalidate()
        settleTimer = nil
        if let monitor = globalMouseMoveMonitor {
            NSEvent.removeMonitor(monitor)
            globalMouseMoveMonitor = nil
        }
        cancellables.removeAll()
        for token in ncObservers { NotificationCenter.default.removeObserver(token) }
        ncObservers.removeAll()
        for token in wsObservers { NSWorkspace.shared.notificationCenter.removeObserver(token) }
        wsObservers.removeAll()
        for token in dncObservers { DistributedNotificationCenter.default().removeObserver(token) }
        dncObservers.removeAll()
        for win in windows.values {
            win.scnView.isPlaying = false
            win.teardownCompanions()
            win.orderOut(nil)
        }
        windows.removeAll()
    }

    private func installDesktopTonearmMonitor() {
        if globalMouseMoveMonitor == nil {
            globalMouseMoveMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.mouseMoved, .leftMouseDragged]) { [weak self] _ in
                if Thread.isMainThread {
                    MainActor.assumeIsolated { [weak self] in
                        self?.refreshInteractiveHoverFromCursor()
                    }
                } else {
                    Task { @MainActor [weak self] in
                        self?.refreshInteractiveHoverFromCursor()
                    }
                }
            }
        }
    }

    func refreshInteractiveHoverFromCursor() {
        guard !isDraggingTonearm else { return }
        guard VinylState.shared.shouldShowDesktopControls,
              !isScreenLocked,
              !isDisplayAsleep,
              !isCoveredByFullscreenApp else {
            clearDesktopInteractionHover()
            return
        }

        let mouseLoc = NSEvent.mouseLocation
        let primaryScreen = NSScreen.screens.first(where: { $0.frame.contains(mouseLoc) }) ?? NSScreen.main ?? NSScreen.screens.first
        let homeExposed = primaryScreen.map { isHomeDesktopExposed(on: $0) } ?? false
        let cursorOnHomeDesktop = homeExposed && !MenuBarController.shared.isPointInsideControlWindow(mouseLoc)

        var matchedWin: DesktopWallpaperWindow?
        var matchedKind: VinylSceneController.TurntableHitKind?

        if cursorOnHomeDesktop {
            for win in windows.values where win.frame.contains(mouseLoc) {
                let localPt = CGPoint(x: mouseLoc.x - win.frame.minX, y: mouseLoc.y - win.frame.minY)
                let zones = sceneController.projectedInteractiveZones(in: win.scnView)
                guard zones.contains(where: { $0.contains(localPt) }) else { continue }
                if let kind = sceneController.hitKind(atViewPoint: localPt, in: win.scnView) {
                    matchedWin = win
                    matchedKind = kind
                    break
                }
            }
        }

        for win in windows.values {
            if win === matchedWin {
                win.setTonearmInteractiveActive(true, cursorKind: matchedKind)
            } else {
                win.setTonearmInteractiveActive(false, cursorKind: nil)
            }
        }

        let changed = sceneController.setTurntableHover(matchedKind)
        if changed {
            nudgeRenderLoop(duration: 0.45)
        }
    }

    private func clearDesktopInteractionHover() {
        for win in windows.values {
            win.setTonearmInteractiveActive(false, cursorKind: nil)
        }
        let changed = sceneController.setTurntableHover(nil)
        if changed {
            nudgeRenderLoop(duration: 0.45)
        }
    }

    private func isHomeDesktopExposed(on screen: NSScreen) -> Bool {
        guard let primaryHeight = NSScreen.screens.first?.frame.height,
              let infoList = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else {
            let frontBundleID = NSWorkspace.shared.frontmostApplication?.bundleIdentifier?.lowercased() ?? ""
            return (frontBundleID == "com.apple.finder") || (frontBundleID == "com.armank.vinyl")
        }

        let vf = screen.visibleFrame
        let qVisible = CGRect(
            x: vf.minX,
            y: primaryHeight - vf.maxY,
            width: vf.width,
            height: vf.height
        )
        let visibleArea = max(1.0, qVisible.width * qVisible.height)
        let screenArea = max(1.0, screen.frame.width * screen.frame.height)
        let ownPID = ProcessInfo.processInfo.processIdentifier

        for entry in infoList {
            guard let layer = entry[kCGWindowLayer as String] as? Int, layer == 0 else { continue }
            guard let alpha = entry[kCGWindowAlpha as String] as? Double, alpha > 0.05 else { continue }
            guard let bd = entry[kCGWindowBounds as String] as? [String: Any],
                  let r = CGRect(dictionaryRepresentation: bd as CFDictionary) else { continue }

            let pid = (entry[kCGWindowOwnerPID as String] as? Int32) ?? 0
            if pid == ownPID { continue }

            let ownerName = (entry[kCGWindowOwnerName as String] as? String) ?? ""
            if ownerName == "Dock"
                || ownerName == "Window Server"
                || ownerName == "Control Center"
                || ownerName == "Wallpaper"
                || ownerName == "WindowManager"
                || ownerName == "Notification Centre" {
                continue
            }

            let isFinderDesktopBackdrop = (ownerName == "Finder") && ((r.width * r.height) / screenArea > 0.94)
            if isFinderDesktopBackdrop { continue }

            let clipped = r.intersection(qVisible)
            guard !clipped.isNull, clipped.width > 44, clipped.height > 44 else {
                // Ignores windows tucked off-screen during Reveal Desktop (e.g. y = 888) or tiny helper windows
                continue
            }

            let coveredFraction = (clipped.width * clipped.height) / visibleArea
            if coveredFraction > 0.03 {
                return false
            }
        }

        return true
    }

    func setTonearmDragging(_ dragging: Bool) {
        isDraggingTonearm = dragging
        if dragging {
            nudgeRenderLoop(duration: 1.5)
        } else {
            nudgeRenderLoop(duration: 2.0)
        }
    }

    private func setupObservers() {
        ncObservers.append(NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.rebuildScreensIfNeeded()
                let state = VinylState.shared
                self.sceneController.applyConfiguration(
                    preset: state.selectedScene,
                    framing: state.framingMode,
                    transparent: state.transparentBackground,
                    metrics: self.primaryViewportMetrics(),
                    animated: false
                )
                self.nudgeRenderLoop(duration: 0.5)
            }
        })

        ncObservers.append(NotificationCenter.default.addObserver(
            forName: NSNotification.Name.NSProcessInfoPowerStateDidChange,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.updatePreferredFrameRates()
            }
        })

        let wsnc = NSWorkspace.shared.notificationCenter
        wsObservers.append(wsnc.addObserver(forName: NSWorkspace.screensDidSleepNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.isDisplayAsleep = true
                self?.updateVisibilityAndPlayback()
            }
        })
        wsObservers.append(wsnc.addObserver(forName: NSWorkspace.screensDidWakeNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.isDisplayAsleep = false
                self?.nudgeRenderLoop(duration: 1.0)
                self?.refreshInteractiveHoverFromCursor()
            }
        })
        wsObservers.append(wsnc.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.isDisplayAsleep = false
                self?.checkFullscreenCoverage()
                self?.nudgeRenderLoop(duration: 1.2)
                self?.refreshInteractiveHoverFromCursor()
            }
        })
        wsObservers.append(wsnc.addObserver(forName: NSWorkspace.activeSpaceDidChangeNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.checkFullscreenCoverage()
                self?.updateVisibilityAndPlayback()
                self?.refreshInteractiveHoverFromCursor()
            }
        })
        wsObservers.append(wsnc.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.checkFullscreenCoverage()
                self?.updateVisibilityAndPlayback()
                self?.refreshInteractiveHoverFromCursor()
            }
        })

        let dnc = DistributedNotificationCenter.default()
        dncObservers.append(dnc.addObserver(forName: Notification.Name("com.apple.screenIsLocked"), object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.isScreenLocked = true
                self?.updateVisibilityAndPlayback()
                self?.clearDesktopInteractionHover()
            }
        })
        dncObservers.append(dnc.addObserver(forName: Notification.Name("com.apple.screenIsUnlocked"), object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.isScreenLocked = false
                self?.nudgeRenderLoop(duration: 1.0)
                self?.refreshInteractiveHoverFromCursor()
            }
        })
    }

    private func primaryViewportMetrics() -> ViewportMetrics {
        let screen = NSScreen.main ?? NSScreen.screens.first
        return ViewportMetrics.from(screen: screen)
    }

    private func nudgeRenderLoop(duration: TimeInterval) {
        let targetDeadline = Date().addingTimeInterval(duration)
        if targetDeadline > powerResumeDeadline {
            powerResumeDeadline = targetDeadline
        }
        updateVisibilityAndPlayback()

        settleTimer?.invalidate()
        settleTimer = Timer.scheduledTimer(withTimeInterval: duration + 0.15, repeats: false) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.updateVisibilityAndPlayback()
            }
        }
    }

    private func updatePreferredFrameRates() {
        let fps = ProcessInfo.processInfo.isLowPowerModeEnabled ? 20 : 30
        for win in windows.values {
            win.scnView.preferredFramesPerSecond = fps
        }
    }

    private func rebuildScreensIfNeeded() {
        let state = VinylState.shared
        let targetScreens: [NSScreen]
        if state.showOnAllDisplays {
            targetScreens = NSScreen.screens
        } else {
            targetScreens = [NSScreen.main ?? NSScreen.screens.first].compactMap { $0 }
        }

        var targetMap: [CGDirectDisplayID: NSScreen] = [:]
        for screen in targetScreens {
            if let num = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber {
                targetMap[CGDirectDisplayID(num.uint32Value)] = screen
            }
        }

        for (displayID, win) in windows where targetMap[displayID] == nil {
            win.scnView.isPlaying = false
            win.teardownCompanions()
            win.orderOut(nil)
            windows.removeValue(forKey: displayID)
        }

        for (displayID, screen) in targetMap {
            let dockInset = max(0, screen.visibleFrame.minY - screen.frame.minY)
            let topInset = max(0, screen.frame.maxY - screen.visibleFrame.maxY)
            if let existing = windows[displayID] {
                if existing.frame != screen.frame || abs(existing.dockBottomInset - dockInset) > 0.5 || abs(existing.topMenuBarInset - topInset) > 0.5 {
                    existing.updateLayout(for: screen, dockBottomInset: dockInset, topMenuBarInset: topInset)
                }
            } else {
                let win = DesktopWallpaperWindow(screen: screen, dockBottomInset: dockInset, topMenuBarInset: topInset, sceneController: sceneController)
                windows[displayID] = win
            }
        }
        updatePreferredFrameRates()
    }

    private func updateVisibilityAndPlayback() {
        syncQuranRotationTimer()
        let shouldShow = VinylState.shared.shouldShowDesktopWallpaper
        let canRender = shouldShow
            && !isScreenLocked
            && !isDisplayAsleep
            && !isCoveredByFullscreenApp
            && (isDraggingTonearm || sceneController.isPhysicallyAnimating || Date() < powerResumeDeadline)

        for win in windows.values {
            win.setWallpaperVisible(shouldShow)
            if win.scnView.isPlaying != canRender {
                win.scnView.isPlaying = canRender
            }
            if shouldShow && !canRender {
                win.scnView.setNeedsDisplay(win.scnView.bounds)
            }
        }
    }

    private func syncQuranRotationTimer() {
        let shouldRotate = VinylState.shared.shouldShowBackgroundQuran
            && !isScreenLocked
            && !isDisplayAsleep
            && !isCoveredByFullscreenApp
        if shouldRotate {
            if quranRotationTimer == nil {
                quranRotationTimer = Timer.scheduledTimer(withTimeInterval: 20.0, repeats: true) { _ in
                    Task { @MainActor in
                        VinylState.shared.advanceQuranVerse()
                    }
                }
            }
        } else {
            quranRotationTimer?.invalidate()
            quranRotationTimer = nil
        }
    }

    private func checkFullscreenCoverage() {
        let screens = Array(windows.values).map { $0.frame }
        guard !screens.isEmpty else {
            isCoveredByFullscreenApp = false
            return
        }

        guard let infoList = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else {
            isCoveredByFullscreenApp = false
            return
        }

        let ownPID = ProcessInfo.processInfo.processIdentifier
        var opaqueRects: [CGRect] = []
        for entry in infoList {
            guard let layer = entry[kCGWindowLayer as String] as? Int, layer == 0 else { continue }
            guard let alpha = entry[kCGWindowAlpha as String] as? Double, alpha > 0.96 else { continue }
            if let pid = entry[kCGWindowOwnerPID as String] as? Int32, pid == ownPID { continue }
            if let boundsDict = entry[kCGWindowBounds as String] as? [String: Any],
               let rect = CGRect(dictionaryRepresentation: boundsDict as CFDictionary) {
                opaqueRects.append(rect)
            }
        }

        guard let primaryHeight = NSScreen.screens.first?.frame.height else {
            isCoveredByFullscreenApp = false
            return
        }

        let allCovered = screens.allSatisfy { appKitRect in
            let quartzY = primaryHeight - (appKitRect.origin.y + appKitRect.height)
            let quartzRect = CGRect(x: appKitRect.origin.x, y: quartzY, width: appKitRect.width, height: appKitRect.height)
            return opaqueRects.contains { winRect in
                let inter = quartzRect.intersection(winRect)
                let coverage = (inter.width * inter.height) / max(1.0, quartzRect.width * quartzRect.height)
                return coverage > 0.96
            }
        }

        isCoveredByFullscreenApp = allCovered
    }
}

final class DesktopWallpaperWindow: NSWindow {
    let scnView: SCNView
    private let containerView: NSView
    private let quranHostingView: NSHostingView<DesktopQuranOverlayView>
    private let lyricsHostingView: NSHostingView<DesktopLyricsOverlayView>
    private let tonearmPanel: NSPanel
    private let tonearmInteractionView: TonearmInteractionView
    private weak var sceneController: VinylSceneController?
    private(set) var dockBottomInset: CGFloat
    private(set) var topMenuBarInset: CGFloat
    private var currentlyVisible = false

    init(screen: NSScreen, dockBottomInset: CGFloat, topMenuBarInset: CGFloat, sceneController: VinylSceneController) {
        let size = screen.frame.size
        self.dockBottomInset = dockBottomInset
        self.topMenuBarInset = topMenuBarInset
        self.sceneController = sceneController
        self.containerView = NSView(frame: CGRect(origin: .zero, size: size))
        self.scnView = SCNView(frame: CGRect(origin: .zero, size: size))
        self.quranHostingView = NSHostingView(
            rootView: DesktopQuranOverlayView(
                state: VinylState.shared,
                topMenuBarInset: topMenuBarInset,
                viewportSize: size
            )
        )
        self.lyricsHostingView = NSHostingView(
            rootView: DesktopLyricsOverlayView(
                state: VinylState.shared,
                dockBottomInset: dockBottomInset,
                viewportSize: size
            )
        )

        self.tonearmInteractionView = TonearmInteractionView(
            frame: CGRect(origin: .zero, size: size),
            scnView: scnView,
            sceneController: sceneController
        )
        self.tonearmPanel = NonActivatingDesktopPanel(
            contentRect: screen.frame,
            level: NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopIconWindow)) + 3)
        )
        self.tonearmInteractionView.autoresizingMask = [.width, .height]
        self.tonearmPanel.contentView = tonearmInteractionView
        self.tonearmPanel.ignoresMouseEvents = true

        super.init(
            contentRect: screen.frame,
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )

        self.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopWindow)) + 1)
        self.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
        self.ignoresMouseEvents = true
        self.isOpaque = false
        self.backgroundColor = .clear
        self.hasShadow = false
        self.canHide = false
        self.hidesOnDeactivate = false
        self.animationBehavior = .none
        self.isReleasedWhenClosed = false

        containerView.wantsLayer = true
        containerView.layer?.backgroundColor = NSColor.clear.cgColor
        containerView.autoresizingMask = [.width, .height]

        scnView.scene = sceneController.scene
        scnView.delegate = sceneController
        scnView.backgroundColor = .clear
        scnView.allowsCameraControl = false
        scnView.antialiasingMode = .multisampling4X
        scnView.preferredFramesPerSecond = ProcessInfo.processInfo.isLowPowerModeEnabled ? 20 : 30
        scnView.rendersContinuously = false
        scnView.isPlaying = false
        scnView.autoresizingMask = [.width, .height]
        scnView.wantsLayer = true
        scnView.layer?.backgroundColor = NSColor.clear.cgColor
        scnView.layer?.contentsScale = screen.backingScaleFactor

        quranHostingView.frame = CGRect(origin: .zero, size: size)
        quranHostingView.autoresizingMask = [.width, .height]
        quranHostingView.wantsLayer = true
        quranHostingView.layer?.backgroundColor = NSColor.clear.cgColor

        lyricsHostingView.frame = CGRect(origin: .zero, size: size)
        lyricsHostingView.autoresizingMask = [.width, .height]
        lyricsHostingView.wantsLayer = true
        lyricsHostingView.layer?.backgroundColor = NSColor.clear.cgColor

        containerView.addSubview(scnView)
        containerView.addSubview(lyricsHostingView)
        applyQuranLayerOrder(transparent: VinylState.shared.transparentBackground)

        self.contentView = containerView
        self.alphaValue = 0.0
        self.orderBack(nil)
    }

    func applyQuranLayerOrder(transparent: Bool) {
        quranHostingView.removeFromSuperview()
        if transparent {
            containerView.addSubview(quranHostingView, positioned: .below, relativeTo: scnView)
        } else {
            containerView.addSubview(quranHostingView, positioned: .below, relativeTo: lyricsHostingView)
        }
    }

    func updateLayout(for screen: NSScreen, dockBottomInset: CGFloat, topMenuBarInset: CGFloat) {
        self.dockBottomInset = dockBottomInset
        self.topMenuBarInset = topMenuBarInset
        self.setFrame(screen.frame, display: true)
        let bounds = CGRect(origin: .zero, size: screen.frame.size)
        containerView.frame = bounds
        scnView.frame = bounds
        scnView.layer?.contentsScale = screen.backingScaleFactor
        quranHostingView.frame = bounds
        quranHostingView.rootView = DesktopQuranOverlayView(
            state: VinylState.shared,
            topMenuBarInset: topMenuBarInset,
            viewportSize: screen.frame.size
        )
        lyricsHostingView.frame = bounds
        lyricsHostingView.rootView = DesktopLyricsOverlayView(
            state: VinylState.shared,
            dockBottomInset: dockBottomInset,
            viewportSize: screen.frame.size
        )

        tonearmPanel.setFrame(screen.frame, display: false)
        tonearmInteractionView.frame = bounds
    }

    func setTonearmInteractiveActive(_ active: Bool, cursorKind: VinylSceneController.TurntableHitKind?) {
        tonearmPanel.ignoresMouseEvents = !active
        tonearmInteractionView.currentCursorKind = cursorKind
    }

    func teardownCompanions() {
        tonearmPanel.orderOut(nil)
    }

    func setWallpaperVisible(_ visible: Bool) {
        if visible != currentlyVisible {
            currentlyVisible = visible
            if visible {
                self.orderBack(nil)
                tonearmPanel.orderFrontRegardless()
                NSAnimationContext.runAnimationGroup { ctx in
                    ctx.duration = 0.35
                    self.animator().alphaValue = 1.0
                }
            } else {
                tonearmPanel.ignoresMouseEvents = true
                tonearmPanel.orderOut(nil)
                NSAnimationContext.runAnimationGroup({ ctx in
                    ctx.duration = 0.30
                    self.animator().alphaValue = 0.0
                }, completionHandler: { [weak self] in
                    Task { @MainActor [weak self] in
                        guard let self, !self.currentlyVisible else { return }
                        self.orderOut(nil)
                    }
                })
            }
        }
    }
}

private final class NonActivatingDesktopPanel: NSPanel {
    private let targetLevel: NSWindow.Level

    init(contentRect: CGRect, level: NSWindow.Level) {
        self.targetLevel = level
        super.init(
            contentRect: contentRect,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        self.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
        self.becomesKeyOnlyIfNeeded = true
        self.isOpaque = false
        self.backgroundColor = .clear
        self.hasShadow = false
        self.canHide = false
        self.hidesOnDeactivate = false
        self.acceptsMouseMovedEvents = true
        self.animationBehavior = .none
        self.isReleasedWhenClosed = false
        self.level = targetLevel
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

@MainActor
private final class TonearmInteractionView: NSView {
    private unowned let scnView: SCNView
    private unowned let sceneController: VinylSceneController

    var currentCursorKind: VinylSceneController.TurntableHitKind? {
        didSet {
            if currentCursorKind != oldValue {
                window?.invalidateCursorRects(for: self)
            }
        }
    }

    private var activeHitKind: VinylSceneController.TurntableHitKind?
    private var mouseDownPoint: CGPoint = .zero
    private var isDragging = false

    init(frame: CGRect, scnView: SCNView, sceneController: VinylSceneController) {
        self.scnView = scnView
        self.sceneController = sceneController
        super.init(frame: frame)
        let tracking = NSTrackingArea(
            rect: .zero,
            options: [.mouseEnteredAndExited, .mouseMoved, .cursorUpdate, .inVisibleRect, .activeAlways],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(tracking)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func resetCursorRects() {
        let cursor: NSCursor
        if isDragging {
            cursor = .closedHand
        } else if let kind = currentCursorKind {
            cursor = (kind == .tonearm) ? .openHand : .pointingHand
        } else {
            cursor = .arrow
        }
        addCursorRect(bounds, cursor: cursor)
    }

    override func cursorUpdate(with event: NSEvent) {
        if isDragging {
            NSCursor.closedHand.set()
        } else if let kind = currentCursorKind {
            (kind == .tonearm ? NSCursor.openHand : NSCursor.pointingHand).set()
        } else {
            NSCursor.arrow.set()
        }
    }

    override func mouseMoved(with event: NSEvent) {
        DesktopWallpaperManager.shared.refreshInteractiveHoverFromCursor()
    }

    override func mouseDown(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        guard let kind = sceneController.hitKind(atViewPoint: pt, in: scnView) else {
            return
        }
        activeHitKind = kind
        mouseDownPoint = pt
        isDragging = false

        if kind == .tonearm {
            NSCursor.closedHand.set()
            sceneController.beginTonearmDrag(atViewPoint: pt, in: scnView)
            DesktopWallpaperManager.shared.setTonearmDragging(true)
        }
    }

    override func mouseDragged(with event: NSEvent) {
        guard let kind = activeHitKind, !kind.isPosterControl else { return }
        let pt = convert(event.locationInWindow, from: nil)
        let dist = hypot(pt.x - mouseDownPoint.x, pt.y - mouseDownPoint.y)

        if kind == .tonearm || dist >= 5.0 {
            if !isDragging {
                isDragging = true
                if kind != .tonearm {
                    sceneController.beginTonearmDrag(atViewPoint: pt, in: scnView)
                    DesktopWallpaperManager.shared.setTonearmDragging(true)
                }
                NSCursor.closedHand.set()
                window?.invalidateCursorRects(for: self)
            }
            _ = sceneController.updateTonearmDrag(atViewPoint: pt, in: scnView)
        }
    }

    override func mouseUp(with event: NSEvent) {
        let initialKind = activeHitKind
        defer {
            activeHitKind = nil
            isDragging = false
            if initialKind?.isPosterControl != true {
                DesktopWallpaperManager.shared.setTonearmDragging(false)
            }
            window?.invalidateCursorRects(for: self)
            DesktopWallpaperManager.shared.refreshInteractiveHoverFromCursor()
        }
        guard let initialKind else { return }
        let pt = convert(event.locationInWindow, from: nil)
        let dist = hypot(pt.x - mouseDownPoint.x, pt.y - mouseDownPoint.y)

        if initialKind.isPosterControl {
            guard dist < 24.0 else { return }
            let target = sceneController.hitKind(atViewPoint: pt, in: scnView) ?? initialKind
            switch target {
            case .posterPrevious:
                NowPlayingService.shared.previousTrack()
            case .posterNext:
                NowPlayingService.shared.nextTrack()
            case .posterPlayPause:
                VinylState.shared.requestTogglePlayback()
            default:
                if initialKind == .posterPrevious { NowPlayingService.shared.previousTrack() }
                else if initialKind == .posterNext { NowPlayingService.shared.nextTrack() }
                else { VinylState.shared.requestTogglePlayback() }
            }
            return
        }

        if dist < 5.0 {
            // Crisp single-click on tonearm, disk, or power button toggles putting arm on/off disk
            let willPlay = !VinylState.shared.effectiveTrack.isPlaying
            sceneController.endTonearmDrag(commitPlay: willPlay)
            VinylState.shared.requestTogglePlayback()
        } else {
            let finalRes = sceneController.updateTonearmDrag(atViewPoint: pt, in: scnView)
            let commitPlay = finalRes.isOverDisk
            sceneController.endTonearmDrag(commitPlay: commitPlay)
            if commitPlay {
                VinylState.shared.requestPlay()
            } else {
                VinylState.shared.requestPause()
            }
        }
    }

    override func mouseExited(with event: NSEvent) {
        guard !isDragging else { return }
        DesktopWallpaperManager.shared.refreshInteractiveHoverFromCursor()
        currentCursorKind = nil
        NSCursor.arrow.set()
    }
}
