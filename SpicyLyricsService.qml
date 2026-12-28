pragma ComponentBehavior: Bound
import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Services.Mpris
import qs
import "LyricsCodec.js" as Codec
import "LyricsMatch.js" as Match

Item {
    id: root
    visible: false

    property var plugin: null
    readonly property bool hasMediaPerm: !plugin || !plugin.permissions || plugin.permissions.has("media")
    readonly property bool hasNetworkPerm: !plugin || !plugin.permissions || plugin.permissions.has("network")
    readonly property bool hasExecPerm: !plugin || !plugin.permissions || plugin.permissions.has("exec")

    property int subscribers: 0
    property var customPlayer: null
    readonly property var player: hasMediaPerm ? (customPlayer || MprisController.activePlayer) : null
    readonly property bool isMediaActive: !!player && trackTitle !== "" && player.playbackState !== MprisPlaybackState.Stopped
    readonly property string trackTitle: player ? String(player.trackTitle || "") : ""
    readonly property string trackArtist: player ? String(player.trackArtist || "") : ""
    readonly property real duration: player ? Math.max(0, Number(player.length) || 0) : 0
    readonly property string currentTrackKey: player && trackTitle ? JSON.stringify([trackTitle, trackArtist, String(player.trackAlbum || ""), duration, player.metadata ? String(player.metadata["mpris:trackid"] || "") : ""]) : ""

    property var lyrics: []
    readonly property bool hasLyrics: lyrics.length > 0
    property bool loading: false
    property string source: ""
    property var providerDiagnostics: ({})
    readonly property string syncMode: !hasLyrics ? "none" : lyrics.every(x => x.static) ? "static" : lyrics.some(x => x.words.length > 0) ? "word" : "line"
    property real currentPosition: 0
    property int seekRevision: 0
    readonly property var activeIndices: {
        let result = [];
        for (let i = 0; i < lyrics.length; ++i) {
            let line = lyrics[i];
            if (!line.static && currentPosition >= line.time && currentPosition < line.endTime)
                result.push(i);
        }
        return result;
    }
    readonly property int currentIndex: {
        let active = activeIndices;
        for (let i = 0; i < active.length; ++i)
            if (!lyrics[active[i]].background)
                return active[i];
        if (active.length)
            return active[0];
        let previous = -1;
        for (let i = 0; i < lyrics.length; ++i)
            if (!lyrics[i].static && lyrics[i].time <= currentPosition)
                previous = i;
        return previous;
    }

    property bool automaticLookupEnabled: true
    property string lrclibBaseUrl: "https://lrclib.net/api"
    property string neteaseBaseUrl: "https://music.163.com/api"
    property string qobuzifyBaseUrl: "https://api.qobuzify.app/v2"
    property string amllBaseUrl: "https://api.amll.dev/v1"
    property string lrcRedBaseUrl: "https://lrc.red"
    property var requestFactory: function () {
        return new XMLHttpRequest();
    }
    property var activeSession: null
    property int generation: 0
    property var requests: []
    property var memoryCache: ({})
    property var cacheOrder: []
    property string displayedKey: ""
    property double lastAttempt: 0
    property real anchorPosition: 0
    property double anchorTime: 0
    property double seekGuardUntil: 0
    property real seekGuardPosition: 0
    readonly property bool clockRunning: subscribers > 0 && !!player && !!player.isPlaying && hasLyrics && syncMode !== "static"
    readonly property real playbackRate: player && Number(player.rate) > 0 ? Number(player.rate) : 1

    function subscribe() {
        subscribers++;
        triggerSearch();
        syncPosition(true);
    }
    function unsubscribe() {
        subscribers = Math.max(0, subscribers - 1);
        if (!subscribers) {
            searchDelay.stop();
            cancelRequests();
            loading = false;
        }
    }
    function normalizeLyrics(lines) {
        return Codec.normalize(lines, duration);
    }
    function getLineOpacity(index, current) {
        return index === current ? 1 : index < current ? .497 : .51;
    }
    function getWordTimings(line, position) {
        return {
            words: (line.words || []).map(w => ({
                        text: w.text,
                        progress: Math.max(0, Math.min(1, (position - w.time) / Math.max(.001, w.endTime - w.time)))
                    }))
        };
    }
    function noteSeek(position) {
        if (!isFinite(position))
            return;
        anchorPosition = Math.max(0, position);
        anchorTime = Date.now();
        currentPosition = anchorPosition;
        seekGuardPosition = anchorPosition;
        seekGuardUntil = anchorTime + 1000;
        seekRevision++;
    }
    function syncPosition(force) {
        if (!player)
            return;
        let position = Number(player.position);
        if (!isFinite(position) || position < 0)
            return;
        if (!force && Date.now() < seekGuardUntil && Math.abs(position - seekGuardPosition) > .6)
            return;
        if (Math.abs(position - currentPosition) > .5)
            seekRevision++;
        anchorPosition = position;
        anchorTime = Date.now();
        currentPosition = position;
    }
    function tick() {
        let p = anchorPosition + (Date.now() - anchorTime) / 1000 * playbackRate;
        currentPosition = Math.max(0, duration > 0 ? Math.min(duration, p) : p);
    }
    FrameAnimation {
        running: root.clockRunning
        onTriggered: root.tick()
    }
    Timer {
        interval: 1000
        repeat: true
        running: root.clockRunning
        onTriggered: {
            if (root.player)
                root.player.positionChanged();
        }
    }
    Connections {
        target: root.player
        ignoreUnknownSignals: true
        function onPositionChanged() {
            root.syncPosition(false);
        }
        function onIsPlayingChanged() {
            if (!root.player)
                return;
            // Preserve the interpolated position on pause. Some players report
            // their final position slightly later than their playback state.
            root.anchorPosition = root.currentPosition;
            root.anchorTime = Date.now();
        }
        function onRateChanged() {
            root.anchorPosition = root.currentPosition;
            root.anchorTime = Date.now();
        }
        function onPostTrackChanged() {
            root.syncPosition(true);
            root.triggerSearch();
        }
    }
    onCurrentTrackKeyChanged: triggerSearch()
    onPlayerChanged: {
        seekGuardUntil = 0;
        syncPosition(true);
        triggerSearch();
    }

    onHasNetworkPermChanged: {
        if (!hasNetworkPerm) {
            cancelRequests();
            loading = false;
        } else if (subscribers > 0 && currentTrackKey) {
            lastAttempt = 0;
            triggerSearch();
        }
    }
    onHasMediaPermChanged: {
        if (!hasMediaPerm) {
            cancelRequests();
            lyrics = [];
            source = "";
            loading = false;
        }
    }
    Component.onDestruction: cancelRequests()

    function cancelRequests() {
        generation++;
        activeSession = null;
        deadline.stop();
        let old = requests;
        requests = [];
        for (let i = 0; i < old.length; ++i) {
            try {
                old[i].abort();
            } catch (e) {}
        }
    }
    function valid(session) {
        return session && activeSession === session && session.generation === generation && session.key === currentTrackKey && subscribers > 0;
    }
    function triggerSearch() {
        if (displayedKey !== currentTrackKey) {
            cancelRequests();
            displayedKey = currentTrackKey;
            lyrics = [];
            source = "";
            loading = false;
            lastAttempt = 0;
            seekGuardUntil = 0;
            syncPosition(true);
            seekRevision++;
        }
        if (subscribers <= 0 || !currentTrackKey)
            return;
        if (hasLyrics) {
            if (automaticLookupEnabled && quality(lyrics) < 3 && source.indexOf("Local") !== 0 && !activeSession)
                searchDelay.restart();
            return;
        }
        if (loading || Date.now() - lastAttempt < 30000)
            return;
        searchDelay.restart();
    }
    Timer {
        id: searchDelay
        interval: 70
        onTriggered: root.beginSearch()
    }
    Timer {
        id: deadline
        interval: 12000
        onTriggered: {
            root.cancelRequests();
            root.loading = false;
        }
    }
    function remember(key, lines, provider, score) {
        memoryCache[key] = {
            lines: lines,
            source: provider,
            selectionScore: score
        };
        cacheOrder = cacheOrder.filter(k => k !== key).concat([key]);
        while (cacheOrder.length > 48) {
            let oldest = cacheOrder[0];
            cacheOrder = cacheOrder.slice(1);
            delete memoryCache[oldest];
        }
    }
    function cachePath(key) {
        return Caching.getCacheDir("lyrics") + "/spicy-v1-" + Qt.md5(key) + ".json";
    }
    function quality(lines) {
        return lines.some(x => x.words.length) ? 3 : lines.some(x => !x.static) ? 2 : 1;
    }
    // Explicit provider order. Quality still wins first: a line-level result
    // never displaces word-level data. At equal quality the higher rank may
    // replace a result that arrived earlier from a less trusted source.
    function providerRank(provider) {
        switch (provider) {
        case "Local":
        case "Local TTML":
            return 1000;
        case "Qobuzify":
            return 100;
        case "AMLL":
            return 90;
        case "NetEase":
            return 80;
        case "lrc.red":
            return 70;
        case "LRCLIB":
            return 60;
        default:
            return 50;
        }
    }
    function offer(session, input, provider, details) {
        if (!valid(session))
            return false;
        let lines = normalizeLyrics(input);
        if (!lines.length)
            return false;
        let mode = quality(lines);
        let rank = providerRank(provider);
        let score = Codec.candidateScore(lines, details, rank, duration);
        // Quality still comes first. Among equal-quality candidates the
        // composite score decides; rank alone only settles close results.
        let accepted = mode > session.quality || (mode === session.quality && score > session.candidateScore + .5);
        let nextDiagnostics = Object.assign({}, providerDiagnostics);
        let previous = session.provider ? nextDiagnostics[session.provider] : null;
        if (accepted && previous && provider !== session.provider)
            nextDiagnostics[session.provider] = Object.assign({}, previous, {selected: false});
        let own = Object.assign({}, nextDiagnostics[provider] || {}, {
            selectionScore: score,
            selected: accepted
        });
        if (details && details.match !== undefined)
            own.match = details.match;
        nextDiagnostics[provider] = own;
        providerDiagnostics = nextDiagnostics;
        if (!accepted)
            return false;
        session.quality = mode;
        session.providerRank = rank;
        session.candidateScore = score;
        session.provider = provider;
        lyrics = lines;
        source = provider;
        loading = false;
        remember(session.key, lines, provider, score);
        cacheWriter.path = cachePath(session.key);
        cacheWriter.save({
            version: 1,
            key: session.key,
            source: provider,
            selectionScore: score,
            lines: lines
        });
        return true;
    }
    function beginSearch() {
        searchDelay.stop();
        cancelRequests();
        if (!currentTrackKey || subscribers <= 0)
            return;
        displayedKey = currentTrackKey;
        lastAttempt = Date.now();
        let session = {
            generation: generation,
            key: currentTrackKey,
            title: Match.cleanString(trackTitle),
            artist: Match.cleanString(trackArtist),
            album: String(player.trackAlbum || ""),
            rawTitle: trackTitle,
            rawArtist: trackArtist,
            durationSec: duration,
            quality: 0,
            providerRank: 0,
            candidateScore: 0,
            provider: "",
            started: {},
            done: {}
        };
        activeSession = session;
        providerDiagnostics = ({});
        loading = automaticLookupEnabled;
        let saved = memoryCache[session.key];
        if (saved) {
            lyrics = saved.lines;
            source = saved.source;
            session.quality = quality(saved.lines);
            session.providerRank = providerRank(saved.source);
            session.provider = saved.source || "";
            session.candidateScore = Codec.finite(saved.selectionScore)
                    ? saved.selectionScore
                    : Codec.candidateScore(saved.lines, null, session.providerRank, duration);
            loading = false;
            if (automaticLookupEnabled && session.quality < 3 && source.indexOf("Local") !== 0) {
                deadline.restart();
                fetchProviders(session);
            }
            return;
        }
        if (!automaticLookupEnabled)
            return;
        deadline.restart();
        let reader = cacheReader.createObject(root, {
            generationToken: session.generation,
            path: cachePath(session.key)
        });
        if (!reader)
            fetchProviders(session);
    }
    function fetchProviders(session) {
        if (!valid(session))
            return;
        if (!hasNetworkPerm) {
            loading = false;
            deadline.stop();
            return;
        }
        // Request order follows provider priority, so the most trusted feed is
        // already in flight while lower-ranked fallbacks are still queued.
        let jobs = [
            ["Qobuzify", s => fetchQobuzify(s)],
            ["AMLL", s => fetchAmll(s)],
            ["NetEase", s => fetchNetEase(s, false)],
            ["lrc.red", s => fetchLrcRed(s)],
            ["LRCLIB", s => fetchLrclib(s)]
        ];
        session.started = ({});
        session.done = ({});
        for (let i = 0; i < jobs.length; ++i) {
            session.started[jobs[i][0]] = true;
            jobs[i][1](session);
        }
    }
    function finish(session, provider) {
        if (!valid(session))
            return;
        session.done[provider] = true;
        let names = Object.keys(session.started);
        for (let i = 0; i < names.length; ++i)
            if (!session.done[names[i]])
                return;
        loading = false;
        deadline.stop();
    }
    function diagnose(session, provider, details) {
        if (!valid(session))
            return;
        let next = Object.assign({}, providerDiagnostics);
        next[provider] = details;
        providerDiagnostics = next;
    }
    function request(session, url, callback, options) {
        if (!valid(session) || !hasNetworkPerm)
            return;
        let xhr = requestFactory();
        options = options || {};
        xhr.open(options.method || "GET", url);
        if (url.indexOf(neteaseBaseUrl) === 0)
            xhr.setRequestHeader("Referer", "https://music.163.com");
        if (options.body)
            xhr.setRequestHeader("Content-Type", "application/x-www-form-urlencoded");
        if (options.headers) {
            for (let name in options.headers)
                xhr.setRequestHeader(name, options.headers[name]);
        }
        xhr.onreadystatechange = function () {
            if (xhr.readyState !== XMLHttpRequest.DONE)
                return;
            requests = requests.filter(x => x !== xhr);
            if (!valid(session))
                return;
            let data = null;
            let ok = xhr.status >= 200 && xhr.status < 300 && xhr.responseText.length < 4 * 1024 * 1024;
            if (ok && options.text)
                data = xhr.responseText;
            else if (ok) {
                try {
                    data = JSON.parse(xhr.responseText);
                } catch (e) {}
            }
            callback(data, xhr.status);
        };
        requests = requests.concat([xhr]);
        xhr.send(options.body || "");
    }
    function fetchNetEase(session, legacy) {
        let query = encodeURIComponent((session.artist + " " + session.title).trim());
        let url = neteaseBaseUrl + (legacy ? "/search/get/web?type=1&limit=8&s=" + query : "/cloudsearch/pc");
        let options = legacy ? {} : {
            method: "POST",
            body: "s=" + query + "&type=1&limit=8&offset=0&total=true"
        };
        request(session, url, function (data, status) {
            let song = Match.pickBestNetEaseSong(data && data.result ? data.result.songs : [], session.title, session.artist, session.durationSec);
            if (!song) {
                diagnose(session, "NetEase", {
                    stage: "search",
                    httpStatus: status,
                    apiCode: data ? data.code : null,
                    matched: false
                });
                if (!legacy)
                    fetchNetEase(session, true);
                else
                    finish(session, "NetEase");
                return;
            }
            let artist = (song.ar && song.ar[0] && song.ar[0].name)
                    || (song.artists && song.artists[0] && song.artists[0].name) || "";
            let match = Match.scoreCandidateMatch(song.name, artist,
                    (Number(song.dt || song.duration) || 0) / 1000,
                    song.album && song.album.name ? song.album.name : "", session);
            fetchNetEaseLyrics(session, song.id, match, false);
        }, options);
    }
    function fetchNetEaseLyrics(session, songId, match, legacy) {
        let url = neteaseBaseUrl + (legacy ? "/song/lyric?id=" + encodeURIComponent(songId) + "&lv=-1&kv=-1&tv=-1&rv=-1" : "/song/lyric/v1");
        // yv=0 asks for the current YRC, rather than indicating an existing
        // client-side version. The legacy endpoint does not supply word YRC.
        let options = legacy ? {} : {
            method: "POST",
            body: "id=" + encodeURIComponent(songId) + "&cp=false&tv=0&lv=0&rv=0&kv=0&yv=0&ytv=0&yrv=0"
        };
        request(session, url, function (lyric, status) {
            let raw = lyric ? (lyric.yrc && lyric.yrc.lyric) || (lyric.klyric && lyric.klyric.lyric) || (lyric.lrc && lyric.lrc.lyric) || "" : "";
            let lines = Codec.parse(raw, duration);
            diagnose(session, "NetEase", {
                stage: legacy ? "legacy-lyrics" : "word-lyrics",
                songId: songId,
                httpStatus: status,
                apiCode: lyric ? lyric.code : null,
                match: match,
                yrcPresent: !!(lyric && lyric.yrc && lyric.yrc.lyric),
                mode: !lines.length ? "none" : quality(lines) === 3 ? "word" : "line",
                lines: lines.length,
                wordLines: lines.filter(x => x.words.length > 0).length
            });
            if (lines.length)
                offer(session, lines, "NetEase", {match: match});
            if (!lines.length && !legacy) {
                fetchNetEaseLyrics(session, songId, match, true);
                return;
            }
            finish(session, "NetEase");
        }, options);
    }
    function applyRecord(session, record) {
        if (!record || record.instrumental)
            return false;
        let raw = record.syncedLyrics || record.plainLyrics || "";
        let lines = (record.hasWordSync && record.lyricsfile)
                ? Codec.parseLyricsfile(record.lyricsfile, duration)
                : [];
        if (!lines.length && raw)
            lines = Codec.parse(raw, duration);
        if (!lines.length)
            return false;
        let match = Match.scoreCandidateMatch(record.trackName || record.name,
                record.artistName, record.duration, record.albumName, session);
        diagnose(session, "LRCLIB", {
            stage: "lyrics",
            match: match,
            mode: !lines.length ? "none" : quality(lines) === 3 ? "word" : quality(lines) === 2 ? "line" : "static",
            lines: lines.length,
            wordLines: lines.filter(x => x.words.length > 0).length
        });
        return offer(session, lines, "LRCLIB", {match: match});
    }
    function fetchLrclib(session) {
        let params = "track_name=" + encodeURIComponent(session.title) + "&artist_name=" + encodeURIComponent(session.artist);
        if (session.album)
            params += "&album_name=" + encodeURIComponent(session.album);
        if (session.durationSec > 0)
            params += "&duration=" + Math.round(session.durationSec);
        request(session, lrclibBaseUrl + "/get?" + params, function (data) {
            if (data && applyRecord(session, data)) {
                finish(session, "LRCLIB");
                return;
            }
            searchLrclib(session, 0);
        });
    }
    function searchLrclib(session, index) {
        let queries = Match.buildLrclibSearchQueries(session);
        if (index >= Math.min(3, queries.length)) {
            finish(session, "LRCLIB");
            return;
        }
        request(session, lrclibBaseUrl + "/search?q=" + encodeURIComponent(queries[index]), function (list) {
            let best = Match.pickBestLrclibResult(list, session);
            if (best && applyRecord(session, best)) {
                finish(session, "LRCLIB");
                return;
            }
            searchLrclib(session, index + 1);
        });
    }
    function fetchQobuzify(session) {
        let url = qobuzifyBaseUrl + "/track?name=" + encodeURIComponent(session.title)
                + "&artist=" + encodeURIComponent(session.artist);
        request(session, url, function (data, status) {
            let lines = [];
            let match = Match.MIN_ACCEPT_SCORE + 10;
            if (data && data.lyrics && data.lyrics.available !== false)
                lines = Codec.parseQobuzify(data.lyrics, duration);
            if (lines.length && data.track)
                match = Match.scoreCandidateMatch(data.track.name, data.track.artist,
                        (Number(data.track.durationMs) || 0) / 1000, data.track.album, session);
            diagnose(session, "Qobuzify", {
                stage: "syllables",
                httpStatus: status,
                synced: !!(data && data.lyrics && data.lyrics.synced),
                match: match,
                matched: match >= Match.MIN_ACCEPT_SCORE,
                mode: !lines.length ? "none" : quality(lines) === 3 ? "word" : "line",
                lines: lines.length,
                wordLines: lines.filter(x => x.words.length > 0).length
            });
            if (lines.length && match >= Match.MIN_ACCEPT_SCORE)
                offer(session, lines, "Qobuzify", {match: match});
            finish(session, "Qobuzify");
        });
    }
    function fetchAmll(session) {
        let url = amllBaseUrl + "/lyrics/search?musicName=" + encodeURIComponent(session.title)
                + "&artistName=" + encodeURIComponent(session.artist) + "&pageSize=5";
        request(session, url, function (data, status) {
            let items = data && data.data && Array.isArray(data.data.items) ? data.data.items : [];
            let item = Match.pickBestAmllItem(items, session);
            if (!item) {
                diagnose(session, "AMLL", {
                    stage: "search",
                    httpStatus: status,
                    matched: false,
                    results: items.length
                });
                finish(session, "AMLL");
                return;
            }
            let match = Match.amllMatchScore(item, session);
            let id = "";
            if (item.ncmMusicIds && item.ncmMusicIds.length)
                id = "ncmMusicId=" + encodeURIComponent(item.ncmMusicIds[0]);
            else if (item.qqMusicIds && item.qqMusicIds.length)
                id = "qqMusicId=" + encodeURIComponent(item.qqMusicIds[0]);
            else if (item.spotifyIds && item.spotifyIds.length)
                id = "spotifyId=" + encodeURIComponent(item.spotifyIds[0]);
            else if (item.appleMusicIds && item.appleMusicIds.length)
                id = "appleMusicId=" + encodeURIComponent(item.appleMusicIds[0]);
            else if (item.isrcs && item.isrcs.length)
                id = "isrc=" + encodeURIComponent(item.isrcs[0]);
            if (!id) {
                diagnose(session, "AMLL", {
                    stage: "search",
                    httpStatus: status,
                    matched: true,
                    results: items.length,
                    error: "no-identifier"
                });
                finish(session, "AMLL");
                return;
            }
            request(session, amllBaseUrl + "/lyrics/get?" + id, function (doc, st) {
                let lines = Codec.parseTtml(doc && doc.data ? doc.data.lyrics : "", duration);
                diagnose(session, "AMLL", {
                    stage: "ttml",
                    httpStatus: st,
                    match: match,
                    matched: true,
                    mode: !lines.length ? "none" : quality(lines) === 3 ? "word" : "line",
                    lines: lines.length,
                    wordLines: lines.filter(x => x.words.length > 0).length
                });
                if (lines.length)
                    offer(session, lines, "AMLL", {match: match});
                finish(session, "AMLL");
            });
        });
    }
    function fetchLrcRed(session) {
        let query = (session.artist + " " + session.title).trim();
        let client = {"X-Client-ID": "Serpantinum"};
        request(session, lrcRedBaseUrl + "/search.json?q=" + encodeURIComponent(query), function (data, status) {
            let hits = data && Array.isArray(data.hits) ? data.hits : [];
            let hit = Match.pickBestLrcRedHit(hits, session);
            if (!hit) {
                diagnose(session, "lrc.red", {
                    stage: "search",
                    httpStatus: status,
                    matched: false,
                    results: hits.length
                });
                finish(session, "lrc.red");
                return;
            }
            let match = Match.scoreCandidateMatch(hit.title, hit.artist,
                    hit.duration, hit.album, session);
            request(session, lrcRedBaseUrl + "/s/" + encodeURIComponent(hit.isrc) + ".ttml", function (text, st) {
                let lines = Codec.parseTtml(text, duration);
                diagnose(session, "lrc.red", {
                    stage: "ttml",
                    httpStatus: st,
                    isrc: hit.isrc,
                    byModel: !!hit.byModel,
                    credit: "lrc.red",
                    match: match,
                    mode: !lines.length ? "none" : quality(lines) === 3 ? "word" : "line",
                    lines: lines.length,
                    wordLines: lines.filter(x => x.words.length > 0).length
                });
                if (lines.length)
                    offer(session, lines, "lrc.red", {match: match});
                finish(session, "lrc.red");
            }, {text: true, headers: client});
        }, {headers: client});
    }
    Component {
        id: cacheReader
        FileView {
            // createObject converts nested JS maps to QVariantMap copies.
            // Carry the immutable generation, then retrieve the live session.
            required property int generationToken
            preload: true
            printErrors: false
            onLoaded: {
                let session = root.activeSession;
                let data = null;
                try {
                    data = JSON.parse(text());
                } catch (e) {}
                if (session && generationToken === session.generation && root.valid(session)) {
                    if (data && data.version === 1 && data.key === session.key && Array.isArray(data.lines)) {
                        let lines = root.normalizeLyrics(data.lines);
                        if (lines.length) {
                            root.lyrics = lines;
                            root.source = data.source || "Cache";
                            session.quality = root.quality(lines);
                            session.providerRank = root.providerRank(root.source);
                            session.provider = root.source;
                            session.candidateScore = Codec.finite(data.selectionScore)
                                    ? data.selectionScore
                                    : Codec.candidateScore(lines, null, session.providerRank, duration);
                            root.loading = false;
                            root.remember(session.key, lines, root.source, session.candidateScore);
                            if (session.quality < 3 && root.source.indexOf("Local") !== 0)
                                root.fetchProviders(session);
                            else
                                deadline.stop();
                        } else
                            root.fetchProviders(session);
                    } else
                        root.fetchProviders(session);
                }
                destroy();
            }
            onLoadFailed: {
                let session = root.activeSession;
                if (session && generationToken === session.generation && root.valid(session))
                    root.fetchProviders(session);
                destroy();
            }
        }
    }
    JsonStateFile {
        id: cacheWriter
        preload: false
        printErrors: false
    }
    function loadLocalLyricsContent(content, key) {
        if (key !== currentTrackKey || !content)
            return;
        let isTtml = /<tt\b|<p\b[^>]*\bbegin=/i.test(content);
        let lines = isTtml ? Codec.parseTtml(content, duration) : Codec.parse(content, duration);
        if (!lines.length)
            return;
        cancelRequests();
        searchDelay.stop();
        lyrics = lines;
        displayedKey = key;
        source = isTtml ? "Local TTML" : "Local";
        loading = false;
        remember(key, lines, source, providerRank(source));
        cacheWriter.path = cachePath(key);
        cacheWriter.save({
            version: 1,
            key: key,
            source: source,
            selectionScore: providerRank(source),
            lines: lines
        });
        seekRevision++;
    }
    function loadLocalLyricsFile(filePath) {
        if (!currentTrackKey || !filePath)
            return;
        let path = String(filePath);
        if (path.indexOf("file://") === 0) {
            try {
                path = decodeURIComponent(path.substring(7));
            } catch (e) {
                return;
            }
        }
        if (path.indexOf("/") !== 0)
            return;
        if (/\.ttml$|\.xml$/i.test(path) && hasExecPerm) {
            let loader = ttmlReader.createObject(root, {
                key: currentTrackKey,
                reqId: generation,
                command: ["python3", Qt.resolvedUrl("lyrics_ttml.py").toString().replace(/^file:\/\//, ""), path]
            });
            loader.running = true;
        } else {
            localReader.createObject(root, {
                key: currentTrackKey,
                reqId: generation,
                path: path
            });
        }
    }
    Component {
        id: localReader
        FileView {
            required property string key
            required property int reqId
            preload: true
            printErrors: false
            onLoaded: {
                if (key === root.currentTrackKey && reqId === root.generation)
                    root.loadLocalLyricsContent(text(), key);
                destroy();
            }
            onLoadFailed: destroy()
        }
    }
    Component {
        id: ttmlReader
        Process {
            required property string key
            required property int reqId
            stdout: StdioCollector {
                onStreamFinished: {
                    if (key !== root.currentTrackKey || reqId !== root.generation)
                        return;
                    let lines = [];
                    try {
                        lines = root.normalizeLyrics(JSON.parse(text));
                    } catch (e) {}
                    if (!lines.length)
                        return;
                    root.cancelRequests();
                    searchDelay.stop();
                    root.lyrics = lines;
                    root.displayedKey = key;
                    root.source = "Local TTML";
                    root.loading = false;
                    root.remember(key, lines, root.source, root.providerRank(root.source));
                    cacheWriter.path = root.cachePath(key);
                    cacheWriter.save({
                        version: 1,
                        key: key,
                        source: root.source,
                        selectionScore: root.providerRank(root.source),
                        lines: lines
                    });
                    root.seekRevision++;
                }
            }
            onExited: destroy()
        }
    }
}
