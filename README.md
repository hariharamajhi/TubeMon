<p align="center">
  <img src="tools/tubemon-logo.png" alt="TubeMon Logo" width="180" />
</p>

# TubeMon v1.0

**TubeMon** is a modern, all-in-one Windows desktop media studio built with PowerShell 5.1 & WPF — powered by **yt-dlp** and **FFmpeg / FFprobe**.

Download videos, audio, thumbnails, avatars, subtitles, and lyrics from **1,700+ sites**, plus trim, merge, convert, compress, mux multi-audio/subtitles with per-track sync, extract embedded subtitles, and edit audio tags & cover art — all from one sleek glassmorphic desktop app.

---

## Features

### 1. Studio (Downloader)
- Supports **1,700+ websites** via `yt-dlp` (YouTube, Bilibili, TikTok, Instagram, X/Twitter, Vimeo, Reddit, Twitch, and more).
- Clean Video / Audio mode switching with smart quality & bitrate controls.
- Tabbed **Audio**, **Subtitles**, and **Lyrics** panels (supports word-by-word `.lrc` & plain `.txt`, separate or embedded).
- Standalone **Quick Download** buttons for **Thumbnail**, **Channel Avatar**, and **Subtitles**.
- **Quick Trim** (`00:00:00`) + full **Pause / Resume / Retry** support.
- Auto-numbered filenames (`file (1).mp4`) so repeated downloads never overwrite earlier files.
- 5 switchable themes: *Midnight · Violet*, *Clean · Light*, *Ocean · Blue*, *Forest · Emerald*, *Sunset · Rose*.

### 2. Video Studio
Shared **Local Video File** card across 5 focused tabs:
- **Trim & Merge** — On-demand video preview (fast H.264 remux/preview for MKV/HEVC/VP9/AV1), multi-clip timeline trim & merge.
- **Convert & Compress** — MP4, MKV, WebM, MOV, AVI with CRF presets, resolution scaling, and a two-way synced custom bitrate slider.
- **Convert to Audio** — Extract audio to MP3, M4A, FLAC, WAV, OPUS, AAC, or OGG with dedicated bitrate presets (64–320 kbps).
- **Add Audio** — Lists existing embedded audio tracks + attach multiple external audio files with readable language dropdowns, per-track **−100 / +100 ms sync**, and remove (`×`) buttons.
- **Subtitles** — Extract selected embedded subtitles (`Original`, `SRT`, `ASS`, `VTT`, `SSA`) AND add/sync multiple external subtitle files alongside existing tracks.
- Smart **`Download & Save`** combines all active Video Studio edits into a single lossless mux pass.

### 3. Audio Studio
- **Auto Tags & Cover** — Reads existing tags via `ffprobe`, auto-fetches metadata & official cover art (iTunes / Cover Art Archive), embeds optional lyrics, and updates the audio file cleanly.
- **Trim & Merge** — Smooth local audio player with multi-clip trimming & separate export.

### 4. History & Settings
- **History** — Persistent download history (`All`, `Completed`, `Paused`, `Failed`) stored at `%LOCALAPPDATA%\TubeMon\history.json`.
- **Settings** — Manage Default Download Folder and check/update **yt-dlp** and **FFmpeg & FFprobe** directly from the app with live download progress and automatic `.old` file cleanup.

---

## Organized Output Structure

Everything saves neatly into subfolders under your selected **Default Download Folder**:

```text
<Default Save Location>\
├── Videos\
├── Audio\
├── Thumbnails\
├── Avatars\
├── Subtitles\
├── Converted\
│   ├── Videos\
│   └── Audio\
├── Trimmed\
│   ├── Videos\
│   └── Audio\
└── Muxed\
    └── Videos\
```

---

## Installation & Usage

> **Note:** `.exe` binaries (`yt-dlp.exe`, `ffmpeg.exe`, `ffprobe.exe`, `TubeMon.exe`) are excluded from Git. Download packaged binaries from **GitHub Releases** (or place them next to `Start TubeMon.bat`).

1. Download the release package from **GitHub Releases** (or clone this repo and place `yt-dlp.exe`, `ffmpeg.exe`, and `ffprobe.exe` in the app root folder).
2. Launch **`TubeMon.exe`** (or **`Start TubeMon.bat`**).
3. If `yt-dlp.exe` or `ffmpeg.exe` is missing, open **Settings → Check & Update** inside TubeMon to fetch the latest builds automatically.

### Requirements
- Windows 10 / 11
- Windows PowerShell 5.1 (built-in)
- `yt-dlp.exe`, `ffmpeg.exe`, and `ffprobe.exe` (included in Releases, not in Git)
- Optional: Node.js or Deno (auto-detected for YouTube JS signature support)
