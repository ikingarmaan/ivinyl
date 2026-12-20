<div align="center">
  <img src="Resources/AppIcon.png" alt="iVinyl App Icon" width="112" />
  <h1>iVinyl for macOS</h1>
  <p>
    <strong>A native, photorealistic 3D turntable living on your Mac desktop — complete with interactive tonearm physics, high-resolution album sleeves, floating transport controls, and word-synced lyrics.</strong>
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
4aadaccd72b9dc1c5726af1f4f7dc0e15796c88c8c7bb5d8e8e43f6ea48141cb  iVinyl-1.0.0-macOS.dmg
```

</details>

---

## Features

### 1. Tactile 3D Turntable Physics & Draggable Tonearm
- Smooth **33⅓ RPM** platter spin with realistic motor spin-up and inertia coast-down.
- Real anisotropic radial vinyl groove highlights, spinning center label mapped to the playing track's artwork, and an articulated S-curved tonearm that tracks playback progress.
- **Interactive On-Desktop Vinyl Control:** Grab and drop the tonearm onto the spinning record on your desktop to **play**, or lift and swing it back to the rest cradle to **pause**.
- Ultra-minimal **auto-hiding vertical dock along the left edge** (`50pt` wide) that appears smoothly on cursor movement and tucks away when idle — featuring a rotating mini vinyl disc, circular progress ring, animated micro-equalizer bars, vertical scrub rail, and spring slide-out track card on hover.

### 2. Universal Now Playing Sync & High-Res Cover Art
- Syncs automatically across **Spotify**, **Apple Music**, **Safari**, **Chrome**, **Dia**, **Arc**, **Brave**, **Firefox**, **TIDAL**, **IINA**, **VLC**, **QuickTime**, **Roon**, and any macOS Now Playing source via an internal `MediaRemote` adapter (`NativeMediaBridge`) requiring **no Accessibility or Screen Recording permissions**.
- Filters out non-music local video files (`.mkv`, `.mp4`, episodes, movies) so watching films won't clutter your record shelf.
- Automatically enriches missing, pixelated, or rectangular thumbnails (such as YouTube/browser streams) using verified high-resolution artwork (`1000px–3000px`), trimming black letterbox bars into crisp framed sleeves.

### 3. Beat-Accurate Word-Synced Lyrics (6 Formats)
- Multi-source lyric pipeline combining **LRCLIB**, **NetEase YRC word-level karaoke**, **Genius**, and **YouTube audio timedtext** with cross-script **phonetic Dynamic Time Warping (DTW)** alignment across **English, Hindi, Urdu (RTL), and Romanized lyrics**.
- Switch live between **6 Instagram-inspired lyric styles** right from the desktop pill, menu bar, or settings window:
  - **Editorial** · **Karaoke** · **Typewriter** · **Neon** · **Story Card** · **Minimal**
- Includes live timing trim (`±100ms` sync offset) saved per listening setup and debounced track transitions so rapid skips never display mismatched lyrics.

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

### 5. Engineered for Near-Zero Idle Overhead
- **0% Idle GPU Usage:** Automatically halts SceneKit continuous rendering whenever music is paused (after tonearm return & platter coast-down), your Mac sleeps or locks, or an app enters fullscreen.
- **Bounded Caches & Self-Healing Media Bridge:** Uses bounded LRU memory/disk caches for artwork and lyrics, `SIGPIPE` protection, exponential bridge backoff, and instant wake recovery (`NSWorkspace.didWakeNotification`).
- **Resizable Settings Window & Menu Bar Controls:** Remembers your window size and frame, supports multi-display setups, **Framing** (`Wide` / `Mid` / `Close`), **Hide artwork on pause**, and **Launch at login** (`SMAppService`).

<p align="center">
  <img src="docs/screenshots/control-panel.jpg" alt="iVinyl Resizable Settings Window" width="380" />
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
├── NativeMediaBridge/             # Objective-C MediaRemote helper + Perl adapter
├── Resources/                     # App icons & botanical print texture
├── scripts/
│   ├── build_app.sh               # Release builder & /Applications installer (--universal, --install)
│   └── build_dmg.sh               # Compressed Universal macOS DMG + SHA-256 packager
└── Sources/Vinyl/
    ├── App/                       # App entry point, --test-match & --render-audit runners
    ├── Desktop/                   # Multi-display desktop window layer, occlusion & tonearm interaction
    ├── Models/                    # Observable state, scenes, vinyl pressings, lyric styles & persistence
    ├── Rendering/                 # Procedural 3D SceneKit PBR rooms, vinyl textures & lyric frame renderer
    ├── Services/                  # Media bridge client, artwork enrichment, lyrics pipeline & phonetic aligner
    └── UI/                        # Menu bar controller, resizable settings panel & floating control pill
```
