import AppKit
import Combine
import Foundation

enum VinylScenePreset: String, CaseIterable, Identifiable, Codable {
    case listeningRoom = "listening_room"
    case afterHours = "after_hours"
    case turntable = "turntable"
    case midnightTokyo = "midnight_tokyo"
    case botanicalLoft = "botanical_loft"
    case brutalistStudio = "brutalist_studio"
    case bauhaus = "bauhaus"
    case kyotoZen = "kyoto_zen"
    case spaceAge = "space_age"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .listeningRoom: return "Listening Room"
        case .afterHours: return "After Hours"
        case .turntable: return "Turntable"
        case .midnightTokyo: return "Midnight Tokyo"
        case .botanicalLoft: return "Botanical Loft"
        case .brutalistStudio: return "Brutalist Studio"
        case .bauhaus: return "Bauhaus"
        case .kyotoZen: return "Kyoto Zen"
        case .spaceAge: return "Space Age"
        }
    }

    var defaultDiscStyle: VinylDiscStyle {
        switch self {
        case .listeningRoom, .afterHours, .turntable:
            return .classicBlack
        case .midnightTokyo:
            return .rubyGlass
        case .botanicalLoft, .kyotoZen:
            return .emeraldMarble
        case .brutalistStudio, .bauhaus:
            return .frostedClear
        case .spaceAge:
            return .goldPressing
        }
    }
}

enum VinylDiscStyle: String, CaseIterable, Identifiable, Codable {
    case matchScene = "match_scene"
    case classicBlack = "classic_black"
    case pictureDisc = "picture_disc"
    case frostedClear = "frosted_clear"
    case goldPressing = "gold_pressing"
    case rubyGlass = "ruby_glass"
    case emeraldMarble = "emerald_marble"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .matchScene: return "Auto"
        case .classicBlack: return "Black Wax"
        case .pictureDisc: return "Art Disc"
        case .frostedClear: return "Frosted"
        case .goldPressing: return "24K Gold"
        case .rubyGlass: return "Ruby"
        case .emeraldMarble: return "Jade Marble"
        }
    }

    func resolved(for scene: VinylScenePreset) -> VinylDiscStyle {
        self == .matchScene ? scene.defaultDiscStyle : self
    }
}

enum FramingMode: String, CaseIterable, Identifiable, Codable {
    case wide
    case mid
    case close

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .wide: return "Wide"
        case .mid: return "Mid"
        case .close: return "Close"
        }
    }
}

enum SettingsTab: String, CaseIterable, Identifiable {
    case scene
    case lyrics
    case desktop

    var id: String { rawValue }

    var title: String {
        switch self {
        case .scene: return "Scene"
        case .lyrics: return "Lyrics"
        case .desktop: return "Controls"
        }
    }

    var iconName: String {
        switch self {
        case .scene: return "photo"
        case .lyrics: return "text.quote"
        case .desktop: return "slider.horizontal.3"
        }
    }
}

enum LyricDisplayStyle: String, CaseIterable, Identifiable, Codable {
    case editorial
    case karaoke
    case typewriter
    case neon
    case card
    case minimal

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .editorial: return "Editorial"
        case .karaoke: return "Karaoke"
        case .typewriter: return "Typewriter"
        case .neon: return "Neon"
        case .card: return "Story Card"
        case .minimal: return "Minimal"
        }
    }

    var iconName: String {
        switch self {
        case .editorial: return "textformat"
        case .karaoke: return "music.mic"
        case .typewriter: return "keyboard"
        case .neon: return "sparkles"
        case .card: return "rectangle.portrait.on.rectangle.portrait"
        case .minimal: return "minus"
        }
    }

    var showsContextLines: Bool {
        switch self {
        case .editorial, .karaoke, .typewriter:
            return true
        case .neon, .card, .minimal:
            return false
        }
    }
}

struct NowPlayingTrack: Equatable {
    var title: String
    var artist: String
    var album: String
    var duration: Double
    var elapsed: Double
    var rate: Double
    var timestamp: TimeInterval
    var isPlaying: Bool
    var bundleId: String
    var appName: String
    var pid: Int32
    var artwork: NSImage?
    var artworkKey: String
    var isDemo: Bool = false

    static let empty = NowPlayingTrack(
        title: "",
        artist: "",
        album: "",
        duration: 0,
        elapsed: 0,
        rate: 0,
        timestamp: 0,
        isPlaying: false,
        bundleId: "",
        appName: "",
        pid: 0,
        artwork: nil,
        artworkKey: "",
        isDemo: false
    )

    var hasTrack: Bool {
        !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    func currentElapsed(at date: Date = Date()) -> Double {
        let base = max(0, elapsed)
        let computed: Double
        if isPlaying && timestamp > 0 {
            let effRate = rate > 0.01 ? rate : 1.0
            let delta = max(0, date.timeIntervalSince1970 - timestamp)
            computed = base + delta * effRate
        } else {
            computed = base
        }
        if duration > 0 {
            return min(duration, computed)
        }
        return computed
    }

    func progressFraction(at date: Date = Date()) -> Double {
        guard duration > 0.5 else { return 0 }
        return min(1.0, max(0.0, currentElapsed(at: date) / duration))
    }

    static func == (lhs: NowPlayingTrack, rhs: NowPlayingTrack) -> Bool {
        lhs.title == rhs.title &&
        lhs.artist == rhs.artist &&
        lhs.album == rhs.album &&
        abs(lhs.duration - rhs.duration) < 0.05 &&
        abs(lhs.elapsed - rhs.elapsed) < 0.05 &&
        abs(lhs.timestamp - rhs.timestamp) < 0.05 &&
        abs(lhs.rate - rhs.rate) < 0.01 &&
        lhs.isPlaying == rhs.isPlaying &&
        lhs.bundleId == rhs.bundleId &&
        lhs.appName == rhs.appName &&
        lhs.artworkKey == rhs.artworkKey &&
        lhs.isDemo == rhs.isDemo &&
        ((lhs.artwork == nil) == (rhs.artwork == nil))
    }
}

@MainActor
final class VinylState: ObservableObject {
    static let shared = VinylState()

    private enum Keys {
        static let scenePreset = "vinyl.scenePreset"
        static let framingMode = "vinyl.framingMode"
        static let transparentBackground = "vinyl.transparentBackground"
        static let desktopArtworkEnabled = "vinyl.desktopArtworkEnabled"
        static let desktopLyricsEnabled = "vinyl.desktopLyricsEnabled"
        static let desktopControlsEnabled = "vinyl.desktopControlsEnabled"
        static let backgroundQuranEnabled = "vinyl.backgroundQuranEnabled"
        static let quranShowTranslation = "vinyl.quranShowTranslation"
        static let quranFadeStyle = "vinyl.quranFadeStyle"
        static let lyricStyle = "vinyl.lyricStyle"
        static let vinylDiscStyle = "vinyl.vinylDiscStyle"
        static let hideArtworkOnPause = "vinyl.hideArtworkOnPause"
        static let launchAtLogin = "vinyl.launchAtLogin"
        static let showOnAllDisplays = "vinyl.showOnAllDisplays"
        static let autoOpenOnSong = "vinyl.autoOpenOnSong"
        static let autoQuitWhenPaused = "vinyl.autoQuitWhenPaused"
    }

    @Published var selectedScene: VinylScenePreset {
        didSet { UserDefaults.standard.set(selectedScene.rawValue, forKey: Keys.scenePreset) }
    }

    @Published var framingMode: FramingMode {
        didSet { UserDefaults.standard.set(framingMode.rawValue, forKey: Keys.framingMode) }
    }

    @Published var transparentBackground: Bool {
        didSet { UserDefaults.standard.set(transparentBackground, forKey: Keys.transparentBackground) }
    }

    @Published var desktopArtworkEnabled: Bool {
        didSet { UserDefaults.standard.set(desktopArtworkEnabled, forKey: Keys.desktopArtworkEnabled) }
    }

    @Published var desktopLyricsEnabled: Bool {
        didSet { UserDefaults.standard.set(desktopLyricsEnabled, forKey: Keys.desktopLyricsEnabled) }
    }

    @Published var desktopControlsEnabled: Bool {
        didSet { UserDefaults.standard.set(desktopControlsEnabled, forKey: Keys.desktopControlsEnabled) }
    }

    @Published var backgroundQuranEnabled: Bool {
        didSet { UserDefaults.standard.set(backgroundQuranEnabled, forKey: Keys.backgroundQuranEnabled) }
    }

    @Published var quranShowTranslation: Bool {
        didSet { UserDefaults.standard.set(quranShowTranslation, forKey: Keys.quranShowTranslation) }
    }

    @Published var quranFadeStyle: QuranFadeStyle {
        didSet { UserDefaults.standard.set(quranFadeStyle.rawValue, forKey: Keys.quranFadeStyle) }
    }

    @Published var lyricStyle: LyricDisplayStyle {
        didSet { UserDefaults.standard.set(lyricStyle.rawValue, forKey: Keys.lyricStyle) }
    }

    @Published var vinylDiscStyle: VinylDiscStyle {
        didSet { UserDefaults.standard.set(vinylDiscStyle.rawValue, forKey: Keys.vinylDiscStyle) }
    }

    @Published var hideArtworkOnPause: Bool {
        didSet { UserDefaults.standard.set(hideArtworkOnPause, forKey: Keys.hideArtworkOnPause) }
    }

    @Published var launchAtLogin: Bool {
        didSet {
            UserDefaults.standard.set(launchAtLogin, forKey: Keys.launchAtLogin)
            LaunchAtLoginService.setEnabled(launchAtLogin)
        }
    }

    @Published var showOnAllDisplays: Bool {
        didSet { UserDefaults.standard.set(showOnAllDisplays, forKey: Keys.showOnAllDisplays) }
    }

    @Published var autoOpenOnSong: Bool {
        didSet {
            UserDefaults.standard.set(autoOpenOnSong, forKey: Keys.autoOpenOnSong)
            AutoLaunchWatcherService.sync(enabled: autoOpenOnSong)
        }
    }

    @Published var autoQuitWhenPaused: Bool {
        didSet { UserDefaults.standard.set(autoQuitWhenPaused, forKey: Keys.autoQuitWhenPaused) }
    }

    @Published var track: NowPlayingTrack = .empty {
        didSet {
            let newKey = "\(track.title.lowercased())|\(track.artist.lowercased())"
            let oldKey = "\(oldValue.title.lowercased())|\(oldValue.artist.lowercased())"
            if newKey != oldKey {
                lyricSyncOffset = trackSyncOffsets[newKey] ?? 0.0
            }
        }
    }
    @Published var lyrics: LyricsPayload? = nil
    @Published var lyricSyncOffset: Double = 0.0
    @Published var demoModeActive: Bool = false
    @Published var activeQuranVerseIndex: Int = 0
    @Published var selectedSettingsTab: SettingsTab = .scene
    @Published var sceneThumbnails: [VinylScenePreset: NSImage] = [:]
    private var trackSyncOffsets: [String: Double] = [:]

    func nudgeLyricSync(by delta: Double) {
        let clamped = min(15.0, max(-15.0, ((lyricSyncOffset + delta) * 4.0).rounded() / 4.0))
        lyricSyncOffset = clamped
        if track.hasTrack {
            let key = "\(track.title.lowercased())|\(track.artist.lowercased())"
            trackSyncOffsets[key] = clamped
        }
    }

    func resetLyricSync() {
        lyricSyncOffset = 0.0
        if track.hasTrack {
            let key = "\(track.title.lowercased())|\(track.artist.lowercased())"
            trackSyncOffsets.removeValue(forKey: key)
        }
    }

    var effectiveTrack: NowPlayingTrack {
        if track.hasTrack {
            return track
        }
        if demoModeActive {
            return makeDemoTrack()
        }
        return .empty
    }

    var effectiveLyrics: LyricsPayload? {
        if track.hasTrack {
            return lyrics
        }
        if demoModeActive {
            return LyricsPayload.demoLyrics
        }
        return nil
    }

    var shouldShowDesktopWallpaper: Bool {
        guard desktopArtworkEnabled else { return false }
        if hideArtworkOnPause {
            return effectiveTrack.isPlaying
        }
        return true
    }

    var shouldShowDesktopLyrics: Bool {
        shouldShowDesktopWallpaper && desktopLyricsEnabled && effectiveTrack.hasTrack
    }

    var shouldShowDesktopControls: Bool {
        shouldShowDesktopWallpaper && desktopControlsEnabled
    }

    var shouldShowBackgroundQuran: Bool {
        shouldShowDesktopWallpaper && backgroundQuranEnabled
    }

    var activeQuranVerse: QuranVerse {
        let count = QuranVerse.collection.count
        guard count > 0 else {
            return QuranVerse(id: 0, arabic: "", english: "", reference: "")
        }
        let safeIndex = ((activeQuranVerseIndex % count) + count) % count
        return QuranVerse.collection[safeIndex]
    }

    func advanceQuranVerse() {
        let count = QuranVerse.collection.count
        guard count > 0 else { return }
        activeQuranVerseIndex = (activeQuranVerseIndex + 1) % count
    }

    func previousQuranVerse() {
        let count = QuranVerse.collection.count
        guard count > 0 else { return }
        activeQuranVerseIndex = (activeQuranVerseIndex - 1 + count) % count
    }

    var usesWallFrameLyrics: Bool {
        !transparentBackground && selectedScene != .turntable
    }

    private var demoStartedAt: Date = Date()

    private init() {
        let defaults = UserDefaults.standard
        if let rawScene = defaults.string(forKey: Keys.scenePreset),
           let parsedScene = VinylScenePreset(rawValue: rawScene) {
            self.selectedScene = parsedScene
        } else {
            self.selectedScene = .listeningRoom
        }

        if let rawFraming = defaults.string(forKey: Keys.framingMode),
           let parsedFraming = FramingMode(rawValue: rawFraming) {
            self.framingMode = parsedFraming
        } else {
            self.framingMode = .mid
        }

        self.transparentBackground = defaults.object(forKey: Keys.transparentBackground) as? Bool ?? false
        self.desktopArtworkEnabled = defaults.object(forKey: Keys.desktopArtworkEnabled) as? Bool ?? true
        self.desktopLyricsEnabled = defaults.object(forKey: Keys.desktopLyricsEnabled) as? Bool ?? true
        self.desktopControlsEnabled = defaults.object(forKey: Keys.desktopControlsEnabled) as? Bool ?? true
        self.backgroundQuranEnabled = defaults.object(forKey: Keys.backgroundQuranEnabled) as? Bool ?? true
        self.quranShowTranslation = defaults.object(forKey: Keys.quranShowTranslation) as? Bool ?? true
        if let rawFade = defaults.string(forKey: Keys.quranFadeStyle),
           let parsedFade = QuranFadeStyle(rawValue: rawFade) {
            self.quranFadeStyle = parsedFade
        } else {
            self.quranFadeStyle = .ambient
        }
        self.activeQuranVerseIndex = Int.random(in: 0..<QuranVerse.collection.count)
        if let rawStyle = defaults.string(forKey: Keys.lyricStyle),
           let parsedStyle = LyricDisplayStyle(rawValue: rawStyle) {
            self.lyricStyle = parsedStyle
        } else {
            self.lyricStyle = .editorial
        }
        if let rawDisc = defaults.string(forKey: Keys.vinylDiscStyle),
           let parsedDisc = VinylDiscStyle(rawValue: rawDisc) {
            self.vinylDiscStyle = parsedDisc
        } else {
            self.vinylDiscStyle = .matchScene
        }
        self.hideArtworkOnPause = defaults.object(forKey: Keys.hideArtworkOnPause) as? Bool ?? false
        self.launchAtLogin = LaunchAtLoginService.isEnabled()
        self.showOnAllDisplays = defaults.object(forKey: Keys.showOnAllDisplays) as? Bool ?? true
        self.autoOpenOnSong = defaults.object(forKey: Keys.autoOpenOnSong) as? Bool ?? true
        self.autoQuitWhenPaused = defaults.object(forKey: Keys.autoQuitWhenPaused) as? Bool ?? true
    }

    func toggleDemoMode() {
        if !demoModeActive {
            demoStartedAt = Date()
        }
        demoModeActive.toggle()
    }

    func cycleLyricStyle() {
        let all = LyricDisplayStyle.allCases
        guard let idx = all.firstIndex(of: lyricStyle) else { return }
        lyricStyle = all[(idx + 1) % all.count]
    }

    func requestPlay() {
        if track.hasTrack {
            let now = Date().timeIntervalSince1970
            let curElapsed = track.currentElapsed(at: Date(timeIntervalSince1970: now))
            var optimistic = track
            optimistic.isPlaying = true
            optimistic.rate = track.rate > 0.01 ? track.rate : 1.0
            optimistic.elapsed = curElapsed
            optimistic.timestamp = now
            track = optimistic
            NowPlayingService.shared.play()
        } else {
            NowPlayingService.shared.play()
            Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: 320_000_000)
                guard let self, !self.track.hasTrack else { return }
                self.demoStartedAt = Date()
                self.demoModeActive = true
            }
        }
    }

    func requestPause() {
        if track.hasTrack {
            let now = Date().timeIntervalSince1970
            let curElapsed = track.currentElapsed(at: Date(timeIntervalSince1970: now))
            var optimistic = track
            optimistic.isPlaying = false
            optimistic.rate = 0.0
            optimistic.elapsed = curElapsed
            optimistic.timestamp = now
            track = optimistic
            NowPlayingService.shared.pause()
        } else if demoModeActive {
            demoModeActive = false
        } else {
            NowPlayingService.shared.pause()
        }
    }

    func requestTogglePlayback() {
        if effectiveTrack.isPlaying {
            requestPause()
        } else {
            requestPlay()
        }
    }

    private func makeDemoTrack() -> NowPlayingTrack {
        NowPlayingTrack(
            title: "Midnight Groove (Preview)",
            artist: "iVinyl Studio Session",
            album: "Analog Sessions Vol. 1",
            duration: 248,
            elapsed: 0,
            rate: 1.0,
            timestamp: demoStartedAt.timeIntervalSince1970,
            isPlaying: true,
            bundleId: Bundle.main.bundleIdentifier ?? "com.armank.vinyl",
            appName: "iVinyl Preview",
            pid: ProcessInfo.processInfo.processIdentifier,
            artwork: ProceduralArtwork.demoCoverImage(),
            artworkKey: "vinyl-demo-cover",
            isDemo: true
        )
    }
}
