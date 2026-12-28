pragma ComponentBehavior: Bound
import QtQuick
import "LyricsMotion.js" as Motion

Item {
    id: root
    required property var fragment
    required property var lineView
    readonly property var viewport: lineView?.viewport ?? null
    readonly property var service: lineView?.service ?? null
    readonly property real position: service?.currentPosition ?? 0
    readonly property real lineEnd: lineView?.line?.endTime ?? 0
    readonly property real fontSize: lineView?.fontSize ?? 1
    readonly property bool singing: !!lineView?.active && position < lineEnd
    readonly property real wordPosition: Math.min(position, lineEnd)
    readonly property bool isReading: singing && wordPosition >= fragment.time && wordPosition < fragment.endTime
    visible: !!viewport && !!service
    // A short final timestamp needs time to show its sweep without shifting
    // the next line's onset.
    readonly property real revealEnd: fragment.lastWord && fragment.time <= lineEnd ? Math.max(fragment.endTime, fragment.time + .12) : fragment.endTime
    readonly property color accentColor: viewport?.activeLineColor ?? "transparent"
    readonly property real highlightOpacity: lineView?.line && !lineView.isStatic && position >= lineView.line.time && position >= fragment.time && fragment.time <= lineEnd ? 1 : 0
    readonly property real baseOpacity: {
        if (!lineView)
            return 0;
        let unlit = lineView.restOpacity * lineView.unlitOpacity;
        if (lineView.active)
            return unlit;
        if (lineView.sung)
            return unlit + (1 - unlit) * smoothStep((position - lineView.activeUntil) / .2);
        return lineView.unlitOpacity;
    }
    function smoothStep(value) {
        let x = Motion.clamp(value, 0, 1);
        return x * x * (3 - 2 * x);
    }
    readonly property real fragmentProgress: Motion.progress(wordPosition, fragment.time, fragment.endTime)
    readonly property real p: position < lineEnd ? fragmentProgress : 1
    readonly property real revealProgress: highlightOpacity > 0 ? Motion.progress(position, fragment.time, revealEnd) : 0
    readonly property real fillProgress: Motion.clamp((revealProgress * fragment.wordWidth - fragment.wordOffset) / fragment.width, 0, 1)
    readonly property bool fullyLit: revealProgress >= 1 || fillProgress >= 1
    property real visualScale: .95
    property real visualY: .01
    property var scaleState: ({
            value: .95,
            velocity: 0
        })
    property var yState: ({
            value: .01,
            velocity: 0
        })
    property int revision: -1
    property double lastFrame: 0
    property bool settling: false
    function update(dt, reset) {
        let state = Motion.energize(Motion.sample(p, "word"), false);
        // Slow the lift and return with near-critical damping. The colour
        // fill still follows the playback clock directly.
        scaleState = Motion.spring(reset ? null : scaleState, state.scale, 1.25, .9, dt);
        yState = Motion.spring(reset ? null : yState, state.y, 1.25, .93, dt);
        visualScale = scaleState.value;
        visualY = yState.value;
        settling = Math.abs(visualScale - state.scale) > .0005 || Math.abs(yState.value - state.y) > .0001;
    }
    Component.onCompleted: {
        revision = service?.seekRevision ?? -1;
        update(0, true);
    }
    Connections {
        target: root.service
        enabled: !!root.service && !root.service.clockRunning
        function onCurrentPositionChanged() {
            root.update(0, true);
        }
    }
    Connections {
        target: root.service
        function onSeekRevisionChanged() {
            root.revision = root.service?.seekRevision ?? -1;
            root.update(0, true);
        }
    }
    FrameAnimation {
        running: root.visible && (root.service?.clockRunning && root.singing || root.settling)
        onTriggered: {
            let now = Date.now(), dt = root.lastFrame ? (now - root.lastFrame) / 1000 : 1 / 60;
            root.lastFrame = now;
            let revision = root.service?.seekRevision ?? -1;
            root.update(dt, root.revision !== revision);
            root.revision = revision;
        }
    }
    Item {
        id: glyph
        width: root.width
        height: root.height
        y: root.visualY * root.fontSize
        scale: root.visualScale
        Text {
            id: baseText
            anchors.fill: parent
            text: root.fragment.text
            textFormat: Text.PlainText
            font.family: root.viewport?.fontFamily ?? ""
            font.pixelSize: root.fontSize
            font.weight: root.viewport?.fontWeight ?? Font.Normal
            color: root.fullyLit ? root.accentColor : (root.viewport?.inactiveLineColor ?? "transparent")
            opacity: root.fullyLit ? 1 : root.baseOpacity
        }
        Item {
            // Paint completed words directly with the accent. Only the
            // in-progress sweep needs a second, clipped text item.
            x: root.fragment.rtl ? root.width - width : 0
            width: root.width * root.fillProgress
            height: root.height
            clip: true
            visible: root.fillProgress > 0 && !root.fullyLit
            Text {
                x: -parent.x
                width: root.width
                height: root.height
                text: root.fragment.text
                textFormat: Text.PlainText
                font: baseText.font
                color: root.accentColor
            }
        }
    }
}
