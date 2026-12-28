.pragma library

// Times are seconds throughout this module. Whitespace belongs to the source,
// including boundaries between timed syllables of the same word.
function finite(value) { return typeof value === "number" && isFinite(value); }
function stamp(value) {
    var m = String(value).match(/^(?:(\d+):)?(\d{1,2}):(\d{1,2}(?:\.\d+)?)$/);
    if (!m || Number(m[3]) >= 60 || Number(m[2]) >= 60) return NaN;
    return Number(m[1] || 0) * 3600 + Number(m[2]) * 60 + Number(m[3]);
}

function normalize(input, duration) {
    if (!Array.isArray(input)) return [];
    var lines = [];
    for (var i = 0; i < input.length; ++i) {
        var src = input[i];
        if (!src || typeof src.text !== "string" || (!src.static && !finite(src.time))) continue;
        var words = [];
        var rawWords = Array.isArray(src.words) ? src.words : [];
        for (var j = 0; j < rawWords.length; ++j) {
            var w = rawWords[j];
            if (!w || typeof w.text !== "string" || !finite(w.time) || !finite(w.endTime) || w.endTime < w.time) continue;
            var word = {text: w.text, time: Math.max(0, w.time), endTime: Math.max(0, w.endTime)};
            if (Array.isArray(w.letters)) {
                var letters = [];
                for (var k = 0; k < w.letters.length; ++k) {
                    var letter = w.letters[k];
                    if (!letter || typeof letter.text !== "string" || !finite(letter.time) || !finite(letter.endTime)) continue;
                    letters.push({text: letter.text, time: Math.max(0, letter.time), endTime: Math.max(0, letter.endTime)});
                }
                if (letters.length) word.letters = letters;
            }
            words.push(word);
        }
        lines.push({time: src.static ? 0 : Math.max(0, src.time),
                    endTime: finite(src.endTime) ? src.endTime : null,
                    text: src.text, words: words, static: !!src.static,
                    background: !!src.background, agent: String(src.agent || ""),
                    interlude: !!src.interlude || (!src.static && !src.text.trim() && !words.length),
                    order: i});
    }
    lines.sort(function(a, b) { return a.time - b.time || a.order - b.order; });
    for (i = 0; i < lines.length; ++i) {
        var line = lines[i];
        var next = i + 1;
        while (next < lines.length && lines[next].time <= line.time) ++next;
        if (line.endTime === null) {
            if (line.words.length) line.endTime = Math.max.apply(null, line.words.map(function(w) { return w.endTime; }));
            else line.endTime = next < lines.length ? lines[next].time : (duration > line.time ? duration : line.time + 6);
        }
        line.endTime = Math.max(line.time + .001, line.endTime);
        if (duration > line.time) line.endTime = Math.min(duration, line.endTime);
        delete line.order;
    }
    if (!lines.length || lines.every(function(x) { return x.static; })) return lines;
    // Merge occupied intervals before finding gaps: backing vocals can extend
    // beyond a lead line, and must never have interlude dots drawn over them.
    var result = [], coveredUntil = 0;
    for (i = 0; i < lines.length; ++i) {
        line = lines[i];
        if (line.time - coveredUntil >= 2) {
            result.push({time: coveredUntil, endTime: line.time, text: "", words: [],
                         static: false, background: false, agent: "", interlude: true});
        }
        result.push(line);
        coveredUntil = Math.max(coveredUntil, line.endTime);
    }
    return result;
}

function parse(raw, duration) {
    if (typeof raw !== "string" || !raw.trim()) return [];
    raw = raw.replace(/^\uFEFF/, "").replace(/\r/g, "");
    var rows = raw.split("\n"), result = [], timed = false;
    var off = raw.match(/\[offset:([+-]?\d+)\]/i);
    var offset = off ? Number(off[1]) / 1000 : 0;
    for (var i = 0; i < rows.length; ++i) {
        var row = rows[i], m = row.match(/^\[(\d+),(\d+)\](.*)$/);
        if (m) {
            timed = true;
            var start = Number(m[1]) / 1000 + offset;
            var words = [], wr = /\((\d+),(\d+)(?:,\d+)?\)([\s\S]*?)(?=\(\d+,\d+(?:,\d+)?\)|$)/g, wm;
            while ((wm = wr.exec(m[3])) !== null) {
                words.push({time: Number(wm[1]) / 1000 + offset,
                            endTime: (Number(wm[1]) + Number(wm[2])) / 1000 + offset, text: wm[3]});
            }
            result.push({time: start, endTime: start + Number(m[2]) / 1000,
                         text: words.length ? words.map(function(w) { return w.text; }).join("") : m[3], words: words});
            continue;
        }
        var tags = [], re = /^\[(\d{1,3}:\d{1,2}(?:\.\d+)?)\]/;
        while ((m = row.match(re))) {
            timed = true;
            var at = stamp(m[1]);
            if (finite(at)) tags.push(at + offset);
            row = row.substring(m[0].length);
        }
        for (var k = 0; k < tags.length; ++k) {
            var marks = [], er = /<(\d{1,3}:\d{1,2}(?:\.\d+)?)>/g;
            var repeatShift = tags[k] - tags[0];
            while ((m = er.exec(row))) if (finite(stamp(m[1]))) marks.push({time: stamp(m[1]) + offset + repeatShift, from: m.index, to: er.lastIndex});
            words = [];
            var prefix = marks.length ? row.substring(0, marks[0].from) : "";
            for (var n = 0; n < marks.length; ++n) {
                var text = row.substring(marks[n].to, n + 1 < marks.length ? marks[n+1].from : row.length);
                if (!text) continue;
                var end = n + 1 < marks.length ? marks[n+1].time : (i+1 < rows.length ? stamp((rows[i+1].match(/^\[([^\]]+)\]/) || [])[1]) + offset : NaN);
                if (!finite(end) || end <= marks[n].time) end = duration > marks[n].time ? Math.min(duration, marks[n].time + 6) : marks[n].time + 6;
                words.push({time: marks[n].time, endTime: end, text: (n === 0 ? prefix : "") + text});
            }
            result.push({time: tags[k], text: marks.length ? prefix + row.replace(er, "") : row,
                         endTime: words.length ? words[words.length-1].endTime : undefined, words: words});
        }
    }
    if (!timed) {
        result = rows.filter(function(x) { return x.trim() && !/^\[[a-z]+:/i.test(x); })
            .map(function(x) { return {time: 0, text: x, static: true, words: []}; });
    }
    return normalize(result, duration);
}

function decodeEntities(text) {
    return String(text).replace(/&#x([0-9a-f]+);/gi, function(_, h) {
        return String.fromCodePoint(parseInt(h, 16));
    }).replace(/&#(\d+);/g, function(_, d) {
        return String.fromCodePoint(parseInt(d, 10));
    }).replace(/&lt;/g, "<").replace(/&gt;/g, ">")
        .replace(/&quot;/g, "\"").replace(/&apos;/g, "'").replace(/&amp;/g, "&");
}

function stripTags(html) {
    return String(html).replace(/<br\s*\/?>/gi, "\n").replace(/<[^>]*>/g, "");
}

function ttmlAttr(attrs, name) {
    var pattern = new RegExp("(?:^|\\s)" + name.replace(/[.*+?^${}()|[\]\\]/g, "\\$&") + "\\s*=\\s*(?:\"([^\"]*)\"|'([^']*)')", "i");
    var m = pattern.exec(attrs);
    return m ? (m[1] !== undefined ? m[1] : m[2]) : null;
}

function ttmlRole(attrs) {
    var m = attrs.match(/(?:[\w-]+:)?role\s*=\s*(?:"([^"]*)"|'([^']*)')/i);
    return m ? (m[1] !== undefined ? m[1] : m[2]) : "";
}

function ttmlAgent(attrs) {
    var m = attrs.match(/(?:[\w-]+:)?agent\s*=\s*(?:"([^"]*)"|'([^']*)')/i);
    return m ? (m[1] !== undefined ? m[1] : m[2]) : "";
}

function ttmlTime(raw, fallback) {
    if (raw === null || raw === undefined || String(raw).trim() === "") return fallback;
    var value = String(raw).trim();
    var unit = value.match(/^(\d+(?:\.\d+)?)(ms|h|m|s)$/);
    if (unit) return Number(unit[1]) * {ms: .001, s: 1, m: 60, h: 3600}[unit[2]];
    if (/^\d+(?:\.\d+)?$/.test(value)) return Number(value);
    var parts = value.split(":");
    if (parts.length === 2 || parts.length === 3) {
        var total = 0;
        for (var i = 0; i < parts.length; ++i) {
            var part = Number(parts[i]);
            if (!isFinite(part)) return fallback;
            total = total * 60 + part;
        }
        return total;
    }
    return fallback;
}

// TTML from word-timed providers. Provider documents (lrc.red, AMLL) use
// absolute media times on both lines and spans; nested parent-relative time
// containers are not used by these feeds.
function parseTtml(content, duration) {
    if (typeof content !== "string" || !content.trim()) return [];
    var body = content.replace(/<!--[\s\S]*?-->/g, "");
    var result = [], pRe = /<p\b([^>]*)>([\s\S]*?)<\/p>/gi, pm;
    while ((pm = pRe.exec(body)) !== null) {
        var attrs = pm[1], inner = pm[2];
        var start = ttmlTime(ttmlAttr(attrs, "begin"), 0);
        var end = ttmlTime(ttmlAttr(attrs, "end"), null);
        var agent = ttmlAgent(attrs);
        inner = inner.replace(/<span\b([^>]*)>[\s\S]*?<\/span>/gi, function(all, spanAttrs) {
            return /x-translation|x-roman/i.test(ttmlRole(spanAttrs)) ? "" : all;
        });
        // Whitespace between spans is the only word separator in TTML; adjacent
        // spans (any/thing) are timed syllables of one word and must stay
        // glued together when the renderer joins word texts.
        var words = [], sRe = /<span\b([^>]*)>([\s\S]*?)<\/span>/gi, sm, cursor = 0;
        var pendingSpace = false;
        while ((sm = sRe.exec(inner)) !== null) {
            var gap = inner.substring(cursor, sm.index);
            cursor = sRe.lastIndex;
            var raw = decodeEntities(stripTags(sm[2]));
            var text = raw.replace(/[ \t\r\n]+/g, " ").trim();
            if (!text) {
                pendingSpace = pendingSpace || /\s/.test(raw);
                continue;
            }
            if (words.length && (pendingSpace || /^\s/.test(raw) || /\s/.test(gap)))
                text = " " + text;
            pendingSpace = /\s$/.test(raw);
            words.push({text: text,
                        time: ttmlTime(ttmlAttr(sm[1], "begin"), start),
                        endTime: ttmlTime(ttmlAttr(sm[1], "end"), null)});
        }
        for (var i = 0; i < words.length; ++i) {
            if (words[i].endTime === null)
                words[i].endTime = i + 1 < words.length ? words[i + 1].time : (end !== null ? end : words[i].time + 6);
            if (words[i].endTime <= words[i].time)
                words[i].endTime = words[i].time + .001;
        }
        var text = decodeEntities(stripTags(inner)).replace(/[ \t\r\n]+/g, " ").trim();
        if (!text) continue;
        result.push({time: start, endTime: end, text: text, words: words,
                     background: /bg|background/i.test(agent), agent: agent});
    }
    return normalize(result, duration);
}

// Qobuzify returns Apple-style syllable timing:
// lyrics.data.Content[].Lead.Syllables[].{Text,StartTime,EndTime,IsPartOfWord}
// Adjacent syllables with IsPartOfWord stay glued; others gain a separator
// space so LyricsLine's word-text join reproduces the sung line.
function parseQobuzify(payload, duration) {
    if (!payload) return [];
    var lyrics = payload.lyrics || payload;
    var data = lyrics.data || payload.data;
    var content = data && Array.isArray(data.Content) ? data.Content : null;
    if (!content) return [];
    var result = [];
    for (var i = 0; i < content.length; ++i) {
        var entry = content[i];
        if (!entry) continue;
        var lead = entry.Lead || entry;
        var syllables = Array.isArray(lead.Syllables) ? lead.Syllables : [];
        var words = [];
        var prevPartOfWord = false;
        for (var j = 0; j < syllables.length; ++j) {
            var s = syllables[j];
            if (!s || typeof s.Text !== "string" || !s.Text) continue;
            var at = Number(s.StartTime), to = Number(s.EndTime);
            if (!isFinite(at) || !isFinite(to) || to < at) continue;
            var text = s.Text;
            var letter = {text: text, time: at, endTime: to};
            // IsPartOfWord marks that the following syllable continues the same
            // word without a space, so join when the previous syllable had it.
            if (words.length && prevPartOfWord) {
                var previous = words[words.length - 1];
                previous.text += text;
                previous.endTime = to;
                previous.letters.push(letter);
            } else {
                if (words.length && !/^\s/.test(text)) {
                    text = " " + text;
                    letter.text = text;
                }
                words.push({text: text, time: at, endTime: to, letters: [letter]});
            }
            prevPartOfWord = Boolean(s.IsPartOfWord);
        }
        if (!words.length) continue;
        var lineText = words.map(function(w) { return w.text; }).join("").trim();
        if (!lineText) continue;
        var lineStart = isFinite(Number(lead.StartTime)) ? Number(lead.StartTime) : words[0].time;
        var lineEnd = isFinite(Number(lead.EndTime)) ? Number(lead.EndTime) : words[words.length - 1].endTime;
        result.push({time: lineStart, endTime: lineEnd, text: lineText, words: words});
    }
    return normalize(result, duration);
}

function yamlScalar(raw) {
    var value = String(raw).trim();
    if (value === "" || value === "null" || value === "~") return "";
    if (value.charAt(0) === "\"" && value.charAt(value.length - 1) === "\"") {
        try {
            return JSON.parse(value);
        } catch (e) {
            return value.slice(1, -1);
        }
    }
    if (value.charAt(0) === "'" && value.charAt(value.length - 1) === "'")
        return value.slice(1, -1).replace(/''/g, "'");
    return value;
}

// LRCLIB lyricsfile YAML: line and word start/end milliseconds. Returns []
// unless at least one line carries word timing, so callers can fall back to
// the plain syncedLyrics field.
function parseLyricsfile(raw, duration) {
    if (typeof raw !== "string" || !raw.trim()) return [];
    var rows = raw.split(/\r?\n/), lines = [], current = null, word = null, inLines = false;
    for (var i = 0; i < rows.length; ++i) {
        var row = rows[i];
        if (/^lines:\s*$/.test(row)) {
            inLines = true;
            continue;
        }
        if (!inLines) continue;
        var m = row.match(/^(\s*)-\s+text:\s*(.*)$/);
        if (m) {
            var indent = m[1].length;
            if (indent <= 1) {
                if (current) lines.push(current);
                current = {text: yamlScalar(m[2]), start_ms: null, end_ms: null, words: []};
                word = null;
            } else if (current) {
                word = {text: yamlScalar(m[2]), start_ms: null, end_ms: null};
                current.words.push(word);
            }
            continue;
        }
        m = row.match(/^(\s+)(start_ms|end_ms):\s*(.*)$/);
        if (!m) continue;
        var value = Number(yamlScalar(m[3]));
        if (!isFinite(value)) continue;
        if (word && m[1].length >= 4) word[m[2]] = value;
        else if (current) current[m[2]] = value;
    }
    if (current) lines.push(current);
    var result = [], timedWords = 0;
    for (i = 0; i < lines.length; ++i) {
        var line = lines[i];
        if (!line.text || line.start_ms === null) continue;
        var words = [];
        for (var j = 0; j < line.words.length; ++j) {
            var w = line.words[j];
            if (!w.text || w.start_ms === null) continue;
            var startSec = w.start_ms / 1000;
            var endSec = (w.end_ms !== null && w.end_ms >= w.start_ms) ? (w.end_ms / 1000) : null;
            if (endSec === null) {
                var nextW = null;
                for (var nj = j + 1; nj < line.words.length; ++nj) {
                    if (line.words[nj].start_ms !== null) { nextW = line.words[nj]; break; }
                }
                if (nextW && nextW.start_ms > w.start_ms) {
                    endSec = Math.min(nextW.start_ms / 1000, startSec + 2.5);
                } else if (line.end_ms !== null && line.end_ms > w.start_ms) {
                    endSec = Math.min(line.end_ms / 1000, startSec + 2.5);
                } else {
                    endSec = startSec + Math.max(0.3, Math.min(1.5, w.text.trim().length * 0.11));
                }
            }
            words.push({text: w.text, time: startSec, endTime: Math.max(startSec + 0.02, endSec)});
        }
        timedWords += words.length;
        result.push({time: line.start_ms / 1000,
                     endTime: line.end_ms !== null ? line.end_ms / 1000 : null,
                     text: line.text, words: words});
    }
    return timedWords ? normalize(result, duration) : [];
}

// LyricsPlus / KPoe JSON: supports both Word-synced (syllabus[]) and Line-synced entries.
function parseLyricsPlus(payload, duration) {
    if (!payload || !Array.isArray(payload.lyrics) || !payload.lyrics.length) return [];
    var result = [];
    for (var i = 0; i < payload.lyrics.length; ++i) {
        var item = payload.lyrics[i];
        if (!item) continue;
        var lineStart = Number(item.time) / 1000;
        var lineDur = Number(item.duration) / 1000;
        if (!finite(lineStart)) continue;
        var lineEnd = (finite(lineDur) && lineDur > 0) ? (lineStart + lineDur) : null;
        var singer = (item.element && item.element.singer) ? String(item.element.singer) : "";
        var syls = Array.isArray(item.syllabus) ? item.syllabus : [];

        if (syls.length) {
            var mainWords = [], bgWords = [];
            for (var j = 0; j < syls.length; ++j) {
                var s = syls[j];
                if (!s || typeof s.text !== "string") continue;
                var b = Number(s.time) / 1000;
                var d = Number(s.duration) / 1000;
                if (!finite(b)) continue;
                var nextS = syls[j + 1];
                var e = (finite(d) && d > 0) ? (b + d) : (nextS && finite(Number(nextS.time)) ? Number(nextS.time) / 1000 : b + 0.25);
                if (e <= b) e = b + 0.02;
                var isBg = s.isBackground === true;
                var target = isBg ? bgWords : mainWords;
                var text = s.text;
                if (isBg) text = text.replace(/^[()（）]+|[()（）]+$/g, "");
                if (!text) continue;
                target.push({text: text, time: b, endTime: e});
            }
            if (mainWords.length) {
                var mText = mainWords.map(function(w) { return w.text; }).join("").trim();
                if (mText) {
                    result.push({
                        time: Math.min(lineStart, mainWords[0].time),
                        endTime: lineEnd !== null ? Math.max(lineEnd, mainWords[mainWords.length - 1].endTime) : mainWords[mainWords.length - 1].endTime,
                        text: mText,
                        words: mainWords,
                        background: false,
                        agent: singer
                    });
                }
            }
            if (bgWords.length) {
                var bText = bgWords.map(function(w) { return w.text; }).join("").trim();
                if (bText) {
                    result.push({
                        time: bgWords[0].time,
                        endTime: bgWords[bgWords.length - 1].endTime,
                        text: bText,
                        words: bgWords,
                        background: true,
                        agent: singer
                    });
                }
            }
        } else if (typeof item.text === "string" && item.text.trim()) {
            result.push({
                time: lineStart,
                endTime: lineEnd,
                text: item.text.trim(),
                words: [],
                background: false,
                agent: singer
            });
        }
    }
    return normalize(result, duration);
}

// Pure-JS UTF-8 decoder for QQ Music's packed lyric payloads.
function unpackQqText(encoded) {
    if (typeof encoded !== "string" || !encoded) return "";
    var clean = encoded.replace(/[^A-Za-z0-9+/=]/g, "");
    if (!clean.length) return "";
    var alphabet = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";
    var bytes = [];
    for (var i = 0; i < clean.length; i += 4) {
        var c1 = alphabet.indexOf(clean.charAt(i));
        var c2 = alphabet.indexOf(clean.charAt(i + 1));
        var p3 = clean.charAt(i + 2);
        var p4 = clean.charAt(i + 3);
        var c3 = p3 === "=" || p3 === "" ? -1 : alphabet.indexOf(p3);
        var c4 = p4 === "=" || p4 === "" ? -1 : alphabet.indexOf(p4);
        if (c1 < 0 || c2 < 0) break;
        bytes.push((c1 << 2) | (c2 >> 4));
        if (c3 >= 0) {
            bytes.push(((c2 & 15) << 4) | (c3 >> 2));
            if (c4 >= 0) bytes.push(((c3 & 3) << 6) | c4);
        }
    }
    var out = "";
    for (var j = 0; j < bytes.length; ) {
        var b0 = bytes[j++];
        if (b0 < 0x80) {
            out += String.fromCharCode(b0);
        } else if ((b0 & 0xe0) === 0xc0 && j < bytes.length) {
            var b1 = bytes[j++];
            out += String.fromCharCode(((b0 & 0x1f) << 6) | (b1 & 0x3f));
        } else if ((b0 & 0xf0) === 0xe0 && j + 1 < bytes.length) {
            var b1e = bytes[j++], b2e = bytes[j++];
            out += String.fromCharCode(((b0 & 0x0f) << 12) | ((b1e & 0x3f) << 6) | (b2e & 0x3f));
        } else if ((b0 & 0xf8) === 0xf0 && j + 2 < bytes.length) {
            var b1f = bytes[j++], b2f = bytes[j++], b3f = bytes[j++];
            var cp = (((b0 & 0x07) << 18) | ((b1f & 0x3f) << 12) | ((b2f & 0x3f) << 6) | (b3f & 0x3f)) - 0x10000;
            out += String.fromCharCode(0xd800 + (cp >> 10), 0xdc00 + (cp & 0x3ff));
        }
    }
    return out;
}

// QQ Music returns LRC (packed UTF-8 from u.y.qq.com or raw text) with HTML entities (e.g. &#58;, &apos;).
function parseQQ(rawLrc, duration) {
    if (typeof rawLrc !== "string" || !rawLrc.trim()) return [];
    var text = rawLrc.trim();
    if (text.indexOf("[") < 0) text = unpackQqText(text);
    if (!text.trim()) return [];
    return parse(decodeEntities(text), duration);
}

// KuWo returns an array of { time: "12.34", lineLyric: "..." } objects (line-synced).
function parseKuWo(lrclist, duration) {
    if (!Array.isArray(lrclist) || !lrclist.length) return [];
    var result = [];
    for (var i = 0; i < lrclist.length; ++i) {
        var row = lrclist[i];
        if (!row || typeof row.lineLyric !== "string") continue;
        var t = Number(row.time);
        var text = decodeEntities(row.lineLyric).replace(/&nbsp;/g, " ").trim();
        if (!finite(t) || !text) continue;
        result.push({time: t, endTime: null, text: text, words: []});
    }
    return normalize(result, duration);
}

// Selection score for a provider result. Match quality and timing coverage
// dominate; provider rank is only a small prior used to break close ties.
// Callers that cannot supply details fall back to the rank itself, preserving
// the older rank-only behaviour.
function candidateScore(lines, details, rank, duration) {
    if (!Array.isArray(lines) || !lines.length) return 0;
    var fallback = finite(rank) ? Math.max(0, Math.min(100, rank)) : 0;
    if (!details) return fallback;
    var vocal = [], i;
    for (i = 0; i < lines.length; ++i)
        if (!lines[i].static && !lines[i].interlude) vocal.push(lines[i]);
    if (!vocal.length) return fallback;

    var wordLines = 0, first = Infinity, last = 0, covered = 0;
    for (i = 0; i < vocal.length; ++i) {
        var line = vocal[i];
        if (line.words.length) wordLines++;
        var start = Math.max(0, line.time);
        var end = finite(line.endTime) ? line.endTime : start;
        if (end < start) end = start;
        if (duration > 0) end = Math.min(end, duration);
        first = Math.min(first, start);
        last = Math.max(last, end);
        covered += Math.max(0, end - start);
    }
    var wordFraction = wordLines / vocal.length;
    var span = Math.max(0, last - first);
    var spanCoverage = duration > 0 && span > 0 ? Math.min(1, span / duration) : 1;
    var timeCoverage = duration > 0 ? Math.min(1, covered / duration) : 1;
    var timing = .45 * wordFraction + .35 * spanCoverage + .2 * timeCoverage;

    // A handful of lines for a full-length song is almost always a wrong
    // track or a truncated result, even if its title metadata matched.
    var expected = duration > 0 ? Math.max(1, duration / 4) : Math.max(1, vocal.length);
    var ratio = vocal.length / expected;
    var density = Math.max(0, 1 - Math.abs(Math.log(Math.max(.05, ratio))) / 1.8);

    var match = finite(details.match) ? Math.max(0, Math.min(120, details.match)) : 60;
    var matchPart = Math.min(55, match * .46);
    var rankPart = .12 * fallback;
    return Math.round((matchPart + 25 * timing + 8 * density + rankPart) * 10) / 10;
}

function graphemes(text) {
    text = String(text);
    var chars = [], out = [], regional = false;
    for (var at = 0; at < text.length; ++at) {
        var code = text.charCodeAt(at);
        if (code >= 0xd800 && code <= 0xdbff && at+1 < text.length && text.charCodeAt(at+1) >= 0xdc00 && text.charCodeAt(at+1) <= 0xdfff) {
            chars.push(text.substring(at, at+2)); ++at;
        } else chars.push(text[at]);
    }
    for (var i = 0; i < chars.length; ++i) {
        var cp = chars[i].codePointAt(0);
        var mark = /[\u0300-\u036f\u0483-\u0489\u0591-\u05bd\u0610-\u061a\u064b-\u065f\u0900-\u0903\u093a-\u094f\u1ab0-\u1aff\u1dc0-\u1dff\u20d0-\u20ff\ufe00-\ufe0f]/.test(chars[i]) || (cp >= 0x1f3fb && cp <= 0x1f3ff);
        var flag = cp >= 0x1f1e6 && cp <= 0x1f1ff;
        if (out.length && (mark || chars[i] === "\u200d" || chars[i-1] === "\u200d" || (flag && regional))) out[out.length-1] += chars[i];
        else out.push(chars[i]);
        regional = flag && !regional;
    }
    return out;
}
