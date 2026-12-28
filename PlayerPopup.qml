import QtQuick
import qs.sdk

Popup {
    id: root

    // The shell calls this to play the closing animation
    function startExit(done) { music.startExit(done); }

    WaveMusicPopup {
        id: music
        anchors.fill: parent
        visible: root.shown
        plugin: root.plugin
    }
}
