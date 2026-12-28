import QtQuick
import Quickshell
import qs as Shell
import qs.sdk

PluginMain {
    id: root

    readonly property bool replaceBuiltin: plugin ? Boolean(plugin.setting("replaceBuiltin", true)) : true
    readonly property alias lyricsService: sharedLyricsService

    property bool surfacePatched: false
    property bool pendingEvict: false
    property var _registryHolder: null
    property var _origMusicSurface: null

    SpicyLyricsService {
        id: sharedLyricsService
        plugin: root.plugin
    }

    function _ensureRegistry() {
        if (root._registryHolder) return root._registryHolder.surfaces();
        let myKey = plugin ? ("p:" + plugin.id + "/player") : "";
        try {
            let comp = Qt.createComponent("RegistryBridge.qml");
            if (comp.status === Component.Ready) {
                let obj = comp.createObject(root);
                if (obj && typeof obj.surfaces === "function") {
                    let s = obj.surfaces();
                    if (s && (!myKey || s[myKey])) {
                        root._registryHolder = obj;
                        return s;
                    }
                }
                if (obj) obj.destroy();
            }
        } catch (e) {
            if (plugin) plugin.log.warn("WindowRegistry bridge unavailable: " + e);
        }
        return null;
    }

    function _dropMasterMusicCache() {
        let mw = Shell.ShellRouter ? Shell.ShellRouter.masterWindow : null;
        if (!mw) return;
        if (mw.targetActive === "music" || mw.currentActive === "music") {
            mw.switchWidget("hidden", "");
        }
        if (!mw.isVisible && !mw.isClosing && mw.currentActive === "hidden" && mw.targetActive === "hidden") {
            root.pendingEvict = false;
            if (typeof mw.evictWidgetCache === "function") {
                mw.evictWidgetCache();
            }
        } else {
            root.pendingEvict = true;
            // Survive plugin unload/disable while the popup is still playing its exit animation
            if (mw.widgetCache && mw.widgetCache["music"] && mw.widgetCache["music"]._evictOnHide !== undefined) {
                mw.widgetCache["music"]._evictOnHide = true;
            }
        }
        if (mw.componentCache && mw.componentCache["music"]) {
            delete mw.componentCache["music"];
        }
    }

    function _preloadMusicInMaster() {
        let mw = Shell.ShellRouter ? Shell.ShellRouter.masterWindow : null;
        if (!mw || !root.surfacePatched) return;
        if (mw.isVisible || mw.isClosing || mw.targetActive !== "hidden") return;
        let surfaces = root._ensureRegistry();
        if (!surfaces || !surfaces["music"]) return;
        try {
            mw.ensureWidgetItem("music", surfaces["music"]);
        } catch (e) {
            if (plugin) plugin.log.warn("Preload failed: " + e);
        }
    }

    function _applySurfacePatch() {
        if (!plugin) return;
        let surfaces = root._ensureRegistry();
        if (!surfaces || !surfaces["music"]) return;

        let cur = surfaces["music"];
        if (cur && !cur._spicyLyrics) {
            root._origMusicSurface = cur;
        }

        root._dropMasterMusicCache();

        let base = root._origMusicSurface || cur;
        surfaces["music"] = Object.assign({}, base, {
            comp: plugin.dir + "SpicyMusicPopup.qml",
            _spicyLyrics: true
        });

        root.surfacePatched = true;
        Qt.callLater(root._preloadMusicInMaster);
    }

    function _restoreSurfacePatch() {
        rewarmTimer.stop();
        if (root.surfacePatched) {
            root._dropMasterMusicCache();
            let surfaces = root._ensureRegistry();
            if (surfaces && root._origMusicSurface) {
                surfaces["music"] = root._origMusicSurface;
            }
            root.surfacePatched = false;
        }
        if (root._registryHolder) {
            root._registryHolder.destroy();
            root._registryHolder = null;
        }
    }

    function _syncReplacement() {
        if (root.replaceBuiltin) {
            root._applySurfacePatch();
        } else {
            root._restoreSurfacePatch();
        }
    }

    onReplaceBuiltinChanged: _syncReplacement()
    onLoaded: _syncReplacement()
    onUnloading: _restoreSurfacePatch()
    Component.onDestruction: _restoreSurfacePatch()

    Connections {
        target: Shell.ShellRouter
        function onMasterWindowChanged() {
            if (root.surfacePatched && Shell.ShellRouter.masterWindow) {
                Qt.callLater(root._preloadMusicInMaster);
            }
        }
    }

    Connections {
        target: Shell.ShellRouter ? Shell.ShellRouter.masterWindow : null
        enabled: root.surfacePatched || root.pendingEvict

        function onIsVisibleChanged() {
            let mw = Shell.ShellRouter ? Shell.ShellRouter.masterWindow : null;
            if (root.pendingEvict && mw && !mw.isClosing && !mw.isVisible && mw.currentActive === "hidden") {
                root.pendingEvict = false;
                if (typeof mw.evictWidgetCache === "function") mw.evictWidgetCache();
                if (root.surfacePatched) rewarmTimer.restart();
            }
        }

        function onIsClosingChanged() {
            let mw = Shell.ShellRouter ? Shell.ShellRouter.masterWindow : null;
            if (root.pendingEvict && mw && !mw.isClosing && !mw.isVisible && mw.currentActive === "hidden") {
                root.pendingEvict = false;
                if (typeof mw.evictWidgetCache === "function") mw.evictWidgetCache();
                if (root.surfacePatched) rewarmTimer.restart();
            }
        }

        function onWidgetCacheChanged() {
            if (!root.surfacePatched) return;
            let mw = Shell.ShellRouter ? Shell.ShellRouter.masterWindow : null;
            if (mw && !mw.isVisible && mw.currentActive === "hidden" && mw.widgetCache && !mw.widgetCache["music"]) {
                rewarmTimer.restart();
            }
        }
    }

    Timer {
        id: rewarmTimer
        interval: 600
        repeat: false
        onTriggered: root._preloadMusicInMaster()
    }

    function togglePlayer(scr, anchor) {
        if (!plugin) return;
        if (root.surfacePatched && Shell.ShellRouter) {
            Shell.ShellRouter.toggle("music", "", scr || null);
            return;
        }
        plugin.popups.toggle("player", anchor || null);
    }

    function openPlayer(scr, anchor) {
        if (!plugin) return;
        if (root.surfacePatched && Shell.ShellRouter) {
            Shell.ShellRouter.open("music", "", scr || null);
            return;
        }
        plugin.popups.open("player", anchor || null);
    }

    function closePlayer() {
        if (!plugin) return;
        if (root.surfacePatched && Shell.ShellRouter) {
            Shell.ShellRouter.close("music");
            return;
        }
        plugin.popups.close("player");
    }

    Ipc {
        function toggle() {
            root.togglePlayer(null, null);
        }

        function open() {
            root.openPlayer(null, null);
        }

        function close() {
            root.closePlayer();
        }
    }
}
