.pragma library

var cache = {};
var index = null;

function norm(s) {
    return String(s || "").toLowerCase().replace(/ё/g, "е")
        .replace(/\s*[\(\[][^\)\]]*(feat|ft\.|remaster|version|edit|deluxe|radio|live|explicit)[^\)\]]*[\)\]]/g, "")
        .replace(/\s+-\s+.*(remaster|version|edit|deluxe|radio|live).*$/, "")
        .replace(/\s+(feat|ft)\.\s.*$/, "")
        .replace(/[\s'’`".,!?:;\-_()\[\]]+/g, "");
}

function cleanQuery(s) {
    return String(s || "")
        .replace(/\s*[\(\[][^\)\]]*(remaster|deluxe|explicit|version|edit)[^\)\]]*[\)\]]/gi, "")
        .replace(/\s+-\s+.*(remaster|deluxe|version|edit).*$/i, "")
        .trim();
}

function artistMatches(candidateArtists, targetArtist) {
    var a = norm(targetArtist);
    if (!a) return true;
    for (var i = 0; i < candidateArtists.length; i++) {
        var x = norm(candidateArtists[i]);
        if (x && (a.indexOf(x) >= 0 || x.indexOf(a) >= 0)) return true;
    }
    return false;
}

function titleMatches(candidateTitle, targetTitle) {
    var ct = norm(candidateTitle);
    var tt = norm(targetTitle);
    if (!ct || !tt) return false;
    return ct === tt || ct.indexOf(tt) >= 0 || tt.indexOf(ct) >= 0;
}

function buildIndex(jsonl) {
    var map = {};
    String(jsonl).split("\n").forEach(function (row) {
        try {
            var o = JSON.parse(row), meta = {};
            o.metadata.forEach(function (p) { meta[p[0]] = p[1]; });
            (meta.musicName || []).forEach(function (n) {
                var k = norm(n);
                if (!map[k]) map[k] = [];
                map[k].push({ artists: (meta.artists || []).map(norm), file: o.rawLyricFile });
            });
        } catch (e) {}
    });
    return map;
}

// A normalized index key "fuzzily" matches a title when one contains the other;
// guarded by a minimum length so short strings (e.g. "a") don't match everything
function titleKeyMatches(key, title) {
    if (!key || !title) return false;
    if (key === title) return true;
    return key.length > 3 && title.length > 3 && (key.indexOf(title) >= 0 || title.indexOf(key) >= 0);
}

// wave: when the artist is unknown (some MPRIS sources only report a title),
// there is nothing to cross-check against, so accept on title alone instead of
// silently discarding every candidate
function matchArtist(entryArtists, normalizedArtist) {
    if (!normalizedArtist) return true;
    return entryArtists.some(function (x) { return x && (normalizedArtist.indexOf(x) >= 0 || x.indexOf(normalizedArtist) >= 0); });
}

// Newest submissions first; the artist has to match when known, the title alone
// is not enough otherwise. Tries an exact title key first, then - only when the
// artist is known, to keep the fuzzy pool from flooding in with false positives -
// falls back to a fuzzy (substring) title match for variants norm()/cleanQuery()
// didn't fully strip (extra subtitle text, alternate romanization, etc.)
function candidates(map, title, artist) {
    var a = norm(artist);
    var t = norm(title);

    function fromKeys(keys) {
        var out = [];
        keys.forEach(function (k) {
            (map[k] || []).forEach(function (c) {
                if (matchArtist(c.artists, a)) out.push(c);
            });
        });
        return out;
    }

    var pool = fromKeys([t]);
    if (!pool.length && a) {
        pool = fromKeys(Object.keys(map).filter(function (k) { return titleKeyMatches(k, t); }));
    }
    return pool.reverse().map(function (c) { return c.file; })
      .filter(function (f, i, all) { return all.indexOf(f) === i; }).slice(0, 3);
}

function seconds(v) {
    var p = String(v || "").replace(/s$/, "").split(":"), t = 0;
    for (var i = 0; i < p.length; i++) t = t * 60 + Number(p[i]);
    return t;
}

function unescapeXml(s) {
    return s.replace(/&(#x?[0-9a-f]+|amp|lt|gt|quot|apos);/gi, function (m, e) {
        if (e.charAt(0) === "#") return String.fromCodePoint(e.charAt(1) === "x" ? parseInt(e.slice(2), 16) : Number(e.slice(1)));
        return { amp: "&", lt: "<", gt: ">", quot: "\"", apos: "'" }[e.toLowerCase()];
    });
}

function attr(tag, name) {
    var m = tag.match(new RegExp("\\s" + name + "=\"([^\"]*)\""));
    return m ? m[1] : "";
}

// 1. Word-timed TTML (AMLL TTML DB): main vocals, background vocals (x-bg) and a second singer (ttm:agent)
function parseTTML(xml) {
    var lines = [], duration = 0, main = "";
    var re = /<[^>]+>|[^<]+/g, m, line = null, stack = [];
    while ((m = re.exec(xml)) !== null) {
        var t = m[0];
        if (t.charAt(0) !== "<") {
            if (!line) continue;
            var top = stack[stack.length - 1];
            if (top && top.word) top.word.t += unescapeXml(t);
            else {
                var list = stack.some(function (s) { return s.bg; }) ? line.bg : line.words;
                if (/^\s+$/.test(t) && list.length) list[list.length - 1].space = true;
            }
            continue;
        }
        if (/^<body[\s>]/.test(t)) duration = seconds(attr(t, "dur"));
        else if (/^<p[\s>]/.test(t)) {
            var agent = attr(t, "ttm:agent");
            if (!main) main = agent;
            line = { begin: seconds(attr(t, "begin")), end: seconds(attr(t, "end")), words: [], bg: [], opposite: agent !== main };
            stack = [];
        } else if (t === "</p>") {
            if (line && line.words.length) lines.push(line);
            line = null;
        } else if (line && /^<span[\s>]/.test(t)) {
            var role = attr(t, "ttm:role"), frame = {};
            var skip = role === "x-translation" || role === "x-roman" || stack.some(function (s) { return s.skip; });
            if (skip) frame.skip = true;
            else if (role === "x-bg") frame.bg = true;
            else if (attr(t, "begin")) frame.word = { b: seconds(attr(t, "begin")), e: seconds(attr(t, "end")), t: "", space: false };
            if (/\/>$/.test(t)) continue;
            stack.push(frame);
        } else if (line && t === "</span>") {
            var f = stack.pop();
            if (f && f.word) {
                var w = f.word, inBg = stack.some(function (s) { return s.bg; });
                if (/\s$/.test(w.t)) w.space = true;
                w.t = w.t.trim();
                if (inBg) w.t = w.t.replace(/[()（）]/g, "");
                if (w.t) (inBg ? line.bg : line.words).push(w);
            }
        }
    }
    return { lines: lines, duration: duration, estimated: false };
}

// 2. LyricsPlus / KPoe JSON API (Apple Music / Musixmatch / LyricsPlus / Spotify syllable & word timing)
function parseLyricsPlus(json) {
    if (!json || !Array.isArray(json.lyrics) || !json.lyrics.length) return null;
    var hasSyllables = json.lyrics.some(function (l) { return Array.isArray(l.syllabus) && l.syllabus.length > 0; });
    if (json.type !== "Word" && !hasSyllables) return null;

    var lines = [], main = "", maxEnd = 0;
    for (var i = 0; i < json.lyrics.length; i++) {
        var item = json.lyrics[i];
        var syls = Array.isArray(item.syllabus) ? item.syllabus : [];
        if (!syls.length) continue;

        var singer = (item.element && item.element.singer) ? String(item.element.singer) : "";
        if (!main && singer && singer !== "v1000") main = singer;
        var opposite = Boolean(main && singer && singer !== main && singer !== "v1000");

        var words = [], bg = [];
        for (var j = 0; j < syls.length; j++) {
            var s = syls[j];
            var raw = String(s.text || "");
            var leading = /^\s/.test(raw);
            var trailing = /\s$/.test(raw);
            var clean = raw.trim();
            var isBg = s.isBackground === true;
            if (isBg) clean = clean.replace(/^[()（）]+|[()（）]+$/g, "").trim();
            var target = isBg ? bg : words;
            if (leading && target.length) target[target.length - 1].space = true;
            if (!clean) {
                if (target.length) target[target.length - 1].space = true;
                continue;
            }
            var b = Number(s.time) / 1000;
            var d = Number(s.duration) / 1000;
            var nextSyl = syls[j + 1];
            var e = d > 0 ? (b + d) : (nextSyl ? Number(nextSyl.time) / 1000 : b + 0.25);
            if (e < b + 0.02) e = b + 0.02;
            target.push({ b: b, e: e, t: clean, space: trailing });
        }

        if (!words.length && bg.length) {
            words = bg;
            bg = [];
        }
        if (!words.length) continue;

        var lineBegin = Number(item.time) / 1000;
        var lineDur = Number(item.duration) / 1000;
        var lineEnd = lineDur > 0 ? (lineBegin + lineDur) : words[words.length - 1].e;
        if (words[0].b < lineBegin || isNaN(lineBegin)) lineBegin = words[0].b;
        if (words[words.length - 1].e > lineEnd || isNaN(lineEnd)) lineEnd = words[words.length - 1].e;
        if (lineEnd > maxEnd) maxEnd = lineEnd;

        lines.push({ begin: lineBegin, end: lineEnd, words: words, bg: bg, opposite: opposite });
    }
    if (!lines.length) return null;

    // Fix truncated final syllable/word durations (some providers emit 20-40ms on the last word)
    for (var li = 0; li < lines.length; li++) {
        var ln = lines[li];
        var lastW = ln.words[ln.words.length - 1];
        if (lastW && (lastW.e - lastW.b) < 0.08) {
            var nextBegin = (li + 1 < lines.length) ? lines[li + 1].begin : (lastW.b + 1.2);
            var minDur = Math.max(0.20, Math.min(0.65, lastW.t.length * 0.065));
            var safeEnd = Math.min(nextBegin - 0.04, lastW.b + minDur);
            if (safeEnd > lastW.e) {
                lastW.e = safeEnd;
                if (safeEnd > ln.end) ln.end = safeEnd;
                if (safeEnd > maxEnd) maxEnd = safeEnd;
            }
        }
    }

    var rawSource = (json.metadata && json.metadata.source) ? String(json.metadata.source).toLowerCase() : "";
    var label = "LyricsPlus · Word";
    if (rawSource.indexOf("apple") >= 0) label = "Apple · Word";
    else if (rawSource.indexOf("musixmatch") >= 0) label = "Musixmatch · Word";
    else if (rawSource.indexOf("spotify") >= 0) label = "Spotify · Word";

    return { lines: lines, duration: maxEnd, estimated: false, label: label };
}

function unquoteYaml(val) {
    var s = String(val || "").trim();
    if (s.length >= 2 && s.charAt(0) === "\"" && s.charAt(s.length - 1) === "\"") {
        try { return JSON.parse(s); } catch (e) { return s.slice(1, -1); }
    }
    if (s.length >= 2 && s.charAt(0) === "'" && s.charAt(s.length - 1) === "'") {
        return s.slice(1, -1).replace(/''/g, "'");
    }
    return s;
}

// 3. LRCLIB YAML lyricsfile (`hasWordSync: true`)
function parseLrclibYaml(yamlText) {
    if (!yamlText || String(yamlText).indexOf("words:") < 0) return null;
    var rows = String(yamlText).split("\n");
    var lines = [], curLine = null, curWord = null, inLines = false, inWords = false;
    var duration = 0;

    function flushWord() {
        if (!curWord || !curLine) { curWord = null; return; }
        var raw = curWord.raw;
        var leading = /^\s/.test(raw);
        var trailing = /\s$/.test(raw);
        var clean = raw.trim();
        if (leading && curLine.words.length) curLine.words[curLine.words.length - 1].space = true;
        if (clean) {
            var b = curWord.start / 1000;
            var hasEnd = curWord.end > curWord.start;
            var e = hasEnd ? curWord.end / 1000 : -1;
            curLine.words.push({ b: b, e: e, t: clean, space: trailing, _hasEnd: hasEnd });
        } else if (curLine.words.length) {
            curLine.words[curLine.words.length - 1].space = true;
        }
        curWord = null;
    }

    function flushLine() {
        flushWord();
        if (curLine && curLine.words.length) {
            var ws = curLine.words;
            var b = curLine.start >= 0 ? curLine.start / 1000 : ws[0].b;
            var lineEnd = curLine.end > curLine.start ? curLine.end / 1000 : 0;

            // LRCLIB YAML words usually have only start_ms (no end_ms).
            // Derive each word's real duration from the next word's start_ms or line end_ms.
            for (var wi = 0; wi < ws.length; wi++) {
                var w = ws[wi];
                if (!w._hasEnd || w.e <= w.b) {
                    if (wi + 1 < ws.length && ws[wi + 1].b > w.b) {
                        var gap = ws[wi + 1].b - w.b;
                        w.e = w.b + Math.max(0.06, Math.min(gap, 2.5));
                    } else if (lineEnd > w.b + 0.06) {
                        w.e = Math.min(lineEnd, w.b + 2.5);
                    } else {
                        w.e = w.b + Math.max(0.35, Math.min(1.5, w.t.length * 0.11));
                    }
                }
                delete w._hasEnd;
            }

            var e = lineEnd > b ? lineEnd : ws[ws.length - 1].e;
            if (ws[ws.length - 1].e > e) e = ws[ws.length - 1].e;
            lines.push({ begin: b, end: e, words: ws, bg: [], opposite: false });
        }
        curLine = null;
        inWords = false;
    }

    for (var i = 0; i < rows.length; i++) {
        var row = rows[i];
        var mDur = row.match(/^\s+duration_ms:\s*(\d+)/);
        if (mDur && !inLines) { duration = Number(mDur[1]) / 1000; continue; }
        if (/^lines:\s*$/.test(row)) { inLines = true; continue; }
        if (!inLines) continue;

        var mLine = row.match(/^- text:\s*(.*)$/);
        if (mLine) {
            flushLine();
            curLine = { start: -1, end: -1, words: [] };
            continue;
        }
        if (!curLine) continue;

        if (/^  words:\s*$/.test(row)) { inWords = true; continue; }

        if (!inWords) {
            var mLS = row.match(/^  start_ms:\s*(\d+)/);
            if (mLS) { curLine.start = Number(mLS[1]); continue; }
            var mLE = row.match(/^  end_ms:\s*(\d+)/);
            if (mLE) { curLine.end = Number(mLE[1]); continue; }
        } else {
            var mWT = row.match(/^  - text:\s*(.*)$/);
            if (mWT) {
                flushWord();
                curWord = { raw: unquoteYaml(mWT[1]), start: 0, end: 0 };
                continue;
            }
            if (curWord) {
                var mWS = row.match(/^    start_ms:\s*(\d+)/);
                if (mWS) { curWord.start = Number(mWS[1]); continue; }
                var mWE = row.match(/^    end_ms:\s*(\d+)/);
                if (mWE) { curWord.end = Number(mWE[1]); continue; }
            }
        }
    }
    flushLine();

    if (!lines.length) return null;
    // Clamp any estimated final word end so it never bleeds past the next line's start
    for (var li = 0; li < lines.length - 1; li++) {
        var ln = lines[li];
        var nextB = lines[li + 1].begin;
        var lastW = ln.words[ln.words.length - 1];
        if (lastW && nextB > lastW.b + 0.06 && lastW.e > nextB) {
            lastW.e = nextB;
            if (ln.end > nextB) ln.end = nextB;
        }
    }
    return { lines: lines, duration: duration, estimated: false, label: "LRCLIB · Word" };
}

// 4. NetEase Cloud Music YRC: `[lineStart,lineDur](wordStart,wordDur,0)text...`
function parseYRC(yrcText) {
    if (!yrcText) return null;
    var rows = String(yrcText).split("\n");
    var lines = [], maxEnd = 0;
    var tokenRe = /\((\d+),(\d+),\d+\)([^(]*)/g;

    for (var i = 0; i < rows.length; i++) {
        var row = rows[i].trim();
        if (!row || row.charAt(0) !== "[") continue;
        var m = row.match(/^\[(\d+),(\d+)\](.*)$/);
        if (!m) continue;

        var lineBegin = Number(m[1]) / 1000;
        var lineEnd = (Number(m[1]) + Number(m[2])) / 1000;
        var body = m[3];
        var words = [], tm;
        tokenRe.lastIndex = 0;

        while ((tm = tokenRe.exec(body)) !== null) {
            var b = Number(tm[1]) / 1000;
            var d = Number(tm[2]) / 1000;
            var raw = tm[3];
            var leading = /^\s/.test(raw);
            var trailing = /\s$/.test(raw);
            var clean = raw.trim();
            if (leading && words.length) words[words.length - 1].space = true;
            if (!clean) {
                if (words.length) words[words.length - 1].space = true;
                continue;
            }
            var e = d > 0 ? (b + d) : (b + 0.15);
            words.push({ b: b, e: e, t: clean, space: trailing });
        }

        if (!words.length) continue;
        if (words[words.length - 1].e > lineEnd) lineEnd = words[words.length - 1].e;
        if (lineEnd > maxEnd) maxEnd = lineEnd;
        lines.push({ begin: lineBegin, end: lineEnd, words: words, bg: [], opposite: false });
    }

    if (!lines.length) return null;
    return { lines: lines, duration: maxEnd, estimated: false, label: "NetEase · YRC" };
}

// Output of `serpantinum-core lyrics find`, or lines parsed from LRC
function fromLines(list) {
    var lines = [], estimated = false;
    for (var i = 0; i < list.length; i++) {
        var src = list[i], text = String(src.text || "").trim();
        var next = i + 1 < list.length ? list[i + 1].time : src.time + 5;
        var words = [];
        if (src.words && src.words.length) {
            var spaced = src.words.some(function (w) { return /^\s|\s$/.test(w.text); });
            words = src.words.map(function (w, j) {
                var nw = src.words[j + 1];
                var e = w.endTime > w.time ? w.endTime : (nw ? nw.time : Math.min(next, w.time + 0.8));
                var cjk = /[\u3040-\u9fff\uac00-\ud7af]/.test(w.text);
                return { b: w.time, e: e, t: w.text.trim(), space: spaced ? /\s$/.test(w.text) || !!(nw && /^\s/.test(nw.text)) : !cjk };
            }).filter(function (w) { return w.t; });
        } else if (text) {
            estimated = true;
            lines.push({
                begin: src.time,
                end: next,
                text: text,
                lineOnly: true,
                words: [{ b: src.time, e: next, t: text, space: false, est: true }],
                bg: [],
                opposite: false
            });
            continue;
        }
        if (words.length) lines.push({ begin: src.time, end: words[words.length - 1].e, words: words, bg: [], opposite: false, lineOnly: false });
    }
    return { lines: lines, duration: 0, estimated: estimated };
}

function parseLRC(text) {
    var out = [];
    String(text || "").split("\n").forEach(function (row) {
        var m = row.match(/^\[(\d+):(\d+(?:\.\d+)?)\](.*)$/);
        if (m) out.push({ time: Number(m[1]) * 60 + Number(m[2]), text: m[3] });
    });
    return out;
}

// Syllables of one word stay together, so a line never wraps in the middle of it
function group(words) {
    var out = [], open = null;
    words.forEach(function (w) {
        var cjk = /[\u3040-\u9fff\uac00-\ud7af]/.test(w.t);
        if (open && !cjk) {
            open.parts.push(w);
            open.t += w.t;
            open.e = w.e;
            open.space = w.space;
        } else {
            open = { b: w.b, e: w.e, t: w.t, space: w.space, est: !!w.est, parts: [w] };
            out.push(open);
        }
        if (w.space || cjk) open = null;
    });
    return out;
}

function withInterludes(lines) {
    var out = [], last = 0;
    lines.forEach(function (l) {
        if (l.begin - last > 5) out.push({ begin: last, end: l.begin - 0.3, words: [], bg: [], opposite: false, lineOnly: false });
        out.push({
            begin: l.begin,
            end: l.end,
            text: l.text || "",
            lineOnly: Boolean(l.lineOnly),
            words: l.lineOnly ? l.words : group(l.words),
            bg: l.lineOnly ? [] : group(l.bg),
            opposite: l.opposite
        });
        last = Math.max(last, l.end);
    });
    return out;
}
