pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Effects
import qs
import "LyricsCodec.js" as Codec
import "LyricsMotion.js" as Motion

Item {
    id: root
    required property var viewport
    required property var line
    required property int lineIndex
    required property real activeUntil
    readonly property var service: root.viewport.service
    readonly property bool isStatic: !!line.static
    readonly property bool hasWordTimings: !!line.words && line.words.length > 0
    readonly property string lineText: (root.line.words && root.line.words.length) ? root.line.words.map(w => w.text).join("") : (root.line.text || "")
    readonly property int lineHorizontalAlignment: root.line.agent === "v2" && root.viewport.alignment === "left" ? Text.AlignRight : root.viewport.effectiveHorizontalAlignment
    readonly property color plainTextColor: viewport.inactiveLineColor
    // Line-only lyrics have no lit word overlay, so the current line itself
    // carries the accent. It uses the same configurable activeLineColor as
    // word-karaoke; neighbouring lines stay neutral.
    readonly property color lineTextColor: !isStatic && !root.line.interlude && ((hasWordTimings && sung) || (!hasWordTimings && active)) ? viewport.activeLineColor : plainTextColor
    property alias renderedTextColor: fallbackText.color
    readonly property bool active: !isStatic && service.currentPosition >= line.time && service.currentPosition < activeUntil
    readonly property bool sung: !isStatic && service.currentPosition >= activeUntil
    readonly property int distance: Math.abs(lineIndex - Math.max(0, viewport.focusedIndex))
    readonly property real fontSize: root.viewport.baseActiveFont * (line.background ? .75 : 1)
    readonly property bool nearViewport: {
        if (root.viewport.userScrolling || root.isStatic) {
            let top = root.y + root.viewport.columnY;
            let bot = top + root.height;
            let pad = root.viewport.itemStep * 3;
            return bot >= -pad && top <= root.viewport.height + pad;
        }
        let anchor = Math.max(0, root.viewport.scrollIndex);
        return Math.abs(lineIndex - anchor) <= 6;
    }
    // Brightness shared by the active line's plain text and the inactive
    // lines, so the karaoke line does not look darker than its neighbours.
    readonly property real restOpacity: root.viewport.inactiveOpacity >= 0 ? root.viewport.inactiveOpacity : .51
    // Base glyphs are a little see-through before the karaoke fill reaches
    // them and on upcoming lines, so the lit letters stand out more. Applied
    // in the word as well as here, the active and upcoming text keep the same
    // effective brightness (line opacity times glyph opacity).
    readonly property real unlitOpacity: .88
    property alias renderedScale: visual.scale
    readonly property bool inRange: {
        if (root.viewport.userScrolling || isStatic)
            return true;
        let delta = lineIndex - Math.max(0, viewport.focusedIndex);
        return (delta >= 0 || root.viewport.effectiveLinesBehind < 0 || -delta <= root.viewport.effectiveLinesBehind) && (delta <= 0 || root.viewport.effectiveLinesAfter < 0 || delta <= root.viewport.effectiveLinesAfter);
    }
    readonly property real blurRadius: active || root.viewport.userScrolling || isStatic ? 0 : Math.min(root.viewport.maxInactiveBlur, root.viewport.s(1.25) * distance)
    property var fragments: []
    property bool layoutReady: false
    property bool layoutQueued: false
    property bool _alive: true
    Component.onDestruction: _alive = false
    function wordAt(index) {
        for (let i = 0; i < wordFragments.count; ++i) {
            let item = wordFragments.itemAt(i);
            if (item && item.fragment.wordIndex === index)
                return item;
        }
        return null;
    }
    function fragmentAt(index) {
        return wordFragments.itemAt(index);
    }
    height: Math.max(root.viewport.lineHeight, fallbackText.contentHeight)
    opacity: !inRange ? 0 : isStatic || active ? 1 : root.viewport.inactiveOpacity >= 0 ? root.viewport.inactiveOpacity : sung ? .497 : .51
    Behavior on opacity {
        NumberAnimation {
            duration: 200
            easing.type: Easing.OutCubic
        }
    }
    onNearViewportChanged: {
        if (!nearViewport) {
            if (fragments.length)
                fragments = [];
            layoutReady = false;
        } else if (hasWordTimings && !line.interlude) {
            queueLayout();
        }
    }
    function queueLayout() {
        if (!hasWordTimings || !nearViewport || line.interlude)
            return;
        if (layoutQueued)
            return;
        layoutQueued = true;
        Qt.callLater(function () {
            if (!root || !root._alive)
                return;
            layoutQueued = false;
            relayout();
        });
    }
    function relayout() {
        let measure = measureLoader.item;
        if (width <= 0 || !line || !hasWordTimings || !nearViewport || !measure)
            return;
        let parts = [], offset = 0, words = line.words || [];
        let lastWordIndex = words.length - 1;
        while (lastWordIndex >= 0 && !words[lastWordIndex].text.trim())
            --lastWordIndex;
        for (let w = 0; w < words.length; ++w) {
            let word = words[w];
            // The measuring item keeps all spaces for layout. Exclude outer
            // whitespace from the timed sweep so colour reaches ink at once.
            let endOffset = offset + word.text.length;
            let visibleText = word.text.replace(/^\s+/, "");
            offset += word.text.length - visibleText.length;
            // Keep the word shaped as a unit. If it wraps, distribute the
            // same sweep across the pieces in their reading order.
            let wordParts = [];
            let current = null;
            for (let text of Codec.graphemes(visibleText.trim())) {
                let r = measure.positionToRectangle(offset);
                offset += text.length;
                if (text === "\n") {
                    current = null;
                    continue;
                }
                let next = measure.positionToRectangle(offset);
                let sameRow = next.y === r.y;
                let advance = sameRow ? Math.abs(next.x - r.x) : measure.advanceWidth(text);
                let x = sameRow ? Math.min(r.x, next.x) : r.x;
                if (!current || Math.abs(current.y - r.y) > .5) {
                    current = {
                        x: x,
                        y: r.y,
                        width: Math.max(1, advance),
                        height: r.height,
                        text: text,
                        time: word.time,
                        endTime: word.endTime,
                        wordIndex: w,
                        lastWord: w === lastWordIndex,
                        rtl: sameRow && next.x < r.x
                    };
                    wordParts.push(current);
                } else {
                    let right = Math.max(current.x + current.width, x + advance);
                    current.x = Math.min(current.x, x);
                    current.width = right - current.x;
                    current.text += text;
                }
            }
            offset = endOffset;
            let wordWidth = 0;
            for (let part of wordParts) {
                part.wordOffset = wordWidth;
                wordWidth += part.width;
            }
            for (let part of wordParts) {
                part.wordWidth = wordWidth;
                parts.push(part);
            }
        }
        fragments = parts;
        layoutReady = true;
    }
    onWidthChanged: queueLayout()
    onLineChanged: {
        layoutReady = false;
        if (hasWordTimings && nearViewport && !line.interlude)
            queueLayout();
        else if (fragments.length)
            fragments = [];
    }
    onFontSizeChanged: queueLayout()
    Component.onCompleted: {
        if (hasWordTimings && nearViewport && !line.interlude)
            queueLayout();
    }
    Connections {
        target: root.viewport
        function onAlignmentChanged() {
            root.queueLayout();
        }
    }
    Loader {
        id: measureLoader
        active: root.hasWordTimings && root.nearViewport && !root.line.interlude
        onLoaded: root.queueLayout()
        sourceComponent: Component {
            TextEdit {
                id: measureEdit
                x: root.viewport.sideMargin
                width: Math.max(1, root.width - 2 * root.viewport.sideMargin)
                text: root.lineText
                textFormat: TextEdit.PlainText
                readOnly: true
                selectByMouse: false
                activeFocusOnPress: false
                wrapMode: TextEdit.Wrap
                horizontalAlignment: root.lineHorizontalAlignment
                font.family: root.viewport.fontFamily
                font.pixelSize: root.fontSize
                font.weight: root.viewport.fontWeight
                padding: 0
                visible: false
                onContentSizeChanged: root.queueLayout()
                function advanceWidth(ch) {
                    return measureMetrics.advanceWidth(ch);
                }
                FontMetrics {
                    id: measureMetrics
                    font: measureEdit.font
                }
            }
        }
    }
    Item {
        id: visual
        width: root.width
        height: root.height
        transformOrigin: root.lineHorizontalAlignment === Text.AlignRight ? Item.Right : root.viewport.effectiveTransformOrigin
        // Following the rendered position keeps the zoom and scroll in step.
        scale: {
            if (root.isStatic)
                return 1;
            let distance = Math.abs(root.y + root.height / 2 - root.viewport.scrollCenterY);
            let t = Math.min(1, distance / Math.max(1, 3 * root.viewport.itemStep));
            return 1 - .15 * t * t * (3 - 2 * t);
        }
        layer.enabled: root.viewport.effectsEnabled && root.nearViewport && root.blurRadius > .01
        layer.effect: MultiEffect {
            blurEnabled: true
            blurMax: 16
            blur: Math.min(1, root.blurRadius / 16)
            autoPaddingEnabled: true
        }
        Text {
            id: fallbackText
            x: root.viewport.sideMargin
            width: Math.max(1, root.width - 2 * root.viewport.sideMargin)
            text: root.lineText
            textFormat: Text.PlainText
            wrapMode: Text.Wrap
            horizontalAlignment: root.lineHorizontalAlignment
            font.family: root.viewport.fontFamily
            font.pixelSize: root.fontSize
            font.weight: root.viewport.fontWeight
            color: root.lineTextColor
            opacity: root.isStatic || root.active ? 1 : root.unlitOpacity
            visible: !root.line.interlude && (!root.line.words.length || !root.layoutReady)
            Behavior on color {
                ColorAnimation {
                    duration: 200
                    easing.type: Easing.OutCubic
                }
            }
        }
        Repeater {
            id: wordFragments
            model: root.fragments
            delegate: SpicyLyricsWord {
                required property var modelData
                fragment: modelData
                lineView: root
                x: root.viewport.sideMargin + modelData.x
                y: modelData.y
                width: modelData.width
                height: modelData.height
            }
        }
        Row {
            visible: !!root.line.interlude
            x: root.viewport.alignment === "right" ? root.width - width - root.viewport.sideMargin : root.viewport.alignment === "center" || root.viewport.alignment === "middle" ? (root.width - width) / 2 : root.viewport.sideMargin
            anchors.verticalCenter: parent.verticalCenter
            spacing: root.fontSize * .28
            Repeater {
                model: 3
                delegate: Rectangle {
                    required property int index
                    readonly property real start: root.line.time + (root.line.endTime - root.line.time) * index / 3
                    readonly property real end: root.line.time + (root.line.endTime - root.line.time) * (index + 1) / 3
                    readonly property real p: root.service ? Motion.progress(root.service.currentPosition, start, end) : 0
                    readonly property var dotSample: Motion.sample(p, "dot")
                    width: root.fontSize * .3
                    height: width
                    radius: width / 2
                    color: root.viewport.activeLineColor
                    opacity: root.active ? Motion.spline([[0, .35], [.6, 1], [1, 1]], p) : .35
                    scale: dotSample.scale
                    y: dotSample.y * root.fontSize
                }
            }
        }
    }
    TapHandler {
        acceptedButtons: Qt.LeftButton
        gesturePolicy: TapHandler.DragThreshold
        onTapped: if (!root.isStatic)
            root.viewport.seekToTimestamp(root.line.time)
    }
    HoverHandler {
        cursorShape: root.isStatic ? Qt.ArrowCursor : Qt.PointingHandCursor
    }
}
