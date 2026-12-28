import QtQuick
import qs.sdk

Popup {
    id: root

    function startExit(done) { music.startExit(done); }

    SpicyMusicPopup {
        id: music
        anchors.fill: parent
        visible: root.shown
        plugin: root.plugin
    }
}
