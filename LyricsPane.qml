import QtQuick

// Stock Serpantinum LyricsView scroll & line-switching mechanics
Item {
    id: pane
    clip: true

    property var lines: []
    property real time: 0
    property bool active: true
    property real size: 18
    property string family: ""
    property color bright: "white"
    property color accent: "violet"
    property bool glow: true
    property bool blur: false
    property bool bounce: true

    property real sideMargin: 4
    property real lineSpacing: Math.max(6, size * 0.35)
    property real centerRatio: 0.44

    property bool animate: false
    property bool positioned: false
    property bool userScrolling: false
    property real dragStartY: 0
    property real activeItemCenterY: 0

    signal seek(real seconds)

    // wave: lines are chronologically sorted (ascending `begin`), so the
    // predicate `begin <= time + 0.12` is monotonic over the array - a binary
    // search finds the same "last matching index" as the original linear scan
    // without walking the full line list on every ~144Hz animation frame
    readonly property int current: {
        let t = time + 0.12;
        let lo = 0, hi = pane.lines.length - 1, found = -1;
        while (lo <= hi) {
            let mid = (lo + hi) >> 1;
            if (pane.lines[mid].begin <= t) {
                found = mid;
                lo = mid + 1;
            } else {
                hi = mid - 1;
            }
        }
        return found;
    }

    readonly property real autoY: {
        let center = pane.height * pane.centerRatio;
        if (pane.current >= 0 && pane.lines.length > 0) {
            if (pane.activeItemCenterY > 0) {
                return center - pane.activeItemCenterY;
            }
            if (repeater && repeater.count > pane.current) {
                let it = repeater.itemAt(pane.current);
                if (it && (pane.current === 0 || it.y > 0)) {
                    return center - (it.y + it.height / 2);
                }
            }
        }
        return center - pane.size;
    }

    property real targetY: autoY

    function clampY(val) {
        let center = pane.height * pane.centerRatio;
        let colH = column.height;
        if (colH <= 0) return val;
        let maxScrollY = center + 40;
        let minScrollY = center - colH - 40;
        if (minScrollY > maxScrollY) return center;
        return Math.max(minScrollY, Math.min(maxScrollY, val));
    }

    function scrollBy(delta) {
        if (!pane.lines || pane.lines.length === 0) return;
        let step = Math.max(24, pane.size * 1.75);
        let scrollAmount = (delta / 120.0) * step * 1.5;
        pane.userScrolling = true;
        pane.animate = true;
        userScrollTimer.restart();
        pane.targetY = pane.clampY(pane.targetY + scrollAmount);
    }

    function returnToPlayingLine() {
        userScrollTimer.stop();
        pane.userScrolling = false;
        pane.animate = true;
        pane.targetY = pane.autoY;
    }

    function syncActiveCenter() {
        if (pane.current >= 0 && repeater && repeater.count > pane.current) {
            let it = repeater.itemAt(pane.current);
            if (it && (pane.current === 0 || it.y > 0)) {
                pane.activeItemCenterY = it.y + it.height / 2;
            }
        }
    }

    function hitLineAt(my) {
        let localY = my - scrollContainer.y;
        for (let i = 0; i < repeater.count; i++) {
            let item = repeater.itemAt(i);
            if (!item || !item.visible || !item.data_ || item.interlude) continue;
            if (localY >= item.y && localY <= item.y + item.height) {
                return item;
            }
        }
        return null;
    }

    function snapToCurrent() {
        pane.animate = false;
        pane.syncActiveCenter();
        pane.targetY = pane.autoY;
        if (pane.lines.length > 0 && (pane.current <= 0 || pane.activeItemCenterY > 0)) {
            pane.positioned = true;
        }
    }

    onLinesChanged: {
        userScrollTimer.stop();
        pane.userScrolling = false;
        pane.animate = false;
        pane.positioned = false;
        pane.activeItemCenterY = 0;
        pane.targetY = pane.autoY;
        settleTimer.restart();
    }

    onCurrentChanged: {
        if (pane.positioned) pane.animate = true;
        pane.syncActiveCenter();
        if (!pane.userScrolling) pane.targetY = pane.autoY;
    }

    onHeightChanged: {
        if (!pane.userScrolling) {
            if (!pane.positioned) pane.snapToCurrent();
            else pane.targetY = pane.autoY;
        }
    }

    onActiveChanged: {
        if (pane.active && pane.lines.length > 0 && !pane.positioned) {
            pane.snapToCurrent();
        }
    }

    onAutoYChanged: {
        if (!pane.userScrolling) pane.targetY = pane.autoY;
    }

    Component.onCompleted: {
        if (pane.lines.length > 0) {
            pane.snapToCurrent();
            if (!pane.positioned) settleTimer.restart();
        }
    }

    Timer {
        id: settleTimer
        interval: 16
        repeat: false
        onTriggered: {
            pane.snapToCurrent();
            pane.positioned = true;
        }
    }

    Timer {
        id: userScrollTimer
        interval: 4000
        repeat: false
        onTriggered: pane.returnToPlayingLine()
    }

    // Single shared FontMetrics for the entire lyrics pane (avoids creating hundreds per song)
    FontMetrics {
        id: paneMainMetrics
        font.family: pane.family
        font.pixelSize: pane.size
        font.bold: true
        font.kerning: false
    }

    FontMetrics {
        id: paneBgMetrics
        font.family: pane.family
        font.pixelSize: pane.size * 0.7
        font.bold: true
        font.kerning: false
    }

    Item {
        id: scrollContainer
        x: pane.sideMargin
        width: Math.max(0, parent.width - pane.sideMargin * 2)
        height: column.height
        y: pane.targetY
        opacity: pane.positioned ? 1.0 : 0.0

        Behavior on opacity {
            NumberAnimation { duration: 180; easing.type: Easing.OutCubic }
        }

        Behavior on y {
            enabled: pane.animate && pane.positioned
            NumberAnimation {
                duration: 650
                easing.type: Easing.OutCubic
                onRunningChanged: {
                    if (!running && !pane.userScrolling) {
                        pane.animate = false;
                    }
                }
            }
        }

        Column {
            id: column
            width: parent.width
            spacing: pane.lineSpacing

            Repeater {
                id: repeater
                model: pane.lines

                LyricLine {
                    required property var modelData
                    required property int index

                    readonly property bool nearActive: index >= pane.current - 1 && index <= pane.current + 1

                    width: column.width
                    data_: modelData
                    // Only lines adjacent to the active line receive 144Hz time ticks (cuts per-frame binding work by ~95%)
                    time: nearActive ? pane.time : (index < pane.current ? 1e9 : -1)
                    current: index === pane.current
                    distance: Math.abs(index - Math.max(0, pane.current))
                    size: pane.size
                    family: pane.family
                    bright: pane.bright
                    accent: pane.accent
                    glow: pane.glow
                    blur: pane.blur
                    bounce: pane.bounce
                    userScrolling: pane.userScrolling
                    animateTransitions: pane.positioned && pane.active
                    mainMetrics: paneMainMetrics
                    bgMetrics: paneBgMetrics
                    screenY: y + scrollContainer.y
                    viewportHeight: pane.height
                    // Avoid reading own height here so mounting richLoader never causes a binding loop
                    inViewport: screenY >= -340 && screenY <= pane.height + 260

                    onYChanged: {
                        if (index === pane.current && (index === 0 || y > 0)) {
                            pane.activeItemCenterY = y + height / 2;
                            if (!pane.positioned) pane.snapToCurrent();
                        }
                    }
                    onHeightChanged: {
                        if (index === pane.current && (index === 0 || y > 0)) {
                            pane.activeItemCenterY = y + height / 2;
                            if (!pane.positioned) pane.snapToCurrent();
                        }
                    }
                    Component.onCompleted: {
                        if (index === pane.current && (index === 0 || y > 0)) {
                            pane.activeItemCenterY = y + height / 2;
                            if (!pane.positioned) pane.snapToCurrent();
                        }
                    }
                }
            }
        }
    }

    WheelHandler {
        target: null
        acceptedDevices: PointerDevice.Mouse | PointerDevice.TouchPad
        onWheel: function(event) {
            let delta = event.angleDelta.y !== 0 ? event.angleDelta.y : event.angleDelta.x;
            if (delta === 0) return;
            pane.scrollBy(delta);
        }
    }

    TapHandler {
        target: null
        acceptedButtons: Qt.RightButton
        onTapped: pane.returnToPlayingLine()
    }

    MouseArea {
        id: viewportMouseArea
        anchors.fill: parent
        hoverEnabled: true
        acceptedButtons: Qt.LeftButton
        preventStealing: isDragging
        cursorShape: hoverSeekable ? Qt.PointingHandCursor : Qt.ArrowCursor

        property real startY: 0
        property bool isDragging: false
        property bool hoverSeekable: false
        property var pressedItem: null

        function updateHoverCursor(my) {
            let item = pane.hitLineAt(my);
            hoverSeekable = Boolean(item && item.data_ && item.data_.begin !== undefined);
        }

        onEntered: updateHoverCursor(mouseY)
        onExited: hoverSeekable = false

        onPressed: mouse => {
            pressedItem = pane.hitLineAt(mouse.y);
            startY = mouse.y;
            pane.dragStartY = scrollContainer.y;
            isDragging = false;
        }

        onPositionChanged: mouse => {
            if (pressed) {
                let dy = mouse.y - startY;
                if (!isDragging && Math.abs(dy) > 4) {
                    isDragging = true;
                    pane.userScrolling = true;
                    userScrollTimer.stop();
                    pane.animate = false;
                }
                if (isDragging) {
                    let newY = pane.clampY(pane.dragStartY + dy);
                    scrollContainer.y = newY;
                    pane.targetY = newY;
                }
            } else {
                updateHoverCursor(mouse.y);
            }
        }

        onReleased: mouse => {
            if (isDragging) {
                isDragging = false;
                pane.animate = true;
                userScrollTimer.restart();
                pane.targetY = pane.clampY(scrollContainer.y);
            } else if (pressedItem && pressedItem.data_ && !isNaN(pressedItem.data_.begin)) {
                pane.returnToPlayingLine();
                pane.seek(pressedItem.data_.begin);
            }
            pressedItem = null;
        }

        onCanceled: {
            if (isDragging) {
                isDragging = false;
                pane.animate = true;
                userScrollTimer.restart();
                pane.targetY = pane.clampY(scrollContainer.y);
            }
            pressedItem = null;
        }
    }
}
