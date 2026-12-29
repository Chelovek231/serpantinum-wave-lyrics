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
    readonly property var _pluginSettings: plugin ? plugin.settings : null
    readonly property bool hasMediaPerm: !plugin || !plugin.permissions || plugin.permissions.has("media")
    readonly property bool hasNetworkPerm: !plugin || !plugin.permissions || plugin.permissions.has("network")
    readonly property bool hasExecPerm: !plugin || !plugin.permissions || plugin.permissions.has("exec")
    readonly property string preferredProvider: {
        let s = _pluginSettings;
        if (s && s.preferredProvider !== undefined && s.preferredProvider !== null && String(s.preferredProvider) !== "") {
            return String(s.preferredProvider);
        }
        return plugin ? String(plugin.setting("preferredProvider", "auto") || "auto") : "auto";
    }

    property int subscribers: 0
    property var customPlayer: null
    readonly property var player: hasMediaPerm ? (customPlayer || MprisController.activePlayer) : null
    readonly property bool isMediaActive: !!player && trackTitle !== "" && player.playbackState !== MprisPlaybackState.Stopped
    readonly property string trackTitle: player ? String(player.trackTitle || "") : ""
    readonly property string trackArtist: player ? String(player.trackArtist || "") : ""
    readonly property real duration: player ? Math.max(0, Number(player.length) || 0) : 0
    readonly property string currentTrackKey: player && trackTitle ? JSON.stringify([trackTitle, trackArtist, String(player.trackAlbum || "")]) : ""
    property real stableDuration: 0
    property bool durationSettled: false
    property real _lastObservedDuration: 0
    property string _durationKey: ""
    property real _retriedDuration: 0
    property int _durationRetries: 0
    property bool _pendingDurationRetry: false
    property bool _searchedCurrentTrack: false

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
    property string lyricsPlusBaseUrl: "https://lyricsplus.binimum.org/v2/lyrics/get"
    property string qqMusicBaseUrl: "https://c.y.qq.com"
    property string qqMusicApiUrl: "https://u.y.qq.com/cgi-bin/musicu.fcg"
    property string kuwoSearchBaseUrl: "https://search.kuwo.cn"
    property string kuwoLyricBaseUrl: "https://m.kuwo.cn"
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
        if (player && typeof player.positionChanged === "function")
            player.positionChanged();
        syncPosition(true);
        triggerSearch();
    }
    function unsubscribe() {
        subscribers = Math.max(0, subscribers - 1);
        if (!subscribers) {
            searchDelay.stop();
            if (activeSession) {
                _searchedCurrentTrack = false;
                lastAttempt = 0;
            }
            cancelRequests();
            loading = false;
        }
    }
    function normalizeLyrics(lines) {
        return Codec.normalize(lines, stableDuration);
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
        currentPosition = Math.max(0, duration > anchorPosition ? Math.min(duration, p) : p);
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
    function _resetDurationStability() {
        durationSettleTimer.stop();
        _durationKey = currentTrackKey;
        _lastObservedDuration = duration;
        stableDuration = 0;
        durationSettled = false;
        _retriedDuration = 0;
        _durationRetries = 0;
        _pendingDurationRetry = false;
        if (currentTrackKey && duration > 0)
            durationSettleTimer.restart();
    }
    function _maybeRetryWithSettledDuration() {
        if (!durationSettled || stableDuration <= 0 || hasLyrics || !automaticLookupEnabled || subscribers <= 0 || !currentTrackKey)
            return false;
        if (_durationRetries >= 2 || Math.abs(stableDuration - _retriedDuration) < 5)
            return false;
        _pendingDurationRetry = false;
        _retriedDuration = stableDuration;
        _durationRetries++;
        lastAttempt = 0;
        Qt.callLater(root.beginSearch);
        return true;
    }
    Timer {
        id: durationSettleTimer
        interval: 3000
        onTriggered: {
            if (!root.currentTrackKey || root.duration <= 0)
                return;
            root.stableDuration = root.duration;
            root.durationSettled = true;
            if (!root.hasLyrics && root.subscribers > 0 && root.automaticLookupEnabled) {
                if (root.activeSession)
                    root._pendingDurationRetry = true;
                else
                    root._maybeRetryWithSettledDuration();
            }
        }
    }
    onCurrentTrackKeyChanged: {
        if (_durationKey !== currentTrackKey)
            _resetDurationStability();
        triggerSearch();
    }
    onDurationChanged: {
        if (!currentTrackKey) {
            durationSettleTimer.stop();
            return;
        }
        if (_durationKey !== currentTrackKey) {
            _resetDurationStability();
            return;
        }
        if (Math.abs(duration - _lastObservedDuration) < 0.25)
            return;
        _lastObservedDuration = duration;
        if (duration <= 0) {
            stableDuration = 0;
            durationSettled = false;
            durationSettleTimer.stop();
            return;
        }
        // Leave duration out of matching while the player is still buffering a growing length.
        stableDuration = 0;
        durationSettled = false;
        durationSettleTimer.restart();
    }
    onPlayerChanged: {
        seekGuardUntil = 0;
        if (_durationKey !== currentTrackKey)
            _resetDurationStability();
        syncPosition(true);
        triggerSearch();
    }
    Component.onCompleted: {
        if (currentTrackKey)
            _resetDurationStability();
    }

    onHasNetworkPermChanged: {
        if (!hasNetworkPerm) {
            if (activeSession) {
                _searchedCurrentTrack = false;
                lastAttempt = 0;
            }
            cancelRequests();
            loading = false;
        } else if (subscribers > 0 && currentTrackKey) {
            _searchedCurrentTrack = false;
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
    onPreferredProviderChanged: {
        if (source.indexOf("Local") === 0)
            return;
        cancelRequests();
        displayedKey = "";
        lyrics = [];
        source = "";
        loading = false;
        lastAttempt = 0;
        _searchedCurrentTrack = false;
        if (subscribers > 0 && currentTrackKey) {
            triggerSearch();
        }
    }
    Component.onDestruction: {
        durationSettleTimer.stop();
        cancelRequests();
    }

    function cancelRequests() {
        generation++;
        activeSession = null;
        deadline.stop();
        preferredGraceTimer.stop();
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
            _searchedCurrentTrack = false;
            seekGuardUntil = 0;
            syncPosition(true);
            seekRevision++;
        }
        if (subscribers <= 0 || !currentTrackKey)
            return;
        if (hasLyrics) {
            let needsUpgrade = preferredProvider !== "auto"
                    ? (source !== preferredProvider)
                    : (quality(lyrics) < 3);
            if (automaticLookupEnabled && needsUpgrade && !_searchedCurrentTrack && source.indexOf("Local") !== 0 && !activeSession)
                searchDelay.restart();
            return;
        }
        if (loading || _searchedCurrentTrack || Date.now() - lastAttempt < 30000)
            return;
        searchDelay.restart();
    }
    Timer {
        id: searchDelay
        interval: 70
        onTriggered: root.beginSearch()
    }
    Timer {
        id: preferredGraceTimer
        interval: 3500
        onTriggered: {
            let session = root.activeSession;
            if (!session || !root.valid(session))
                return;
            session.graceExpired = true;
            if (session.bestFallback && !session.provider) {
                let fb = session.bestFallback;
                session.bestFallback = null;
                root._applyWinningResult(session, fb.lines, fb.provider, fb.mode, fb.rank, fb.score);
            }
        }
    }
    Timer {
        id: deadline
        interval: 12000
        onTriggered: {
            let session = root.activeSession;
            if (session && session.bestFallback && !session.provider) {
                let fb = session.bestFallback;
                session.bestFallback = null;
                root._applyWinningResult(session, fb.lines, fb.provider, fb.mode, fb.rank, fb.score);
            }
            root.cancelRequests();
            root.loading = false;
            if (!root.hasLyrics)
                root._searchedCurrentTrack = false;
            if (root._pendingDurationRetry)
                root._maybeRetryWithSettledDuration();
        }
    }
    function _cacheKey(key) {
        return preferredProvider === "auto" ? key : (preferredProvider + "\u0000" + key);
    }
    function remember(key, lines, provider, score) {
        let mk = _cacheKey(key);
        memoryCache[mk] = {
            lines: lines,
            source: provider,
            selectionScore: score
        };
        cacheOrder = cacheOrder.filter(k => k !== mk).concat([mk]);
        while (cacheOrder.length > 48) {
            let oldest = cacheOrder[0];
            cacheOrder = cacheOrder.slice(1);
            delete memoryCache[oldest];
        }
    }
    function cachePath(key) {
        let pref = preferredProvider === "auto" ? "" : (preferredProvider.replace(/[^A-Za-z0-9_-]/g, "") + "-");
        return Caching.getCacheDir("lyrics") + "/spicy-v1-" + pref + Qt.md5(key) + ".json";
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
        case "LyricsPlus":
            return 95;
        case "AMLL":
            return 90;
        case "NetEase":
            return 80;
        case "lrc.red":
            return 70;
        case "QQ Music":
            return 65;
        case "LRCLIB":
            return 60;
        case "KuWo":
            return 55;
        default:
            return 50;
        }
    }
    function _applyWinningResult(session, lines, provider, mode, rank, score) {
        session.quality = mode;
        session.providerRank = rank;
        session.candidateScore = score;
        session.provider = provider;
        lyrics = lines;
        source = provider;
        loading = false;
        let pref = session.preferred || "auto";
        if (pref !== "auto" && provider === pref)
            preferredGraceTimer.stop();
        // Never poison the preferred provider's cache with a temporary fallback result.
        let isPreferredFallback = pref !== "auto" && provider !== pref && provider.indexOf("Local") !== 0;
        if (!isPreferredFallback) {
            remember(session.key, lines, provider, score);
            cacheWriter.path = cachePath(session.key);
            cacheWriter.save({
                version: 1,
                key: session.key,
                source: provider,
                selectionScore: score,
                lines: lines
            });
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
        let score = Codec.candidateScore(lines, details, rank, session.durationSec);
        let pref = session.preferred || "auto";
        let isPref = pref !== "auto" && provider === pref;
        let prevIsPref = pref !== "auto" && session.provider === pref;

        if (session.provider === "Local" || session.provider === "Local TTML")
            return false;

        // If user picked a specific preferred provider and it is still in flight
        // (within the grace window), hold non-preferred results as fallbacks.
        if (pref !== "auto" && !isPref && !session.done[pref] && !session.graceExpired && !prevIsPref) {
            let fb = session.bestFallback;
            if (!fb || mode > fb.mode || (mode === fb.mode && score > fb.score + .5)) {
                session.bestFallback = { lines: lines, provider: provider, mode: mode, rank: rank, score: score };
            }
            return false;
        }

        let accepted = false;
        if (isPref && mode >= 1) {
            accepted = !prevIsPref || mode > session.quality || (mode === session.quality && score > session.candidateScore + .5);
        } else if (prevIsPref && session.quality >= 1) {
            accepted = false;
        } else {
            accepted = mode > session.quality || (mode === session.quality && score > session.candidateScore + .5);
        }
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
        _applyWinningResult(session, lines, provider, mode, rank, score);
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
            preferred: preferredProvider,
            title: Match.cleanString(trackTitle),
            artist: Match.cleanString(trackArtist),
            album: String(player.trackAlbum || ""),
            rawTitle: trackTitle,
            rawArtist: trackArtist,
            durationSec: stableDuration,
            quality: 0,
            providerRank: 0,
            candidateScore: 0,
            provider: "",
            bestFallback: null,
            graceExpired: false,
            started: {},
            done: {}
        };
        activeSession = session;
        providerDiagnostics = ({});
        loading = automaticLookupEnabled;
        let saved = memoryCache[_cacheKey(session.key)];
        if (saved && (session.preferred === "auto" || saved.source === session.preferred || String(saved.source || "").indexOf("Local") === 0)) {
            lyrics = saved.lines;
            source = saved.source;
            session.quality = quality(saved.lines);
            session.providerRank = providerRank(saved.source);
            session.provider = saved.source || "";
            session.candidateScore = Codec.finite(saved.selectionScore)
                    ? saved.selectionScore
                    : Codec.candidateScore(saved.lines, null, session.providerRank, session.durationSec);
            loading = false;
            let needsUpgrade = session.preferred === "auto" && session.quality < 3 && source.indexOf("Local") !== 0;
            if (automaticLookupEnabled && needsUpgrade) {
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
            preferredGraceTimer.stop();
            return;
        }
        _searchedCurrentTrack = true;
        if (session.preferred !== "auto")
            preferredGraceTimer.restart();
        else
            preferredGraceTimer.stop();
        // Request order follows provider priority, so the most trusted feed is
        // already in flight while lower-ranked fallbacks are still queued.
        let jobs = [
            ["Qobuzify", s => fetchQobuzify(s)],
            ["LyricsPlus", s => fetchLyricsPlus(s)],
            ["AMLL", s => fetchAmll(s)],
            ["NetEase", s => fetchNetEase(s, false)],
            ["lrc.red", s => fetchLrcRed(s)],
            ["LRCLIB", s => fetchLrclib(s)],
            ["QQ Music", s => fetchQQMusic(s)],
            ["KuWo", s => fetchKuWo(s)]
        ];
        if (session.preferred !== "auto") {
            jobs.sort((a, b) => (a[0] === session.preferred ? -1 : b[0] === session.preferred ? 1 : 0));
        }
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
        // If the preferred provider finished without returning lyrics, promote the best held fallback right away
        if (session.preferred !== "auto" && provider === session.preferred) {
            preferredGraceTimer.stop();
            if (session.provider !== session.preferred && session.bestFallback) {
                let fb = session.bestFallback;
                session.bestFallback = null;
                _applyWinningResult(session, fb.lines, fb.provider, fb.mode, fb.rank, fb.score);
            }
        }
        let names = Object.keys(session.started);
        for (let i = 0; i < names.length; ++i)
            if (!session.done[names[i]])
                return;
        loading = false;
        deadline.stop();
        preferredGraceTimer.stop();
        activeSession = null;
        if (!hasLyrics)
            _searchedCurrentTrack = false;
        if (_pendingDurationRetry)
            _maybeRetryWithSettledDuration();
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
            xhr.setRequestHeader("Content-Type", options.contentType || "application/x-www-form-urlencoded");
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
            let lines = Codec.parse(raw, session.durationSec);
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
                ? Codec.parseLyricsfile(record.lyricsfile, session.durationSec)
                : [];
        if (!lines.length && raw)
            lines = Codec.parse(raw, session.durationSec);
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
        offer(session, lines, "LRCLIB", {match: match});
        return true;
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
                lines = Codec.parseQobuzify(data.lyrics, session.durationSec);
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
                let lines = Codec.parseTtml(doc && doc.data ? doc.data.lyrics : "", session.durationSec);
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
                let lines = Codec.parseTtml(text, session.durationSec);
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
    function fetchLyricsPlus(session) {
        let url = lyricsPlusBaseUrl
            + "?title=" + encodeURIComponent(session.title)
            + "&artist=" + encodeURIComponent(session.artist)
            + "&source=apple,lyricsplus,musixmatch-word,musixmatch,spotify";
        if (session.durationSec > 0)
            url += "&duration=" + Math.round(session.durationSec);
        request(session, url, function (data, status) {
            let lines = data ? Codec.parseLyricsPlus(data, session.durationSec) : [];
            let match = Match.MIN_ACCEPT_SCORE + 12;
            if (data && data.metadata) {
                let metaDur = Number(data.metadata.duration || 0);
                if (metaDur > 1000) metaDur = metaDur / 1000;
                if (data.metadata.title || data.metadata.artist) {
                    match = Match.scoreCandidateMatch(
                        data.metadata.title || session.title,
                        data.metadata.artist || session.artist,
                        metaDur,
                        data.metadata.album || "",
                        session
                    );
                }
            }
            diagnose(session, "LyricsPlus", {
                stage: "lyrics",
                httpStatus: status,
                match: match,
                mode: !lines.length ? "none" : quality(lines) === 3 ? "word" : "line",
                lines: lines.length,
                wordLines: lines.filter(x => x.words.length > 0).length
            });
            if (lines.length && match >= Match.MIN_ACCEPT_SCORE)
                offer(session, lines, "LyricsPlus", {match: match});
            finish(session, "LyricsPlus");
        });
    }
    function fetchQQMusic(session) {
        let query = (session.artist + " " + session.title).trim();
        let url = qqMusicBaseUrl + "/soso/fcgi-bin/client_search_cp?w=" + encodeURIComponent(query) + "&format=json&n=8";
        request(session, url, function (data, status) {
            let list = (data && data.data && data.data.song && Array.isArray(data.data.song.list)) ? data.data.song.list : [];
            let picked = Match.pickBestQQSong(list, session);
            if (!picked) {
                diagnose(session, "QQ Music", {stage: "search", httpStatus: status, matched: false});
                finish(session, "QQ Music");
                return;
            }
            let payload = JSON.stringify({
                comm: {ct: 24, cv: 0},
                req_0: {
                    module: "music.musichallSong.PlayLyricInfo",
                    method: "GetPlayLyricInfo",
                    param: {songMID: picked.song.songmid, lyric: 1, trans: 0, roma: 0, qrc: 0, crypt: 0}
                }
            });
            request(session, qqMusicApiUrl, function (doc, st) {
                let raw = (doc && doc.req_0 && doc.req_0.data && doc.req_0.data.lyric) ? doc.req_0.data.lyric : "";
                let lines = raw ? Codec.parseQQ(raw, session.durationSec) : [];
                diagnose(session, "QQ Music", {
                    stage: "lrc",
                    httpStatus: st,
                    match: picked.score,
                    mode: !lines.length ? "none" : quality(lines) === 3 ? "word" : "line",
                    lines: lines.length,
                    wordLines: lines.filter(x => x.words.length > 0).length
                });
                if (lines.length)
                    offer(session, lines, "QQ Music", {match: picked.score});
                finish(session, "QQ Music");
            }, {method: "POST", body: payload, contentType: "application/json"});
        });
    }
    function fetchKuWo(session) {
        let query = (session.artist + " " + session.title).trim();
        let url = kuwoSearchBaseUrl + "/r.s?all=" + encodeURIComponent(query) + "&ft=music&rformat=json&encoding=utf8&rn=8&pn=0";
        request(session, url, function (rawText, status) {
            let picked = Match.pickBestKuWoSong(rawText, session);
            if (!picked) {
                diagnose(session, "KuWo", {stage: "search", httpStatus: status, matched: false});
                finish(session, "KuWo");
                return;
            }
            let lyricUrl = kuwoLyricBaseUrl + "/newh5/singles/songinfoandlrc?musicId=" + encodeURIComponent(picked.song.id);
            request(session, lyricUrl, function (doc, st) {
                let lrclist = (doc && doc.data && Array.isArray(doc.data.lrclist)) ? doc.data.lrclist : [];
                let lines = Codec.parseKuWo(lrclist, session.durationSec);
                diagnose(session, "KuWo", {
                    stage: "lrc",
                    httpStatus: st,
                    match: picked.score,
                    mode: !lines.length ? "none" : quality(lines) === 3 ? "word" : "line",
                    lines: lines.length,
                    wordLines: lines.filter(x => x.words.length > 0).length
                });
                if (lines.length)
                    offer(session, lines, "KuWo", {match: picked.score});
                finish(session, "KuWo");
            });
        }, {text: true});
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
                        let cachedSource = data.source || "Cache";
                        let matchesPreferred = session.preferred === "auto" || cachedSource === session.preferred || cachedSource.indexOf("Local") === 0;
                        let lines = matchesPreferred ? root.normalizeLyrics(data.lines) : [];
                        if (lines.length) {
                            root.lyrics = lines;
                            root.source = cachedSource;
                            session.quality = root.quality(lines);
                            session.providerRank = root.providerRank(root.source);
                            session.provider = root.source;
                            session.candidateScore = Codec.finite(data.selectionScore)
                                    ? data.selectionScore
                                    : Codec.candidateScore(lines, null, session.providerRank, session.durationSec);
                            root.loading = false;
                            root.remember(session.key, lines, root.source, session.candidateScore);
                            let needsUpgrade = session.preferred === "auto" && session.quality < 3 && root.source.indexOf("Local") !== 0;
                            if (needsUpgrade)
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
        let lines = isTtml ? Codec.parseTtml(content, stableDuration) : Codec.parse(content, stableDuration);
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
