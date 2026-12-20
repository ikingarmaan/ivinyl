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
    private var settleTimer: Timer?
    private var powerResumeDeadline: Date = .distantPast
    private var globalMouseMoveMonitor: Any?
    private var localMouseMoveMonitor: Any?
    private var controlsHideTimer: Timer?
    private var controlsRevealDeadline: Date = .distantPast
    private var isControlsRevealed = true
    private var lastObservedCursorPoint: NSPoint = .zero
    private var isDraggingTonearm = false
    private var ncObservers: [NSObjectProtocol] = []
    private var wsObservers: [NSObjectProtocol] = []
    private var dncObservers: [NSObjectProtocol] = []

    nonisolated private static let controlsAutoHideDelay: TimeInterval = 2.8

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

        state.$tonearmHintText
            .sink { [weak self] hint in
                if let hint, !hint.isEmpty {
                    self?.pokeControlsAutoHide(duration: 2.4)
                }
            }
            .store(in: &cancellables)

        state.$desktopControlsEnabled
            .dropFirst()
            .sink { [weak self] enabled in
                if enabled {
                    self?.pokeControlsAutoHide(duration: 2.8)
                }
            }
            .store(in: &cancellables)

        Publishers.CombineLatest4(
            state.$desktopArtworkEnabled,
            state.$desktopLyricsEnabled,
            state.$desktopControlsEnabled,
            Publishers.CombineLatest(state.$hideArtworkOnPause, state.$showOnAllDisplays)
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
        pokeControlsAutoHide(duration: 3.4)

        let initialSample = state.effectiveTrack.artwork
        DispatchQueue.global(qos: .userInitiated).async {
            let thumbs = VinylSceneController.loadOrRenderSceneThumbnails(sampleArtwork: initialSample)
            DispatchQueue.main.async {
                VinylState.shared.sceneThumbnails = thumbs
            }
        }

        // Lightweight fullscreen coverage check every 2.0s (no pixel capture, geometry only)
        occlusionTimer = Timer.scheduledTimer(withTimeInterval: 2.0, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                if VinylState.shared.shouldShowDesktopWallpaper {
                    self.checkFullscreenCoverage()
                    self.updateVisibilityAndPlayback()
                }
            }
        }

        installDesktopTonearmMonitor()
    }

    func stop() {
        occlusionTimer?.invalidate()
        occlusionTimer = nil
        settleTimer?.invalidate()
        settleTimer = nil
        controlsHideTimer?.invalidate()
        controlsHideTimer = nil
        if let monitor = globalMouseMoveMonitor {
            NSEvent.removeMonitor(monitor)
            globalMouseMoveMonitor = nil
        }
        if let localMonitor = localMouseMoveMonitor {
            NSEvent.removeMonitor(localMonitor)
            localMouseMoveMonitor = nil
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
        lastObservedCursorPoint = NSEvent.mouseLocation
        if globalMouseMoveMonitor == nil {
            globalMouseMoveMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.mouseMoved, .leftMouseDragged]) { [weak self] _ in
                if Thread.isMainThread {
                    MainActor.assumeIsolated { [weak self] in
                        self?.handleCursorActivity()
                    }
                } else {
                    Task { @MainActor [weak self] in
                        self?.handleCursorActivity()
                    }
                }
            }
        }
        if localMouseMoveMonitor == nil {
            localMouseMoveMonitor = NSEvent.addLocalMonitorForEvents(matching: [.mouseMoved, .leftMouseDragged]) { [weak self] event in
                if Thread.isMainThread {
                    MainActor.assumeIsolated { [weak self] in
                        self?.handleCursorActivity()
                    }
                }
                return event
            }
        }
    }

    private func handleCursorActivity() {
        let loc = NSEvent.mouseLocation
        if hypot(loc.x - lastObservedCursorPoint.x, loc.y - lastObservedCursorPoint.y) >= 2.0 {
            lastObservedCursorPoint = loc
            pokeControlsAutoHide()
        }
        refreshTonearmHoverFromCursor()
    }

    private func pokeControlsAutoHide(duration: TimeInterval = DesktopWallpaperManager.controlsAutoHideDelay) {
        guard VinylState.shared.shouldShowDesktopControls,
              !isScreenLocked,
              !isDisplayAsleep,
              !isCoveredByFullscreenApp else {
            return
        }
        controlsRevealDeadline = Date().addingTimeInterval(duration)
        if !isControlsRevealed {
            isControlsRevealed = true
            updateVisibilityAndPlayback()
        }
        scheduleControlsHideCheckIfNeeded()
    }

    private func scheduleControlsHideCheckIfNeeded() {
        guard controlsHideTimer == nil else { return }
        let wait = max(0.35, controlsRevealDeadline.timeIntervalSinceNow)
        controlsHideTimer = Timer.scheduledTimer(withTimeInterval: wait + 0.04, repeats: false) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.controlsHideTimer = nil
                let hoveringControls = self.windows.values.contains { $0.isControlsInteracting }
                let hintActive = !(VinylState.shared.tonearmHintText?.isEmpty ?? true)
                if hoveringControls || self.isDraggingTonearm || hintActive {
                    self.controlsRevealDeadline = Date().addingTimeInterval(1.1)
                    self.scheduleControlsHideCheckIfNeeded()
                } else if self.controlsRevealDeadline.timeIntervalSinceNow > 0.08 {
                    self.scheduleControlsHideCheckIfNeeded()
                } else {
                    self.isControlsRevealed = false
                    self.updateVisibilityAndPlayback()
                }
            }
        }
    }

    private func refreshTonearmHoverFromCursor() {
        guard !isDraggingTonearm else { return }
        guard VinylState.shared.shouldShowDesktopWallpaper, !isScreenLocked, !isDisplayAsleep, !isCoveredByFullscreenApp else {
            for win in windows.values {
                win.setTonearmInteractiveActive(false, cursorKind: nil)
            }
            sceneController.setTurntableHover(nil)
            if VinylState.shared.tonearmHintText != nil { VinylState.shared.tonearmHintText = nil }
            return
        }

        let mouseLoc = NSEvent.mouseLocation
        var matchedWin: DesktopWallpaperWindow?
        var matchedKind: VinylSceneController.TurntableHitKind?

        for win in windows.values where win.frame.contains(mouseLoc) {
            let localPt = CGPoint(x: mouseLoc.x - win.frame.minX, y: mouseLoc.y - win.frame.minY)
            let zone = sceneController.projectedTurntableZoneRect(in: win.scnView)
            guard zone.contains(localPt) else { continue }
            guard !isCursorCoveredByForegroundWindow(atScreenPoint: mouseLoc) else { continue }
            if let kind = sceneController.hitKind(atViewPoint: localPt, in: win.scnView) {
                matchedWin = win
                matchedKind = kind
                break
            }
        }

        for win in windows.values {
            if win === matchedWin {
                win.setTonearmInteractiveActive(true, cursorKind: matchedKind)
            } else {
                win.setTonearmInteractiveActive(false, cursorKind: nil)
            }
        }

        sceneController.setTurntableHover(matchedKind)
        if matchedKind != nil {
            nudgeRenderLoop(duration: 0.6)
            let isPlaying = VinylState.shared.effectiveTrack.isPlaying
            switch matchedKind! {
            case .tonearm:
                VinylState.shared.tonearmHintText = isPlaying ? "Drag arm away or click to pause" : "Drag arm onto disk or click to play"
            case .vinylDisc, .powerButton:
                VinylState.shared.tonearmHintText = isPlaying ? "Click disk to pause" : "Click disk to play"
            }
        } else if VinylState.shared.tonearmHintText != nil {
            VinylState.shared.tonearmHintText = nil
        }
    }

    private func isCursorCoveredByForegroundWindow(atScreenPoint pt: NSPoint) -> Bool {
        guard let primaryHeight = NSScreen.screens.first?.frame.height,
              let infoList = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else {
            return false
        }
        let quartzPt = CGPoint(x: pt.x, y: primaryHeight - pt.y)
        let ownPID = ProcessInfo.processInfo.processIdentifier
        for entry in infoList {
            guard let layer = entry[kCGWindowLayer as String] as? Int, layer >= 0 else { continue }
            guard let alpha = entry[kCGWindowAlpha as String] as? Double, alpha > 0.05 else { continue }
            if let pid = entry[kCGWindowOwnerPID as String] as? Int32, pid == ownPID {
                // Allow Vinyl's own floating settings/controls panel to block the turntable beneath it
                if layer >= 0 {
                    if let bd = entry[kCGWindowBounds as String] as? [String: Any],
                       let r = CGRect(dictionaryRepresentation: bd as CFDictionary),
                       r.contains(quartzPt) {
                        return true
                    }
                }
                continue
            }
            if let bd = entry[kCGWindowBounds as String] as? [String: Any],
               let r = CGRect(dictionaryRepresentation: bd as CFDictionary),
               r.contains(quartzPt) {
                return true
            }
        }
        return false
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
                self?.pokeControlsAutoHide(duration: 2.8)
            }
        })
        wsObservers.append(wsnc.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.isDisplayAsleep = false
                self?.checkFullscreenCoverage()
                self?.nudgeRenderLoop(duration: 1.2)
                self?.pokeControlsAutoHide(duration: 2.8)
            }
        })
        wsObservers.append(wsnc.addObserver(forName: NSWorkspace.activeSpaceDidChangeNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.checkFullscreenCoverage()
                self?.updateVisibilityAndPlayback()
            }
        })
        wsObservers.append(wsnc.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.checkFullscreenCoverage()
                self?.updateVisibilityAndPlayback()
            }
        })

        let dnc = DistributedNotificationCenter.default()
        dncObservers.append(dnc.addObserver(forName: Notification.Name("com.apple.screenIsLocked"), object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.isScreenLocked = true
                self?.updateVisibilityAndPlayback()
            }
        })
        dncObservers.append(dnc.addObserver(forName: Notification.Name("com.apple.screenIsUnlocked"), object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.isScreenLocked = false
                self?.nudgeRenderLoop(duration: 1.0)
                self?.pokeControlsAutoHide(duration: 2.8)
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
            if let existing = windows[displayID] {
                if existing.frame != screen.frame || abs(existing.dockBottomInset - dockInset) > 0.5 {
                    existing.updateLayout(for: screen, dockBottomInset: dockInset)
                }
            } else {
                let win = DesktopWallpaperWindow(screen: screen, dockBottomInset: dockInset, sceneController: sceneController)
                windows[displayID] = win
            }
        }
        updatePreferredFrameRates()
    }

    private func updateVisibilityAndPlayback() {
        let shouldShow = VinylState.shared.shouldShowDesktopWallpaper
        let showControls = VinylState.shared.shouldShowDesktopControls
            && !isCoveredByFullscreenApp
            && !isScreenLocked
            && !isDisplayAsleep
            && isControlsRevealed
        let canRender = shouldShow
            && !isScreenLocked
            && !isDisplayAsleep
            && !isCoveredByFullscreenApp
            && (isDraggingTonearm || sceneController.isPhysicallyAnimating || Date() < powerResumeDeadline)

        for win in windows.values {
            win.setWallpaperVisible(shouldShow, controlsVisible: showControls)
            if win.scnView.isPlaying != canRender {
                win.scnView.isPlaying = canRender
            }
            if shouldShow && !canRender {
                win.scnView.setNeedsDisplay(win.scnView.bounds)
            }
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
    private let lyricsHostingView: NSHostingView<DesktopLyricsOverlayView>
    private let controlsPanel: NSPanel
    private let controlsInteraction = DesktopControlsInteractionModel()
    private let controlsHostingView: DesktopControlsHostingView
    private let tonearmPanel: NSPanel
    private let tonearmInteractionView: TonearmInteractionView
    private weak var sceneController: VinylSceneController?
    private(set) var dockBottomInset: CGFloat
    private var currentlyVisible = false
    private var controlsCurrentlyVisible = false

    var isControlsInteracting: Bool {
        controlsInteraction.isBarHovered
            || controlsInteraction.isTimelineHovered
            || controlsInteraction.hoveredButtonId != nil
    }

    init(screen: NSScreen, dockBottomInset: CGFloat, sceneController: VinylSceneController) {
        let size = screen.frame.size
        self.dockBottomInset = dockBottomInset
        self.sceneController = sceneController
        self.containerView = NSView(frame: CGRect(origin: .zero, size: size))
        self.scnView = SCNView(frame: CGRect(origin: .zero, size: size))
        self.lyricsHostingView = NSHostingView(
            rootView: DesktopLyricsOverlayView(
                state: VinylState.shared,
                dockBottomInset: dockBottomInset,
                viewportSize: size
            )
        )

        self.controlsInteraction.isDockRevealed = false
        self.controlsHostingView = DesktopControlsHostingView(
            rootView: DesktopControlsBarView(
                state: VinylState.shared,
                interaction: controlsInteraction,
                viewportWidth: size.width
            )
        )
        let barFrame = Self.controlsPanelFrame(for: screen, dockBottomInset: dockBottomInset)
        self.controlsPanel = NonActivatingDesktopPanel(
            contentRect: barFrame,
            levelOffset: 3
        )
        self.controlsHostingView.frame = CGRect(origin: .zero, size: barFrame.size)
        self.controlsHostingView.autoresizingMask = [.width, .height]
        self.controlsHostingView.wantsLayer = true
        self.controlsHostingView.layer?.backgroundColor = NSColor.clear.cgColor
        self.controlsPanel.contentView = controlsHostingView
        self.controlsPanel.alphaValue = 0.0

        self.tonearmInteractionView = TonearmInteractionView(
            frame: CGRect(origin: .zero, size: size),
            scnView: scnView,
            sceneController: sceneController
        )
        self.tonearmPanel = NonActivatingDesktopPanel(
            contentRect: screen.frame,
            levelOffset: 2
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

        lyricsHostingView.frame = CGRect(origin: .zero, size: size)
        lyricsHostingView.autoresizingMask = [.width, .height]
        lyricsHostingView.wantsLayer = true
        lyricsHostingView.layer?.backgroundColor = NSColor.clear.cgColor

        containerView.addSubview(scnView)
        containerView.addSubview(lyricsHostingView)

        self.contentView = containerView
        self.alphaValue = 0.0
        self.orderBack(nil)
    }

    private static func controlsPanelFrame(for screen: NSScreen, dockBottomInset: CGFloat) -> CGRect {
        let vf = screen.visibleFrame
        let leftInset = max(0, vf.minX - screen.frame.minX)
        let panelW = min(310.0, max(120.0, screen.frame.width - leftInset - 16.0))
        let panelH = min(380.0, max(260.0, vf.height - 24.0))
        let x = screen.frame.minX + leftInset + 8.0
        let y = vf.midY - panelH * 0.5
        return CGRect(x: x, y: y, width: panelW, height: panelH)
    }

    func updateLayout(for screen: NSScreen, dockBottomInset: CGFloat) {
        self.dockBottomInset = dockBottomInset
        self.setFrame(screen.frame, display: true)
        let bounds = CGRect(origin: .zero, size: screen.frame.size)
        containerView.frame = bounds
        scnView.frame = bounds
        scnView.layer?.contentsScale = screen.backingScaleFactor
        lyricsHostingView.frame = bounds
        lyricsHostingView.rootView = DesktopLyricsOverlayView(
            state: VinylState.shared,
            dockBottomInset: dockBottomInset,
            viewportSize: screen.frame.size
        )

        let barFrame = Self.controlsPanelFrame(for: screen, dockBottomInset: dockBottomInset)
        controlsPanel.setFrame(barFrame, display: true)
        controlsHostingView.frame = CGRect(origin: .zero, size: barFrame.size)
        controlsHostingView.rootView = DesktopControlsBarView(
            state: VinylState.shared,
            interaction: controlsInteraction,
            viewportWidth: screen.frame.width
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
        controlsPanel.orderOut(nil)
    }

    func setWallpaperVisible(_ visible: Bool, controlsVisible: Bool) {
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

        if controlsVisible != controlsCurrentlyVisible {
            controlsCurrentlyVisible = controlsVisible
            if controlsVisible {
                controlsPanel.alphaValue = 1.0
                controlsPanel.ignoresMouseEvents = false
                controlsPanel.orderFrontRegardless()
                DispatchQueue.main.async { [weak self] in
                    guard let self, self.controlsCurrentlyVisible else { return }
                    self.controlsInteraction.isDockRevealed = true
                }
            } else {
                controlsPanel.ignoresMouseEvents = true
                controlsInteraction.isDockRevealed = false
                controlsInteraction.isBarHovered = false
                controlsInteraction.isTimelineHovered = false
                controlsInteraction.hoveredButtonId = nil
                Task { @MainActor [weak self] in
                    try? await Task.sleep(nanoseconds: 360_000_000)
                    guard let self, !self.controlsCurrentlyVisible else { return }
                    self.controlsPanel.orderOut(nil)
                }
            }
        }
    }
}

private final class NonActivatingDesktopPanel: NSPanel {
    init(contentRect: CGRect, levelOffset: Int) {
        super.init(
            contentRect: contentRect,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        self.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopWindow)) + levelOffset)
        self.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
        self.becomesKeyOnlyIfNeeded = true
        self.isFloatingPanel = false
        self.isOpaque = false
        self.backgroundColor = .clear
        self.hasShadow = false
        self.canHide = false
        self.hidesOnDeactivate = false
        self.animationBehavior = .none
        self.isReleasedWhenClosed = false
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

private final class DesktopControlsHostingView: NSHostingView<DesktopControlsBarView> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func hitTest(_ point: NSPoint) -> NSView? {
        // Keep everything outside the slim left ~50pt vertical dock click-through for desktop icons
        let local = convert(point, from: superview)
        guard bounds.contains(local),
              local.x >= 4.0,
              local.x <= 60.0,
              abs(local.y - bounds.midY) <= 172.0 else {
            return nil
        }
        return super.hitTest(point)
    }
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
        guard let kind = activeHitKind else { return }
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
            let res = sceneController.updateTonearmDrag(atViewPoint: pt, in: scnView)
            VinylState.shared.tonearmHintText = res.isOverDisk
                ? "On vinyl disk — release to play"
                : "Away from disk — release to stop"
        }
    }

    override func mouseUp(with event: NSEvent) {
        defer {
            activeHitKind = nil
            isDragging = false
            DesktopWallpaperManager.shared.setTonearmDragging(false)
            window?.invalidateCursorRects(for: self)
            VinylState.shared.tonearmHintText = nil
        }
        guard activeHitKind != nil else { return }
        let pt = convert(event.locationInWindow, from: nil)
        let dist = hypot(pt.x - mouseDownPoint.x, pt.y - mouseDownPoint.y)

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
        sceneController.setTurntableHover(nil)
        currentCursorKind = nil
        if VinylState.shared.tonearmHintText != nil {
            VinylState.shared.tonearmHintText = nil
        }
        NSCursor.arrow.set()
    }
}
