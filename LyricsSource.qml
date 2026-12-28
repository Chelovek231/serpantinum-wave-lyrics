import QtQuick
import "lyrics.js" as L

// Multi-source syllable/word-synced lyrics fetcher:
// 1. LyricsPlus / KPoe (Apple Music, Musixmatch Word, LyricsPlus, Spotify)
// 2. AMLL TTML DB (curated syllable-timed TTML with backing vocals & duets)
// 3. LRCLIB Word-Sync (YAML lyricsfile with per-word start_ms / end_ms)
// 4. NetEase Cloud Music YRC (word/syllable karaoke timing)
QtObject {
    id: src

    property var plugin: null
    property var sources: []
    property int selectedIndex: 0
    property bool userPickedSource: false
    property bool loading: false
    property int pending: 0
    property int request: 0

    readonly property var activeSource: (selectedIndex >= 0 && selectedIndex < sources.length) ? sources[selectedIndex] : null
    readonly property var lines: activeSource ? activeSource.lines : []
    readonly property bool estimated: activeSource ? Boolean(activeSource.estimated) : false
    readonly property string provider: activeSource ? activeSource.label : ""

    readonly property string amllDb: "https://raw.githubusercontent.com/amll-dev/amll-ttml-db/main/"
    readonly property string kpoeBase: "https://lyricsplus.binimum.org/v2/lyrics/get"
    readonly property string lrclibBase: "https://lrclib.net/api/"
    readonly property string neteaseBase: "https://music.163.com/api/"

    function nextSource(hasShellFallback) {
        let total = sources.length + (hasShellFallback ? 1 : 0);
        if (total <= 1) return;
        userPickedSource = true;
        selectedIndex = (selectedIndex + 1) % total;
    }

    function selectShellFallback() {
        userPickedSource = true;
        selectedIndex = sources.length;
    }

    function _validDuration(result, length, title) {
        if (!length || length <= 0 || !result || !result.duration || result.duration <= 0) return true;
        const speedMod = /\b(slowed|sped\s*up|speed\s*up|nightcore)\b/i.test(String(title || ""));
        if (speedMod) {
            return Math.abs(result.duration - length) <= 10;
        }
        return result.duration < length + 10 && result.duration > length - 28;
    }

    function load(title, artist, album, length) {
        const id = ++request;
        sources = [];
        selectedIndex = 0;
        userPickedSource = false;
        loading = false;
        pending = 0;

        if (!plugin || !title) return;
        if (plugin.permissions && !plugin.permissions.has("network")) return;

        const cleanTitle = L.cleanQuery(title);
        const cleanArtist = String(artist || "").trim();
        const key = L.norm(cleanArtist) + "\n" + L.norm(cleanTitle) + "\n" + Math.round(length || 0);

        if (L.cache[key]) {
            sources = L.cache[key];
            selectedIndex = 0;
            return;
        }

        const stale = () => !src || id !== src.request;
        const collected = {};
        const order = ["lyricsplus", "amll", "lrclib", "netease"];

        function rebuildSources() {
            const list = [];
            for (let i = 0; i < order.length; i++) {
                const k = order[i];
                if (collected[k]) list.push(collected[k]);
            }
            const prevActiveId = (selectedIndex >= 0 && selectedIndex < sources.length) ? sources[selectedIndex].id : "";
            sources = list;
            if (list.length === 0) {
                selectedIndex = 0;
            } else if (userPickedSource && prevActiveId) {
                const foundIdx = list.findIndex(s => s.id === prevActiveId);
                if (foundIdx >= 0) selectedIndex = foundIdx;
            } else if (prevActiveId) {
                // Keep currently shown source if already rendering, to avoid mid-line jump
                const keepIdx = list.findIndex(s => s.id === prevActiveId);
                selectedIndex = keepIdx >= 0 ? keepIdx : 0;
            } else {
                selectedIndex = 0;
            }
        }

        function finishOne(sourceId, result, fallbackLabel) {
            if (stale()) return;
            if (result && result.lines && result.lines.length > 0 && _validDuration(result, length, title)) {
                collected[sourceId] = {
                    id: sourceId,
                    label: result.label || fallbackLabel,
                    lines: L.withInterludes(result.lines),
                    estimated: Boolean(result.estimated)
                };
                rebuildSources();
            }
            pending = Math.max(0, pending - 1);
            if (pending === 0) {
                loading = false;
                if (sources.length > 0) L.cache[key] = sources;
                if (plugin) {
                    const labels = sources.map(s => s.label).join(", ");
                    plugin.log.info("Loaded \"" + cleanArtist + " - " + cleanTitle + "\" (" + Math.round(length || 0) + "s): " + (labels || "none -> fallback LRC"));
                }
            }
        }

        loading = true;
        pending = 4;

        // --- 1. LyricsPlus / KPoe (Apple Music, Musixmatch Word, LyricsPlus, Spotify) ---
        const buildKpoeUrl = withAlbum => {
            let u = kpoeBase
                + "?title=" + encodeURIComponent(cleanTitle)
                + "&artist=" + encodeURIComponent(cleanArtist)
                + "&source=apple,lyricsplus,musixmatch-word,musixmatch,spotify";
            if (withAlbum && album) u += "&album=" + encodeURIComponent(String(album));
            if (length > 0) u += "&duration=" + Math.round(length);
            return u;
        };

        const fetchKpoe = withAlbum => {
            if (!plugin.fetch(buildKpoeUrl(withAlbum), { "timeout": 8000 }, (status, text, json) => {
                if (stale()) return;
                const parsed = (status === 200 && json) ? L.parseLyricsPlus(json) : null;
                if (parsed) {
                    finishOne("lyricsplus", parsed, "LyricsPlus · Word");
                } else if (withAlbum && album) {
                    fetchKpoe(false);
                } else {
                    finishOne("lyricsplus", null, "");
                }
            })) {
                finishOne("lyricsplus", null, "");
            }
        };
        fetchKpoe(Boolean(album));

        // --- 2. AMLL TTML DB (GitHub) ---
        const tryTtml = files => {
            if (stale()) return;
            if (!files || !files.length) { finishOne("amll", null, ""); return; }
            if (!plugin.fetch(amllDb + "raw-lyrics/" + encodeURIComponent(files[0]), { "timeout": 8000 }, (status, text) => {
                if (stale()) return;
                const r = status === 200 ? L.parseTTML(text) : null;
                if (r && r.lines.length && _validDuration(r, length, title)) {
                    r.label = "AMLL · Syllable";
                    finishOne("amll", r, "AMLL · Syllable");
                } else {
                    tryTtml(files.slice(1));
                }
            })) {
                finishOne("amll", null, "");
            }
        };

        if (L.index) {
            tryTtml(L.candidates(L.index, cleanTitle, cleanArtist));
        } else {
            if (!plugin.fetch(amllDb + "metadata/raw-lyrics-index.jsonl", { "timeout": 10000 }, (status, text) => {
                if (status === 200 && text) L.index = L.buildIndex(text);
                if (stale()) return;
                if (L.index) tryTtml(L.candidates(L.index, cleanTitle, cleanArtist));
                else finishOne("amll", null, "");
            })) {
                finishOne("amll", null, "");
            }
        }

        // --- 3. LRCLIB Word-Sync (YAML lyricsfile) ---
        const tryLrclibSearch = () => {
            if (stale()) return;
            let searchUrl = lrclibBase + "search?track_name=" + encodeURIComponent(cleanTitle);
            if (cleanArtist) searchUrl += "&artist_name=" + encodeURIComponent(cleanArtist);
            if (!plugin.fetch(searchUrl, { "timeout": 8000 }, (status, text, json) => {
                if (stale()) return;
                let parsed = null;
                if (status === 200 && Array.isArray(json)) {
                    let best = null, bestDiff = 9999;
                    for (let i = 0; i < json.length; i++) {
                        const item = json[i];
                        if (!item || !item.hasWordSync || !item.lyricsfile) continue;
                        if (!L.titleMatches(item.trackName || item.name, cleanTitle)) continue;
                        if (cleanArtist && !L.artistMatches([item.artistName], cleanArtist)) continue;
                        const diff = length > 0 && item.duration ? Math.abs(Number(item.duration) - length) : 0;
                        if (length > 0 && diff > 15) continue;
                        if (diff < bestDiff) { bestDiff = diff; best = item; }
                    }
                    if (best) parsed = L.parseLrclibYaml(best.lyricsfile);
                }
                finishOne("lrclib", parsed, "LRCLIB · Word");
            })) {
                finishOne("lrclib", null, "");
            }
        };

        let lrclibUrl = lrclibBase + "get?track_name=" + encodeURIComponent(cleanTitle)
            + "&artist_name=" + encodeURIComponent(cleanArtist);
        if (length > 0) lrclibUrl += "&duration=" + Math.round(length);

        if (!plugin.fetch(lrclibUrl, { "timeout": 7000 }, (status, text, json) => {
            if (stale()) return;
            if (status === 200 && json && json.hasWordSync && json.lyricsfile) {
                const parsed = L.parseLrclibYaml(json.lyricsfile);
                if (parsed) { finishOne("lrclib", parsed, "LRCLIB · Word"); return; }
            }
            tryLrclibSearch();
        })) {
            finishOne("lrclib", null, "");
        }

        // --- 4. NetEase Cloud Music YRC ---
        const neQuery = cleanArtist ? (cleanTitle + " " + cleanArtist) : cleanTitle;
        const neSearchUrl = neteaseBase + "cloudsearch/pc?s=" + encodeURIComponent(neQuery) + "&type=1&limit=6";
        const neHeaders = { "User-Agent": "Mozilla/5.0" };

        const tryNeteaseSong = songIds => {
            if (stale()) return;
            if (!songIds.length) { finishOne("netease", null, ""); return; }
            const lyricUrl = neteaseBase + "song/lyric/v1?id=" + songIds[0] + "&cp=false&tv=0&lv=0&rv=0&kv=0&yv=1&ytv=0&yrv=0";
            if (!plugin.fetch(lyricUrl, { "timeout": 7000, "headers": neHeaders }, (status, text, json) => {
                if (stale()) return;
                const yrc = (status === 200 && json && json.yrc && json.yrc.lyric) ? L.parseYRC(json.yrc.lyric) : null;
                if (yrc && yrc.lines.length) {
                    finishOne("netease", yrc, "NetEase · YRC");
                } else {
                    tryNeteaseSong(songIds.slice(1));
                }
            })) {
                finishOne("netease", null, "");
            }
        };

        if (!plugin.fetch(neSearchUrl, { "timeout": 7000, "headers": neHeaders }, (status, text, json) => {
            if (stale()) return;
            const songs = (status === 200 && json && json.result && Array.isArray(json.result.songs)) ? json.result.songs : [];
            const matched = [];
            for (let i = 0; i < songs.length; i++) {
                const song = songs[i];
                if (!song || !song.id) continue;
                const artists = Array.isArray(song.ar) ? song.ar.map(a => a && a.name ? a.name : "") : [];
                if (!L.titleMatches(song.name, cleanTitle)) continue;
                if (cleanArtist && !L.artistMatches(artists, cleanArtist)) continue;
                const durSec = song.dt ? Number(song.dt) / 1000 : 0;
                const diff = (length > 0 && durSec > 0) ? Math.abs(durSec - length) : 0;
                if (length > 0 && durSec > 0 && diff > 15) continue;
                matched.push({ id: song.id, diff: diff });
            }
            matched.sort((a, b) => a.diff - b.diff);
            tryNeteaseSong(matched.slice(0, 3).map(m => m.id));
        })) {
            finishOne("netease", null, "");
        }
    }
}
