import QtQuick
import QtQuick.Layouts
import qs
import "lyrics.js" as L

// Multi-source syllable/word-timed lyrics (LyricsPlus, AMLL TTML, LRCLIB Word, NetEase YRC)
// with fallback to the shell's native Lyrics service (NetEase, LRCLIB, local files).
Item {
    id: view
    required property var root
    property var plugin: null
    anchors.fill: parent
    clip: true

    function tr(key, fallback) {
        return plugin ? plugin.t(key, fallback) : fallback;
    }

    readonly property var player: root.targetPlayer
    readonly property string title: player ? String(player.trackTitle || "") : ""
    readonly property string artist: player ? String(player.trackArtist || "") : ""
    readonly property string album: player ? String(player.trackAlbum || "") : ""
    readonly property real length: player && player.length ? player.length : 0
    readonly property bool manual: root.manualKey !== "" && root.manualKey === Lyrics.currentTrackKey

    readonly property var shellResult: L.fromLines(Lyrics.hasLyrics ? Lyrics.lyrics : [])
    readonly property var shellLines: L.withInterludes(shellResult.lines)
    readonly property bool hasShellLines: shellLines.length > 0

    readonly property bool usingSyncedSource: !manual && amll.lines.length > 0
    readonly property var lines: usingSyncedSource ? amll.lines : shellLines
    readonly property int offsetMs: view.plugin ? Number(view.plugin.setting("offset", 0)) : 0
    readonly property int totalSources: amll.sources.length + (hasShellLines ? 1 : 0)

    readonly property string activeSourceLabel: {
        if (manual) return view.tr("source_local", "Local file");
        if (usingSyncedSource) {
            let label = amll.provider;
            if (view.totalSources > 1) label += " (" + (amll.selectedIndex + 1) + "/" + view.totalSources + ")";
            return label;
        }
        if (hasShellLines) {
            let base = view.tr("source_shell", "Synced LRC");
            if (amll.sources.length > 0) base += " (" + view.totalSources + "/" + view.totalSources + ")";
            return base;
        }
        return "";
    }

    readonly property bool isShowing: Boolean(view.root && view.root.active && view.root.bottomSectionSwitch && view.root.bottomSectionSwitch.currentIndex === 2)
    property bool _pendingLoad: false
    property real _lastRawPos: -1
    property double _lastPollMs: 0
    property real position: (player && player.position !== undefined && !isNaN(player.position)) ? player.position : (Lyrics.currentPosition || 0)

    function syncPositionFromPlayer() {
        if (!view.player) return;
        if (typeof view.player.positionChanged === "function") {
            view.player.positionChanged();
        }
        if (view.player.position !== undefined && !isNaN(view.player.position)) {
            view._lastRawPos = view.player.position;
            view.position = view.player.position;
        }
    }

    function reload() {
        if (!view.isShowing) {
            view._pendingLoad = true;
            debounce.stop();
            return;
        }
        view._pendingLoad = false;
        debounce.restart();
    }
    function loadNow() {
        debounce.stop();
        if (view.title === "") {
            view._pendingLoad = false;
            return;
        }
        if (!view.isShowing) {
            view._pendingLoad = true;
            return;
        }
        view._pendingLoad = false;
        amll.load(view.title, view.artist, view.album, view.length);
    }
    function adjustOffset(deltaMs) {
        if (!view.plugin) return;
        let next = Math.max(-5000, Math.min(5000, Math.round(view.offsetMs + deltaMs)));
        view.plugin.setSetting("offset", next);
    }

    onIsShowingChanged: {
        if (view.isShowing) {
            view.syncPositionFromPlayer();
            if (view._pendingLoad) view.loadNow();
        }
    }

    onTitleChanged: {
        view._lastRawPos = -1;
        amll.load("", "", "", 0);
        reload();
    }
    onArtistChanged: reload()
    onLengthChanged: reload()
    onPluginChanged: loadNow()
    Component.onCompleted: {
        syncPositionFromPlayer();
        loadNow();
    }

    Timer {
        id: debounce
        interval: 350
        onTriggered: {
            if (view.isShowing) amll.load(view.title, view.artist, view.album, view.length);
            else view._pendingLoad = true;
        }
    }

    LyricsSource {
        id: amll
        plugin: view.plugin
    }

    // Smooth monotonic 144Hz clock that syncs to MPRIS without snapping backwards on stale polls
    FrameAnimation {
        running: view.isShowing && view.player !== null && view.player.isPlaying
        onTriggered: {
            const now = Date.now();
            if (now - view._lastPollMs >= 150) {
                view._lastPollMs = now;
                if (typeof view.player.positionChanged === "function") {
                    view.player.positionChanged();
                }
            }
            const real = view.player.position;
            const rate = (view.player.rate && view.player.rate > 0) ? view.player.rate : 1.0;
            const dt = Math.min(0.1, Math.max(0, frameTime));
            const guess = view.position + dt * rate;

            if (typeof real === "number" && isFinite(real)) {
                if (Math.abs(real - view._lastRawPos) > 0.0005) {
                    // Player reported a fresh position update
                    view._lastRawPos = real;
                    const drift = real - guess;
                    if (Math.abs(drift) > 0.45) {
                        // Seek / large jump
                        view.position = real;
                    } else {
                        view.position = guess + drift * 0.25;
                    }
                } else {
                    // Player has not emitted a new position yet — keep running smoothly forward
                    view.position = guess;
                }
            } else {
                view.position = guess;
            }
        }
    }

    Connections {
        target: view.player
        enabled: view.isShowing && view.player !== null && !view.player.isPlaying
        function onPositionChanged() {
            view.syncPositionFromPlayer();
        }
    }

    LyricsPane {
        id: lyricsPane
        anchors.fill: parent
        visible: view.lines.length > 0
        active: view.isShowing
        lines: view.lines
        time: view.position + view.offsetMs / 1000
        size: view.root.s(18)
        sideMargin: view.root.s(4)
        lineSpacing: Math.max(view.root.s(6), size * 0.35)
        family: ThemeBackend.fontFamily
        bright: ThemeBackend.text
        accent: Festive.decorations ? Festive.red : (ThemeBackend.mauve || view.root.dynamicTextColor)
        glow: view.plugin ? Boolean(view.plugin.setting("glow", true)) : true
        blur: view.plugin ? Boolean(view.plugin.setting("blur", false)) : false
        bounce: view.plugin ? Boolean(view.plugin.setting("bounce", true)) : true
        onSeek: seconds => {
            const p = view.player || Lyrics.player || MprisController.activePlayer;
            if (!p || !p.canSeek) return;
            const target = Math.max(0, seconds - view.offsetMs / 1000);
            p.position = target;
            view.position = target;
            Lyrics.noteSeek(target);
            MprisController.livePosition = target;
        }
    }

    // Subtle bottom-right HUD: source switcher + inline offset adjustment on hover
    Rectangle {
        id: hudPill
        z: 10
        anchors.right: parent.right
        anchors.bottom: parent.bottom
        anchors.rightMargin: view.root.s(4)
        anchors.bottomMargin: view.root.s(4)
        height: view.root.s(24)
        width: hudRow.implicitWidth + view.root.s(14)
        radius: height / 2
        color: Qt.alpha(ThemeBackend.surface0, hudHover.hovered ? 0.94 : 0.72)
        visible: view.lines.length > 0 && view.activeSourceLabel !== ""
        opacity: (hudHover.hovered || view.offsetMs !== 0 || lyricsPane.userScrolling) ? 0.96 : 0.52
        Behavior on opacity { NumberAnimation { duration: 200 } }
        Behavior on width { NumberAnimation { duration: 220; easing.type: Easing.OutCubic } }

        HoverHandler { id: hudHover }

        Row {
            id: hudRow
            anchors.centerIn: parent
            spacing: view.root.s(6)

            // wave: visible "jump back to the live line" affordance. Scrolling
            // the lyrics away from the active line was previously only
            // recoverable via an undiscoverable right-click or a silent
            // 4s idle timeout - this makes it a one-click, obvious action.
            Rectangle {
                id: syncBtn
                anchors.verticalCenter: parent.verticalCenter
                visible: lyricsPane.userScrolling
                radius: height / 2
                height: view.root.s(18)
                width: syncRow.implicitWidth + view.root.s(10)
                color: Qt.alpha(ThemeBackend.mauve, syncMa.containsMouse ? 0.92 : 0.74)

                Row {
                    id: syncRow
                    anchors.centerIn: parent
                    spacing: view.root.s(3)

                    Text {
                        anchors.verticalCenter: parent.verticalCenter
                        text: "⟲"
                        font.pixelSize: view.root.s(11)
                        color: ThemeBackend.base
                    }
                    Text {
                        anchors.verticalCenter: parent.verticalCenter
                        text: view.tr("back_to_line", "Sync")
                        font.family: ThemeBackend.fontFamily
                        font.weight: Font.DemiBold
                        font.pixelSize: view.root.s(10)
                        color: ThemeBackend.base
                    }
                }

                MouseArea {
                    id: syncMa
                    anchors.fill: parent
                    anchors.margins: -2
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: lyricsPane.returnToPlayingLine()
                }
            }

            // Inline offset controls (shown on hover or when non-zero)
            Row {
                id: offsetGroup
                anchors.verticalCenter: parent.verticalCenter
                spacing: view.root.s(4)
                visible: hudHover.hovered || view.offsetMs !== 0

                Text {
                    text: "−"
                    font.family: ThemeBackend.fontFamily
                    font.weight: Font.Bold
                    font.pixelSize: view.root.s(12)
                    color: minusMa.containsMouse ? ThemeBackend.mauve : ThemeBackend.subtext0
                    MouseArea {
                        id: minusMa
                        anchors.fill: parent
                        anchors.margins: -3
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: view.adjustOffset(-100)
                    }
                }

                Text {
                    text: (view.offsetMs > 0 ? "+" : "") + view.offsetMs + "ms"
                    font.family: ThemeBackend.fontFamily
                    font.weight: Font.DemiBold
                    font.pixelSize: view.root.s(10)
                    color: view.offsetMs !== 0 ? ThemeBackend.mauve : ThemeBackend.subtext0
                    MouseArea {
                        anchors.fill: parent
                        cursorShape: Qt.PointingHandCursor
                        onClicked: if (view.plugin) view.plugin.setSetting("offset", 0)
                    }
                }

                Text {
                    text: "+"
                    font.family: ThemeBackend.fontFamily
                    font.weight: Font.Bold
                    font.pixelSize: view.root.s(12)
                    color: plusMa.containsMouse ? ThemeBackend.mauve : ThemeBackend.subtext0
                    MouseArea {
                        id: plusMa
                        anchors.fill: parent
                        anchors.margins: -3
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: view.adjustOffset(100)
                    }
                }

                Rectangle {
                    anchors.verticalCenter: parent.verticalCenter
                    width: 1
                    height: view.root.s(10)
                    color: Qt.alpha(ThemeBackend.overlay0, 0.45)
                }
            }

            // Source indicator & 1-click cycle button
            Item {
                anchors.verticalCenter: parent.verticalCenter
                implicitWidth: srcRow.implicitWidth
                implicitHeight: srcRow.implicitHeight

                Row {
                    id: srcRow
                    anchors.centerIn: parent
                    spacing: view.root.s(4)

                    Text {
                        anchors.verticalCenter: parent.verticalCenter
                        text: amll.loading ? "󰔟" : "󰝚"
                        font.family: ThemeBackend.iconFont
                        font.pixelSize: view.root.s(11)
                        color: view.usingSyncedSource ? ThemeBackend.mauve : ThemeBackend.subtext0
                    }

                    Text {
                        anchors.verticalCenter: parent.verticalCenter
                        text: view.activeSourceLabel
                        font.family: ThemeBackend.fontFamily
                        font.weight: Font.DemiBold
                        font.pixelSize: view.root.s(10)
                        color: srcMa.containsMouse && view.totalSources > 1 ? ThemeBackend.text : ThemeBackend.subtext0
                    }
                }

                MouseArea {
                    id: srcMa
                    anchors.fill: parent
                    anchors.margins: -3
                    hoverEnabled: true
                    cursorShape: (!view.manual && view.totalSources > 1) ? Qt.PointingHandCursor : Qt.ArrowCursor
                    onClicked: {
                        if (!view.manual && view.totalSources > 1) {
                            amll.nextSource(view.hasShellLines);
                        }
                    }
                }
            }
        }
    }

    ColumnLayout {
        anchors.centerIn: parent
        spacing: view.root.s(6)
        visible: view.lines.length === 0

        Text {
            Layout.alignment: Qt.AlignHCenter
            text: "󰎈"
            font.family: ThemeBackend.iconFont
            font.pixelSize: view.root.s(28)
            color: view.root.dynamicTextColor
            opacity: 0.75
        }
        Text {
            Layout.alignment: Qt.AlignHCenter
            text: !view.title ? I18n.t("music.nothing_playing") : (Lyrics.loading || amll.loading ? I18n.t("music.searching_lyrics") : I18n.t("music.no_lyrics"))
            font.family: ThemeBackend.fontFamily
            font.weight: Font.DemiBold
            font.pixelSize: view.root.s(12)
            color: ThemeBackend.subtext0
        }
    }
}
