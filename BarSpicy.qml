import QtQuick
import qs.sdk

BarFace {
    id: root

    readonly property var main: plugin ? plugin.main : null
    readonly property var media: plugin ? plugin.media : null

    onClicked: {
        if (main && main.surfacePatched) main.togglePlayer(barWindow ? barWindow.screen : null, null);
        else root.togglePopup("player");
    }
    onMiddleClicked: if (media) media.playPause()

    Row {
        spacing: root.s(6)
        PluginIcon {
            text: "󰝚"
            font.pixelSize: root.s(14)
        }
        PluginText {
            visible: !root.isVertical && text !== ""
            width: Math.min(implicitWidth, root.s(160))
            text: root.media ? root.media.title : ""
            textFormat: Text.PlainText
            elide: Text.ElideRight
            font.pixelSize: root.s(12)
        }
    }
}
