# Wave Lyrics — Serpantinum Plugin

Native music popup integration for [Serpantinum](https://serpantinum.dev) (`>= 2.8.0`) featuring Spicy Lyrics spring choreography, progressive word-by-word karaoke sweep, edge-fade masking, inactive-line blur, and multi-provider synced lyrics.

![Preview](preview.png)

## Features

- **Native built-in music replacement**: swaps Serpantinum's `"music"` surface inside the master window (`WindowRegistry.SURFACES["music"]`) for instant opening and native morphing animations. Can be toggled off in **Settings → Plugins** to use the standalone bar module and popup instead.
- **8 online synced lyrics providers** (queried in parallel with composite metadata + timing coverage scoring and an optional preferred-provider setting, no API keys required):
  1. **Qobuzify** (`api.qobuzify.app`) — syllable-timed lyrics
  2. **LyricsPlus** (`lyricsplus.binimum.org`) — word-synced (Apple Music / Musixmatch Word / LyricsPlus) and line-synced (Spotify / Musixmatch)
  3. **AMLL** (`api.amll.dev`) — syllable/word-timed TTML with backing vocals and duet alignment
  4. **NetEase Cloud Music** (`music.163.com`) — YRC / KRC / LRC karaoke timing
  5. **lrc.red** (`lrc.red`) — word-timed TTML
  6. **LRCLIB** (`lrclib.net`) — YAML `lyricsfile` word-sync, synced LRC, and plain lyrics
  7. **QQ Music** (`c.y.qq.com`, `u.y.qq.com`) — line-synced LRC catalog
  8. **KuWo** (`search.kuwo.cn`, `m.kuwo.cn`) — line-synced lyrics
- **Local lyrics picker**: load local `.lrc`, `.txt`, `.yrc`, `.ttml`, and `.xml` files directly from the player (`lyrics_ttml.py` parses namespace-aware local TTML files).
- **Spring-driven word choreography**:
  - Natural cubic-spline curves and underdamped spring integration (adapted from [Spicy Lyrics](https://github.com/Spikerko/spicy-lyrics), AGPL-3.0-or-later) for smooth word lift and scale.
  - Exact glyph-level layout via `TextEdit.positionToRectangle`, smooth clipped accent fill, animated intro interlude dots, gradient edge fade, and optional distance-based blur on inactive lines.
  - Clean line-by-line accent highlighting for line-synced LRC tracks and static view for unsynced lyrics.
  - Click-to-seek, wheel/drag scrolling with automatic return, and right-click instant return to the current line.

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

- **`media`** — reads the active MPRIS player's metadata, playback state, rate, and position, and supports play/pause and click-to-seek.
- **`network`** — fetches synced lyrics from `api.qobuzify.app`, `lyricsplus.binimum.org`, `api.amll.dev`, `music.163.com`, `lrc.red`, `lrclib.net`, `c.y.qq.com`, `u.y.qq.com`, `search.kuwo.cn`, and `m.kuwo.cn`.
- **`exec`** — runs the bundled `lyrics_ttml.py` Python helper when the user selects a local `.ttml` / `.xml` lyrics file via the file picker.

## Attribution & License

- Requires **Serpantinum >= 2.8.0** (API v1).
- Animation control points and spring parameters in `LyricsMotion.js` are adapted from [Spicy Lyrics](https://github.com/Spikerko/spicy-lyrics) by Spikerko and contributors (AGPL-3.0-or-later).
- `SpicyMusicPopup.qml` is adapted from Serpantinum's `media/MusicPopup.qml` (AGPL-3.0-or-later).
- Licensed under **AGPL-3.0-or-later**.
