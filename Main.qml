import QtQuick
import Quickshell
import qs as Shell
import qs.sdk

PluginMain {
    id: root

    readonly property bool replaceBuiltin: plugin ? Boolean(plugin.setting("replaceBuiltin", true)) : true

    property bool surfacePatched: false
    property bool pendingEvict: false
    property var _registryHolder: null
    property var _origMusicSurface: null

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
        try {
            if (mw.targetActive === "music" || mw.currentActive === "music") {
                mw.switchWidget("hidden", "");
            }
        } catch (e) {
            if (plugin) plugin.log.warn("switchWidget unavailable: " + e);
        }
        // Only evict through masterWindow.evictWidgetCache() so StackView clears currentItem before destroying
        try {
            if (!mw.isVisible && !mw.isClosing && mw.currentActive === "hidden" && mw.targetActive === "hidden") {
                root.pendingEvict = false;
                if (typeof mw.evictWidgetCache === "function") {
                    mw.evictWidgetCache();
                }
            } else {
                root.pendingEvict = true;
            }
        } catch (e) {
            if (plugin) plugin.log.warn("evictWidgetCache unavailable: " + e);
            root.pendingEvict = true;
        }
        try {
            if (mw.componentCache && mw.componentCache["music"]) {
                delete mw.componentCache["music"];
            }
        } catch (e) {
            if (plugin) plugin.log.warn("componentCache cleanup failed: " + e);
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
        if (cur && !cur._waveLyrics) {
            root._origMusicSurface = cur;
        }

        root._dropMasterMusicCache();

        let base = root._origMusicSurface || cur;
        surfaces["music"] = Object.assign({}, base, {
            comp: plugin.dir + "WaveMusicPopup.qml",
            _waveLyrics: true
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
        // wave: stays enabled while an eviction is still pending even after
        // surfacePatched flips back to false (plugin turned off / unloaded
        // while the popup was open or mid-close), so the deferred cache
        // cleanup below can still complete instead of leaving a stale
        // WaveMusicPopup item cached under masterWindow.widgetCache["music"]
        enabled: root.surfacePatched || root.pendingEvict

        function onIsVisibleChanged() {
            let mw = Shell.ShellRouter ? Shell.ShellRouter.masterWindow : null;
            if (root.pendingEvict && mw && !mw.isClosing && !mw.isVisible && mw.currentActive === "hidden") {
                root.pendingEvict = false;
                if (typeof mw.evictWidgetCache === "function") mw.evictWidgetCache();
                rewarmTimer.restart();
            }
        }

        function onIsClosingChanged() {
            let mw = Shell.ShellRouter ? Shell.ShellRouter.masterWindow : null;
            if (root.pendingEvict && mw && !mw.isClosing && !mw.isVisible && mw.currentActive === "hidden") {
                root.pendingEvict = false;
                if (typeof mw.evictWidgetCache === "function") mw.evictWidgetCache();
                rewarmTimer.restart();
            }
        }

        function onWidgetCacheChanged() {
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
            try {
                Shell.ShellRouter.toggle("music", "", scr || null);
                return;
            } catch (e) {
                plugin.log.warn("ShellRouter.toggle failed, falling back to own popup: " + e);
            }
        }
        plugin.popups.toggle("player", anchor || null);
    }

    function openPlayer(scr, anchor) {
        if (!plugin) return;
        if (root.surfacePatched && Shell.ShellRouter) {
            try {
                Shell.ShellRouter.open("music", "", scr || null);
                return;
            } catch (e) {
                plugin.log.warn("ShellRouter.open failed, falling back to own popup: " + e);
            }
        }
        plugin.popups.open("player", anchor || null);
    }

    function closePlayer() {
        if (!plugin) return;
        if (root.surfacePatched && Shell.ShellRouter) {
            try {
                Shell.ShellRouter.close("music");
                return;
            } catch (e) {
                plugin.log.warn("ShellRouter.close failed, falling back to own popup: " + e);
            }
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
