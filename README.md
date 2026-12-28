# Wave Lyrics — Serpantinum Plugin

Native music popup integration for [Serpantinum](https://serpantinum.dev) (>= 2.8.0) with smooth letter-by-letter and word-synced karaoke lyrics.

![Preview](preview.png)

## Features

- **Native built-in music replacement**: swaps Serpantinum's `"music"` surface inside the master window (`WindowRegistry.SURFACES["music"]`) for instant, zero-latency opening and native morphing animations. Can be toggled off in **Settings → Plugins** to use the standalone bar module and popup instead.
- **4 live word/syllable-synced lyrics sources** (queried in parallel, no API keys required):
  1. **LyricsPlus / KPoe** (`lyricsplus.binimum.org`) — Apple Music, Musixmatch Word, LyricsPlus, Spotify
  2. **AMLL TTML DB** (`raw.githubusercontent.com/amll-dev/amll-ttml-db`) — curated syllable-timed TTML with backing vocals and duet alignment
  3. **LRCLIB Word-Sync** (`lrclib.net`) — YAML `lyricsfile` word timings
  4. **NetEase Cloud Music YRC** (`music.163.com`) — karaoke syllable/word timing
  - Falls back cleanly to Serpantinum's built-in `Lyrics` service and local `.lrc` files. Line-only LRC tracks render honestly line-by-line without fake word animation.
- **Smooth word & letter choreography**:
  - Progressive left-to-right color sweep across each word's exact timing; already-sung lyrics stay highlighted in the theme accent color.
  - Gentle synchronized word lift and subtle horizontal stretch peaking at the word's midpoint, plus a restrained letter-by-letter ripple wave.
  - Stock Serpantinum line-switching scroll, wheel/drag browsing, click-to-seek, and right-click return to current line.
- **Compact bottom-right HUD**: hover to adjust lyrics offset (`−100ms` / reset / `+100ms`) or cycle between available lyrics sources with one click.
- **Optimized for low CPU and instant switching**: viewport-virtualized lines, lazy per-letter mounting only for active words, and zero frame-tick overhead on off-screen lines or inactive tabs.

## Installation

Install from the Serpantinum Plugin Marketplace:

```bash
serpantinum plugin install chelovek231.wave-lyrics
```

Or link a local clone for development:

```bash
serpantinum plugin validate .
serpantinum plugin link .
```

## Permissions

- **`media`** — reads the active MPRIS player's track title, artist, album, duration, playback state, and position, and supports play/pause and click-to-seek.
- **`network`** — fetches word- and syllable-synced lyrics from `lyricsplus.binimum.org`, `raw.githubusercontent.com/amll-dev/amll-ttml-db`, `lrclib.net`, and `music.163.com`.

## Compatibility & License

- Requires **Serpantinum >= 2.8.0** (API v1).
- Licensed under **AGPL-3.0-or-later** (matching Serpantinum's `MusicPopup.qml`).
