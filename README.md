<div align="center">
  <img src="Resources/AppIcon.png" alt="iVinyl App Icon" width="112" />
  <h1>iVinyl for macOS</h1>
  <p>
    <strong>A native, photorealistic 3D turntable living on your Mac desktop — complete with interactive tonearm physics, invisible Home-Desktop poster playback zones, high-resolution sleeves, word-synced lyrics, and serene fading Quran verses in the background.</strong>
  </p>

  <p>
    <a href="https://github.com/ikingarmaan/ivinyl/releases/latest/download/iVinyl-1.0.0-macOS.dmg">
      <img src="https://img.shields.io/badge/Download-iVinyl%201.0.0%20DMG-d99b4e?style=for-the-badge&logo=apple&logoColor=white" alt="Download iVinyl DMG" />
    </a>
    <img src="https://img.shields.io/badge/macOS-14.0%2B%20(Apple%20Silicon%20%26%20Intel)-1f2328?style=for-the-badge" alt="macOS 14.0+ Universal" />
    <img src="https://img.shields.io/badge/Built%20with-Swift%20%C2%B7%20SceneKit%20%C2%B7%20Metal-f05138?style=for-the-badge" alt="Swift SceneKit Metal" />
  </p>
</div>

<p align="center">
  <img src="docs/screenshots/hero-listening-room.jpg" alt="iVinyl Listening Room on macOS Desktop" width="100%" />
</p>

---

## Download & Install

1. **[Download `iVinyl-1.0.0-macOS.dmg`](https://github.com/ikingarmaan/ivinyl/releases/latest/download/iVinyl-1.0.0-macOS.dmg)** from the [**Releases**](https://github.com/ikingarmaan/ivinyl/releases/latest) page (Universal binary for both Apple Silicon and Intel Macs running macOS 14 Sonoma or later).
2. Open the downloaded `.dmg` and drag **iVinyl.app** into **Applications**.
3. Launch **iVinyl** from Applications or Spotlight — it lives cleanly in your menu bar and behind your desktop icons.

> **First-Launch Gatekeeper Note:** Because iVinyl is distributed without a paid Apple Developer ID notarization certificate, macOS may show an "unidentified developer" prompt on first launch. To open it safely:
> - **Right-click (or Control-click)** `iVinyl.app` in Applications → click **Open** → confirm **Open**, **or**
> - Run `xattr -cr /Applications/iVinyl.app` in Terminal after copying it to `/Applications`.

<details>
<summary>Verify DMG Checksum (SHA-256)</summary>

```text
c7e59eddf64219e81d7fb7b4955c2b88e7c09bb5d42e4895e9f6e853040a09a5  iVinyl-1.0.0-macOS.dmg
```

</details>

---

## Features

### 1. Tactile 3D Turntable Physics & Draggable Tonearm
- Smooth **33⅓ RPM** platter spin with realistic motor spin-up and inertia coast-down.
- Real anisotropic radial vinyl groove highlights, spinning center label mapped to the playing track's artwork, and an articulated S-curved tonearm that tracks playback progress.
- **Zero-Clutter Invisible Album Poster Controls:** Keep your 3D album cover 100% pure with zero overlaid buttons — simply click the **left third** of the poster for **Previous**, **center** for **Play / Pause**, or **right third** for **Next Song**.
- **Home-Desktop-Only Interactivity:** Poster and tonearm touch zones activate strictly when your Home Desktop is exposed and automatically turn click-through whenever another app or Finder window is open, so foreground work is never interrupted.
- **Interactive On-Desktop Vinyl Control:** Grab and drop the tonearm onto the spinning record on your desktop to **play**, or lift and swing it back to the rest cradle to **pause**; pausing halts the platter cleanly.

### 2. Universal Now Playing Sync & High-Res Cover Art
- Syncs automatically across **Spotify**, **Apple Music**, **Safari**, **Chrome**, **Dia**, **Arc**, **Brave**, **Firefox**, **TIDAL**, **IINA**, **VLC**, **QuickTime**, **Roon**, and any macOS Now Playing source via an internal `MediaRemote` adapter (`NativeMediaBridge`) requiring **no Accessibility or Screen Recording permissions**.
- Filters out non-music local video files (`.mkv`, `.mp4`, episodes, movies) so watching films won't clutter your record shelf.
- Automatically enriches missing, pixelated, or rectangular thumbnails (such as YouTube/browser streams) using verified high-resolution artwork (`1000px–3000px`), trimming black letterbox bars into crisp framed sleeves.

### 3. Beat-Accurate Word-Synced Lyrics (6 Formats)
- Multi-source lyric pipeline combining **LRCLIB**, **NetEase YRC word-level karaoke**, **Genius**, and **YouTube audio timedtext** with cross-script **phonetic Dynamic Time Warping (DTW)** alignment across **English, Hindi, Urdu (RTL), and Romanized lyrics**.
- Switch live between **6 Instagram-inspired lyric styles** right from the **Lyrics** tab in Settings or the menu bar:
  - **Editorial** · **Karaoke** · **Typewriter** · **Neon** · **Story Card** · **Minimal**
- Includes live **Lyrics sync** timing nudges (`±0.25s`, saved automatically per track) and debounced track transitions so rapid skips never display mismatched lyrics.

<p align="center">
  <table>
    <tr>
      <td align="center" width="50%">
        <img src="docs/screenshots/lyrics-karaoke.jpg" alt="Karaoke Word-Synced Lyrics" />
        <br /><sub><b>Karaoke</b> — Word-by-word glow tracking on studio overhead deck</sub>
      </td>
      <td align="center" width="50%">
        <img src="docs/screenshots/lyrics-neon.jpg" alt="Neon Lyric Overlay" />
        <br /><sub><b>Neon</b> — Luminous studio lyric headline over the listening room</sub>
      </td>
    </tr>
  </table>
</p>

### 4. 9 Architectural Scenes & 7 Vinyl Pressings
Choose from **9 hand-crafted 3D environments** (or enable **Transparent background** with a soft shadow-catcher floor over your existing macOS wallpaper):

| Scene | Signature Architecture & Props | Default Vinyl Pressing |
| --- | --- | --- |
| **Listening Room** | Morning sunbeams, diagonal blind shadows, walnut console & botanical print | Black Wax |
| **After Hours** | Warm late-night mood with glowing amber table lamp | Black Wax |
| **Turntable** | Overhead studio desk perspective with LP sleeve beside the deck | Black Wax |
| **Midnight Tokyo** | Neon cyan/magenta ribs with warm desk wash | Ruby Glass |
| **Botanical Loft** | Sage studio plaster walls with sculptural ceramic planter | Jade Marble |
| **Brutalist Studio** | Raw architectural concrete desk and cool skylight wash | Frosted |
| **Bauhaus** | Terrazzo stone surface, exposed pulley plinth & geometric lithograph | Frosted |
| **Kyoto Zen** | Charred cedar slats, hinoki & brass plinth, Akari lantern & matcha cup | Jade Marble |
| **Space Age** | Signal-tangerine moulded plinth, Space Age mushroom lamp & orbital art | 24K Gold |

And customize any scene independently with **7 vinyl disc finishes**: `Auto` · `Black Wax` · `Art Disc` (Picture Disc) · `Frosted` · `24K Gold` · `Ruby` · `Jade Marble`.

<p align="center">
  <table>
    <tr>
      <td align="center" width="50%">
        <img src="docs/screenshots/scene-bauhaus.jpg" alt="Bauhaus Scene with Frosted Vinyl" />
        <br /><sub><b>Bauhaus</b> · Frosted Pressing</sub>
      </td>
      <td align="center" width="50%">
        <img src="docs/screenshots/scene-kyoto-zen.jpg" alt="Kyoto Zen Scene with Jade Marble Vinyl" />
        <br /><sub><b>Kyoto Zen</b> · Jade Marble Pressing</sub>
      </td>
    </tr>
    <tr>
      <td align="center" width="50%">
        <img src="docs/screenshots/scene-space-age.jpg" alt="Space Age Scene with 24K Gold Vinyl" />
        <br /><sub><b>Space Age</b> · 24K Gold Pressing</sub>
      </td>
      <td align="center" width="50%">
        <img src="docs/screenshots/scene-midnight-tokyo.jpg" alt="Midnight Tokyo Scene with Ruby Vinyl" />
        <br /><sub><b>Midnight Tokyo</b> · Ruby Pressing</sub>
      </td>
    </tr>
  </table>
</p>

### 5. MacBook Power Efficiency & Smart Song-Only Lifecycle
- **Auto-Open Only for Songs (`iVinylWatcher`):** An ultra-lightweight (`0.0%` idle CPU, Foundation-only, kernel `CFRunLoopRun`) background agent listens directly to macOS `MediaRemote` push events — zero polling timers, zero GPU, zero WindowServer overhead — and wakes **iVinyl** silently (`--auto-launched`, without stealing focus or popping Settings) only when an actual **song** plays.
- **Smart Movie, TV, Tutorial & Podcast Filtering (`CMediaClassifier`):** Identifies movies, `.mkv`/`.mp4` scene filenames, TV episodes (`S01E02`), trailers, podcasts, coding courses, reviews, and long non-music videos across Spotify, IINA, VLC, and web browsers so they never wake or clutter your turntable.
- **Auto-Quit After 1 Minute Paused:** When music stays paused or idle for 60 seconds (once Settings is closed), **iVinyl** closes completely to free all GPU/SceneKit memory until you play a song again.
- **0% Idle GPU Usage While Open:** Halts SceneKit rendering immediately when paused (after brisk platter brake & tonearm return), locked, asleep, or covered by fullscreen apps, backed by bounded LRU caches and wake recovery.

<p align="center">
  <table>
    <tr>
      <td align="center" width="50%">
        <img src="docs/screenshots/control-panel.jpg" alt="iVinyl Scene & Pressing Settings" width="320" />
        <br /><sub><b>Scene Tab</b> — 9 3D spaces, 7 pressings & camera framing</sub>
      </td>
      <td align="center" width="50%">
        <img src="docs/screenshots/control-panel-lyrics.jpg" alt="iVinyl Lyrics Format, Sync & Background Quran Verses" width="320" />
        <br /><sub><b>Lyrics Tab</b> — All 6 Instagram formats, sync offset & Quran ambience</sub>
      </td>
    </tr>
  </table>
</p>

### 6. Aesthetic Background Quran Verses (Gentle Crossfade Ambience)
- **Authentic Arabic Calligraphy & English Translation:** Displays curated short Quran verses in native `GeezaPro` Arabic alongside serif English translation and Surah citations (`Surah Ash-Sharh 94:5`, `Surah Ar-Ra'd 13:28`, `Surah Ad-Duha 93:5`, and more).
- **Soft Gradient Mist & 20s Dissolve Crossfade:** Verses smoothly fade in and out every 20 seconds (`0.0%` idle CPU between dissolves) with customizable **Fade intensity** (`Whisper`, `Balanced`, `Crisp`), translation toggle, and instant **Next Verse** cycling from Settings or the menu bar.
- **Depth-Aware Placement:** Sits **behind the 3D turntable** when using **Transparent background**, or blends softly into the negative upper wall space in sunlit/moody architectural scenes without covering your album sleeve, lyrics frame, or menu bar.

<p align="center">
  <table>
    <tr>
      <td align="center" width="50%">
        <img src="docs/screenshots/quran-after-hours.jpg" alt="Fading Quran Verse in After Hours Room" />
        <br /><sub><b>After Hours</b> — Candlelit golden Arabic calligraphy on mood wall</sub>
      </td>
      <td align="center" width="50%">
        <img src="docs/screenshots/quran-transparent.jpg" alt="Background Quran Verse in Transparent Mode" />
        <br /><sub><b>Transparent Mode</b> — Verse floating gently behind the 3D deck</sub>
      </td>
    </tr>
  </table>
</p>

---

## Build from Source

Requires **macOS 14.0+** with Xcode or Apple Command Line Tools (`swift` 6.0+ and `clang`).

### Build & Install Locally

```bash
git clone https://github.com/ikingarmaan/ivinyl.git
cd ivinyl
./scripts/build_app.sh --install
open /Applications/iVinyl.app
```

### Build a Universal `.dmg` (Apple Silicon + Intel)

```bash
./scripts/build_dmg.sh
```

This compiles both `NativeMediaBridge/VinylMediaBridge.m` and `iVinyl` as universal `arm64` + `x86_64` binaries and outputs `build/iVinyl-1.0.0-macOS.dmg` alongside its `.sha256` checksum.

### Developer Audit & Test Flags

```bash
# Test metadata cleaning, video filtering, high-res artwork lookup, and phonetic lyrics alignment
/Applications/iVinyl.app/Contents/MacOS/iVinyl --test-match

# Render offline 3D scene, lyrics format, and control panel snapshots for visual inspection
/Applications/iVinyl.app/Contents/MacOS/iVinyl --render-audit /tmp/ivinyl_audit
```

---

## Project Structure

```text
ivinyl/
├── Package.swift                  # SwiftPM manifest (macOS 14+, Metal / SceneKit / SwiftUI)
├── NativeMediaBridge/             # Objective-C MediaRemote helper, Perl adapter & zero-power LaunchAgent watcher
├── Resources/                     # App icons & botanical print texture
├── scripts/
│   ├── build_app.sh               # Release builder & /Applications installer (--universal, --install)
│   └── build_dmg.sh               # Compressed Universal macOS DMG + SHA-256 packager
└── Sources/
    ├── CMediaClassifier/          # Shared C classifier filtering movies, TV episodes, tutorials & podcasts from songs
    └── Vinyl/
        ├── App/                   # App entry point, 1m pause auto-quit lifecycle, --test-match & --render-audit
        ├── Desktop/               # Multi-display desktop window layer, Home-Desktop gating & poster/tonearm hit-testing
        ├── Models/                # Observable state, scenes, pressings, lyric styles & curated Quran verses
        ├── Rendering/             # Procedural 3D SceneKit PBR rooms, vinyl textures & lyric frame renderer
        ├── Services/              # Media bridge client, LaunchAgent watcher sync, artwork & lyrics pipeline
        └── UI/                    # Menu bar controller, resizable tabbed settings, lyrics & background Quran verse overlays
```
