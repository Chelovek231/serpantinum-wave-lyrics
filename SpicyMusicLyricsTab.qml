import QtQuick
import QtQuick.Window
import QtQuick.Layouts
import qs

Item {
    id: lyricsView
    required property var root
    property var plugin: null
    anchors.fill: parent
    clip: true

    readonly property var service: root.lyricsService
    readonly property bool blurEnabled: plugin ? Boolean(plugin.setting("blur", true)) : true

    SpicyLyricsView {
        id: popupLyricsViewport
        anchors.fill: parent
        service: lyricsView.service
        visible: lyricsView.service && lyricsView.service.hasLyrics
        sideMargin: root.s(4)
        baseActiveFont: root.s(18)
        lineHeight: Math.max(root.s(30), baseActiveFont * 1.4)
        lineSpacing: Math.max(root.s(6), baseActiveFont * 0.25)
        maxInactiveBlur: lyricsView.blurEnabled ? root.s(6.83125) : 0
        activeLineColor: Festive.decorations ? Festive.red : (ThemeBackend.mauve || root.dynamicTextColor)
        inactiveLineColor: ThemeBackend.text || "#cdd6f4"
        fontFamily: ThemeBackend.fontFamily
    }

    // Subtle provider badge in the bottom-right corner
    Rectangle {
        z: 10
        anchors.right: parent.right
        anchors.bottom: parent.bottom
        anchors.rightMargin: root.s(4)
        anchors.bottomMargin: root.s(4)
        height: root.s(20)
        width: badgeText.implicitWidth + root.s(12)
        radius: height / 2
        color: Qt.alpha(ThemeBackend.surface0, 0.72)
        opacity: 0.55
        visible: Boolean(lyricsView.service && lyricsView.service.hasLyrics && lyricsView.service.source !== "")

        Text {
            id: badgeText
            anchors.centerIn: parent
            text: {
                if (!lyricsView.service || !lyricsView.service.source) return "";
                let wLabel = lyricsView.plugin ? lyricsView.plugin.t("mode_word", "Word") : "Word";
                let lLabel = lyricsView.plugin ? lyricsView.plugin.t("mode_line", "Line") : "Line";
                let mode = lyricsView.service.syncMode === "word" ? (" · " + wLabel) : (lyricsView.service.syncMode === "line" ? (" · " + lLabel) : "");
                return lyricsView.service.source + mode;
            }
            font.family: ThemeBackend.fontFamily
            font.weight: Font.DemiBold
            font.pixelSize: root.s(9.5)
            color: ThemeBackend.subtext0
        }
    }

    ColumnLayout {
        anchors.centerIn: parent
        spacing: root.s(6)
        visible: !(lyricsView.service && lyricsView.service.hasLyrics)
        z: 5

        Text {
            Layout.alignment: Qt.AlignHCenter
            text: "󰎈"
            font.family: ThemeBackend.iconFont
            font.pixelSize: root.s(28)
            color: root.dynamicTextColor
            opacity: 0.75
        }

        Text {
            Layout.alignment: Qt.AlignHCenter
            text: {
                if (!root.hasTargetPlayer || !root.targetPlayer.trackTitle) return I18n.t("music.nothing_playing");
                if (lyricsView.service && lyricsView.service.loading) return I18n.t("music.searching_lyrics");
                return I18n.t("music.no_lyrics");
            }
            font.family: ThemeBackend.fontFamily
            font.weight: Font.DemiBold
            font.pixelSize: root.s(12)
            color: ThemeBackend.subtext0 || "#a6adc8"
        }
    }
}
