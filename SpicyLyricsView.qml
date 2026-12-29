pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Effects
import qs
import qs.reusables

Item {
    id: root
    clip: true
    visible: service.hasLyrics
    property var service: Lyrics
    readonly property bool effectsEnabled: GraphicsInfo.api !== GraphicsInfo.Software
    function s(value) {
        return typeof Scaler !== "undefined" ? Scaler.s(value) : value;
    }
    property real sideMargin: s(4)
    property real baseActiveFont: s(16)
    property real lineHeight: baseActiveFont * 1.4
    property real lineSpacing: baseActiveFont * .25
    readonly property real itemStep: lineHeight + lineSpacing
    property string alignment: "left"
    readonly property int effectiveHorizontalAlignment: alignment === "right" ? Text.AlignRight : (alignment === "center" || alignment === "middle") ? Text.AlignHCenter : Text.AlignLeft
    readonly property int effectiveTransformOrigin: alignment === "right" ? Item.Right : (alignment === "center" || alignment === "middle") ? Item.Center : Item.Left
    property int linesBehind: -1
    property int linesAfter: -1
    property int lyricsBehind: -1
    property int lyricsAfter: -1
    readonly property int effectiveLinesBehind: linesBehind >= 0 ? linesBehind : lyricsBehind
    readonly property int effectiveLinesAfter: linesAfter >= 0 ? linesAfter : lyricsAfter
    property real inactiveOpacity: -1
    property color activeLineColor: typeof ThemeBackend !== "undefined" ? ThemeBackend.mauve : "#ffffff"
    property color inactiveLineColor: typeof ThemeBackend !== "undefined" ? ThemeBackend.text : "#ffffff"
    property string fontFamily: typeof ThemeBackend !== "undefined" ? ThemeBackend.fontFamily : "sans-serif"
    property int fontWeight: Font.Bold
    property real centerRatio: .44
    readonly property real columnY: column.y
    readonly property real scrollCenterY: height * centerRatio - column.y
    readonly property int followDuration: 460
    property real maxInactiveBlur: s(6.83125)
    property real returnDelay: 4000
    property bool userScrolling: false
    property bool animate: false
    property bool _snapPending: true
    property real targetY: 0
    property real activeItemCenterY: 0
    readonly property bool isStatic: service.syncMode === "static"
    // Hold the vocal that ends last across each gap. Keep the intro dots,
    // and keep the source timestamps intact for word timing and seeking.
    readonly property var displayRows: {
        let result = [];
        let lastVocal = null;
        for (let line of service.lyrics) {
            if (line.interlude && lastVocal)
                continue;
            let row = {
                line: line,
                activeUntil: line.endTime
            };
            if (!line.static && !line.interlude) {
                if (lastVocal && line.time > lastVocal.activeUntil)
                    lastVocal.activeUntil = line.time;
                if (!lastVocal || row.activeUntil > lastVocal.activeUntil || (row.activeUntil === lastVocal.activeUntil && lastVocal.line.background && !line.background))
                    lastVocal = row;
            }
            result.push(row);
        }
        if (lastVocal)
            lastVocal.activeUntil = Infinity;
        return result;
    }
    function focusAt(position) {
        let previous = -1;
        let background = -1;
        for (let i = 0; i < displayRows.length; ++i) {
            let row = displayRows[i];
            if (row.line.time > position)
                break;
            if (row.line.static)
                continue;
            previous = i;
            if (position < row.activeUntil) {
                if (!row.line.background)
                    return i;
                if (background < 0)
                    background = i;
            }
        }
        return background >= 0 ? background : previous;
    }
    readonly property int focusedIndex: focusAt(service.currentPosition)
    // Give the scroll time to ease in while keeping the accent on song time.
    readonly property int scrollIndex: {
        if (!service.clockRunning || focusedIndex < 0)
            return focusedIndex;
        let row = displayRows[focusedIndex];
        let now = service.currentPosition;
        let ahead = now + followDuration / 2000 * service.playbackRate;
        // Stop at the first lead-line boundary to avoid skipping a short line.
        if (row && !row.line.background && now < row.activeUntil)
            ahead = Math.min(ahead, row.activeUntil);
        return focusAt(ahead);
    }
    readonly property real autoY: {
        let count = rows.count;
        if (isStatic)
            return s(12);
        let line = count > 0 ? lineAt(Math.max(0, scrollIndex)) : null;
        return height * centerRatio - (line ? line.y + line.height / 2 : lineHeight / 2);
    }
    function lineAt(index) {
        return rows.itemAt(index);
    }
    function clampY(y) {
        if (isStatic)
            return Math.max(Math.min(0, height - column.height - s(12)), Math.min(s(12), y));
        let center = height * centerRatio;
        return Math.max(center - column.height - lineHeight / 2, Math.min(center - lineHeight / 2 + s(24), y));
    }
    function scrollBy(delta) {
        _snapPending = false;
        initialSnapRelease.stop();
        userScrolling = true;
        animate = true;
        targetY = clampY(targetY + delta / 120 * itemStep * 1.5);
        returnTimer.restart();
    }
    function returnToPlayingLine() {
        returnTimer.stop();
        _snapPending = false;
        initialSnapRelease.stop();
        userScrolling = false;
        animate = true;
        targetY = autoY;
    }
    function seekToTimestamp(time) {
        let p = service.player;
        if (!p || !p.canSeek || !isFinite(time) || isStatic)
            return;
        p.position = time;
        service.noteSeek(time);
        returnToPlayingLine();
    }
    function follow() {
        if (!userScrolling) {
            animate = !_snapPending;
            targetY = autoY;
        }
    }
    function snapNow() {
        if (userScrolling)
            return;
        animate = false;
        targetY = autoY;
    }
    Timer {
        id: initialSnapRelease
        interval: 120
        running: true
        onTriggered: {
            if (!root.userScrolling) {
                root.animate = false;
                root.targetY = root.autoY;
            }
            root._snapPending = false;
        }
    }
    Component.onCompleted: {
        snapNow();
        Qt.callLater(function () {
            if (root && root._snapPending)
                root.snapNow();
        });
    }
    onAutoYChanged: follow()
    onWidthChanged: Qt.callLater(follow)
    onHeightChanged: follow()
    Connections {
        target: root.service
        function onLyricsChanged() {
            root._snapPending = true;
            root.animate = false;
            root.userScrolling = false;
            returnTimer.stop();
            initialSnapRelease.restart();
            Qt.callLater(function () {
                if (!root)
                    return;
                root.snapNow();
            });
        }
        function onSeekRevisionChanged() {
            if (!root.userScrolling) {
                root.animate = !root._snapPending;
                root.targetY = root.autoY;
            }
        }
    }
    Timer {
        id: returnTimer
        interval: root.returnDelay
        onTriggered: root.returnToPlayingLine()
    }
    WheelHandler {
        target: null
        acceptedDevices: PointerDevice.Mouse | PointerDevice.TouchPad
        onWheel: event => {
            let delta = event.pixelDelta.y || event.angleDelta.y;
            if (delta)
                root.scrollBy(event.pixelDelta.y ? delta * 2 : delta);
            event.accepted = true;
        }
    }
    DragHandler {
        id: drag
        target: null
        acceptedButtons: Qt.LeftButton
        property real start: 0
        onActiveChanged: {
            if (active) {
                root._snapPending = false;
                initialSnapRelease.stop();
                start = column.y;
                root.animate = false;
                root.userScrolling = true;
                root.targetY = start;
                returnTimer.stop();
            } else if (root.userScrolling) {
                root.animate = true;
                returnTimer.restart();
            }
        }
        onTranslationChanged: if (active)
            root.targetY = root.clampY(start + translation.y)
    }
    TapHandler {
        acceptedButtons: Qt.RightButton
        onTapped: root.returnToPlayingLine()
    }
    Item {
        id: content
        anchors.fill: parent
        layer.enabled: root.effectsEnabled
        layer.effect: MultiEffect {
            maskEnabled: true
            maskSource: edgeTexture
            maskThresholdMin: 0
            maskSpreadAtMin: 1
            maskThresholdMax: 1
            maskSpreadAtMax: 0
        }
        Column {
            id: column
            width: parent.width
            y: root.targetY
            spacing: root.lineSpacing
            onHeightChanged: if (root._snapPending) root.snapNow()
            Behavior on y {
                enabled: root.animate && !drag.active
                SmoothedAnimation {
                    velocity: -1
                    duration: root.userScrolling ? 320 : root.followDuration
                }
            }
            Repeater {
                id: rows
                model: root.displayRows
                delegate: SpicyLyricsLine {
                    required property var modelData
                    required property int index
                    objectName: "lyrics-line-" + index
                    viewport: root
                    line: modelData.line
                    activeUntil: modelData.activeUntil
                    lineIndex: index
                    width: column.width
                }
            }
        }
    }
    Rectangle {
        id: edgeMask
        visible: root.effectsEnabled
        width: root.width
        height: root.height
        gradient: Gradient {
            GradientStop {
                position: 0
                color: "transparent"
            }
            GradientStop {
                position: Math.min(.18, root.baseActiveFont / Math.max(1, root.height))
                color: "white"
            }
            GradientStop {
                position: 1 - Math.min(.18, root.baseActiveFont / Math.max(1, root.height))
                color: "white"
            }
            GradientStop {
                position: 1
                color: "transparent"
            }
        }
    }
    ShaderEffectSource {
        id: edgeTexture
        sourceItem: edgeMask
        hideSource: true
        visible: false
        live: true
    }
}
