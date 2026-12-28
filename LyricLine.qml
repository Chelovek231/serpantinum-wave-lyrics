import QtQuick
import QtQuick.Effects

Item {
    id: line

    property var data_: null
    property real time: 0
    property bool current: false
    property int distance: 0
    property real size: 18
    property string family: ""
    property color bright: "white"
    property color accent: "violet"
    property bool glow: true
    property bool blur: false
    property bool bounce: true
    property bool userScrolling: false
    property bool animateTransitions: true
    property bool inViewport: true
    property real screenY: 0
    property real viewportHeight: 300
    property var mainMetrics: null
    property var bgMetrics: null
    signal picked()

    readonly property bool interlude: data_.words.length === 0
    readonly property bool isLineOnly: Boolean(data_.lineOnly)
    readonly property bool live: current || (!isLineOnly && time >= data_.begin - 0.15 && time < data_.end + 0.95)
    readonly property bool pastLine: time >= data_.end
    readonly property bool richWords: !interlude && !isLineOnly && (live || inViewport)
    readonly property color dim: Qt.alpha(bright, 0.36)

    readonly property string plainLineText: {
        if (interlude) return "";
        if (data_.text) return data_.text;
        const ws = data_.words;
        let out = "";
        for (let i = 0; i < ws.length; i++) {
            out += ws[i].t + (ws[i].space ? " " : "");
        }
        return out;
    }

    // Smooth top/bottom viewport edge fade without offscreen FBO
    readonly property real edgeFade: {
        if (!inViewport || viewportHeight <= 0) return 0.0;
        const cy = screenY + height * 0.5;
        const margin = Math.max(24, viewportHeight * 0.14);
        if (cy < margin) return Math.max(0.0, Math.min(1.0, cy / margin));
        if (cy > viewportHeight - margin) return Math.max(0.0, Math.min(1.0, (viewportHeight - cy) / margin));
        return 1.0;
    }

    property real baseOpacity: interlude ? (live ? 1.0 : 0.0) : 1.0

    readonly property real contentHeight: richWords && richLoader.item
        ? richLoader.item.implicitHeight
        : plainFallback.implicitHeight

    implicitHeight: interlude ? (live ? size * 1.4 : 0) : Math.max(size * 1.4, contentHeight + size * 0.25)
    visible: implicitHeight > 0
    opacity: baseOpacity * edgeFade

    Behavior on baseOpacity {
        enabled: line.inViewport && line.interlude
        NumberAnimation { duration: 400; easing.type: Easing.OutCubic }
    }
    Behavior on implicitHeight {
        enabled: line.interlude
        NumberAnimation { duration: 320; easing.type: Easing.OutCubic }
    }

    // Interlude: breathing dots (only instantiated for active instrumental lines)
    Loader {
        anchors.verticalCenter: parent.verticalCenter
        active: line.interlude && line.live
        sourceComponent: Row {
            id: dots
            readonly property real elapsed: line.time - line.data_.begin
            readonly property real length: Math.max(1, line.data_.end - line.data_.begin)
            readonly property real remaining: length - elapsed
            readonly property real breath: 1 + 0.08 * (1 - Math.cos(elapsed / Math.max(4, length / Math.max(1, Math.floor(length / 4))) * 2 * Math.PI)) / 2
            visible: remaining > 0
            spacing: line.size * 0.3
            transformOrigin: Item.Center
            scale: remaining > 1 ? breath : (remaining > 0.25 ? 1 + 0.2 * (1 - remaining) / 0.75 : 0.5 + 0.7 * Math.max(0, remaining) / 0.25)
            opacity: Math.min(1, Math.max(0, remaining) / 0.25)
            Repeater {
                model: 3
                Rectangle {
                    required property int index
                    readonly property real share: (dots.length - 1) / 3
                    readonly property real fill: Math.max(0, Math.min(1, (dots.elapsed - index * share) / Math.max(0.2, share)))
                    width: line.size * 0.38
                    height: width
                    radius: width / 2
                    color: line.accent
                    opacity: Math.max(0, Math.min(1, (dots.elapsed - index * 0.08) / 0.75)) * (0.22 + 0.75 * fill)
                }
            }
        }
    }

    Item {
        id: column
        anchors.verticalCenter: parent.verticalCenter
        width: parent.width
        height: line.contentHeight
        visible: !line.interlude
        scale: line.current ? 1.0 : (line.distance === 1 ? 0.88 : 0.80)
        transformOrigin: line.data_.opposite ? Item.Right : Item.Left
        Behavior on scale {
            enabled: line.inViewport && line.animateTransitions
            NumberAnimation { duration: 650; easing.type: Easing.OutCubic }
        }

        // Optional blur effect (only instantiated when blur setting is enabled)
        property real soft: (line.blur && !line.live && !line.userScrolling && !(hoverLoader.item && hoverLoader.item.hovered))
            ? Math.min(0.7, line.distance * 0.16)
            : 0
        Behavior on soft {
            enabled: line.blur && line.inViewport
            NumberAnimation { duration: 400; easing.type: Easing.OutCubic }
        }
        layer.enabled: line.blur && soft > 0.01 && line.distance < 6
        layer.effect: line.blur ? blurEffectComp : null

        Component {
            id: blurEffectComp
            MultiEffect {
                blurEnabled: true
                blurMax: 10
                blur: column.soft
                autoPaddingEnabled: true
            }
        }

        // Single-Text rendering for off-screen lines AND genuine line-only (non-word-synced) LRC lines
        Text {
            id: plainFallback
            width: parent.width
            visible: line.isLineOnly || !line.richWords || !richLoader.item
            text: line.plainLineText
            textFormat: Text.PlainText
            wrapMode: Text.WordWrap
            horizontalAlignment: line.data_.opposite ? Text.AlignRight : Text.AlignLeft
            color: (line.isLineOnly ? (line.current || line.pastLine) : line.pastLine) ? line.accent : line.dim
            font.family: line.family
            font.pixelSize: line.size
            font.bold: true
            font.kerning: false
            lineHeight: 1.22

            Behavior on color {
                enabled: line.isLineOnly && line.inViewport
                ColorAnimation { duration: 280; easing.type: Easing.OutCubic }
            }
        }

        // Rich word-by-word layer mounted ONLY for lines inside or adjacent to the viewport (~6-8 lines total)
        Loader {
            id: richLoader
            width: parent.width
            active: line.richWords
            sourceComponent: Column {
                width: column.width
                Repeater {
                    model: line.data_.bg.length ? [line.data_.words, line.data_.bg] : [line.data_.words]

                    Flow {
                        id: flow
                        required property var modelData
                        required property int index
                        readonly property real fontSize: index === 0 ? line.size : line.size * 0.7
                        readonly property var sharedMetrics: index === 0 ? line.mainMetrics : line.bgMetrics

                        width: {
                            if (!line.data_.opposite || !sharedMetrics) return column.width;
                            let textStr = flow.modelData.map(w => w.t + (w.space ? " " : "")).join("");
                            return Math.min(column.width * 0.94, sharedMetrics.advanceWidth(textStr) + 14);
                        }
                        height: index === 0 || line.live ? implicitHeight : 0
                        opacity: index === 0 || line.live ? 1 : 0
                        visible: opacity > 0
                        Behavior on height { NumberAnimation { duration: 350; easing.type: Easing.OutCubic } }
                        Behavior on opacity { NumberAnimation { duration: 350 } }
                        x: line.data_.opposite ? column.width - width : 0

                        Repeater {
                            model: flow.modelData
                            LyricWord {
                                required property var modelData
                                data_: modelData
                                time: line.time
                                live: line.live
                                past: line.time >= modelData.e
                                size: flow.fontSize
                                family: line.family
                                bright: line.bright
                                dim: line.dim
                                accent: line.accent
                                glow: line.glow
                                bounce: line.bounce
                                metrics: flow.sharedMetrics
                            }
                        }
                    }
                }
            }
        }
    }

    Loader {
        id: hoverLoader
        anchors.fill: parent
        active: line.blur && line.inViewport
        sourceComponent: HoverHandler {}
    }
}
