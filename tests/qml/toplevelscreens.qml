import QtQuick
import Quickshell
import Quickshell.Wayland

ShellRoot {
    id: root
    property int screenChanges: 0
    property var window: null
    Connections {
        target: root.window
        function onScreensChanged() { root.screenChanges++ }
    }
    Component.onCompleted: {
        const manager = ToplevelManager
        const screens = Quickshell.screens.map(s => s.name)
        ToplevelCore.toplevelUpdated(42, "test", "first", 0, false, false, false, false, screens)
        root.window = manager.toplevels.values.find(t => t._qsKey === 42) ?? null
        if (!root.window || screens.length === 0) { console.error("test setup: no synthetic window or screen"); Qt.exit(1); return }
        ToplevelCore.toplevelUpdated(42, "test", "second", 0, false, false, false, false, screens)
        if (root.screenChanges !== 0 || root.window.title !== "second") { console.error("title-only update emitted screensChanged", root.screenChanges); Qt.exit(1); return }
        ToplevelCore.toplevelUpdated(42, "test", "second", 0, false, false, false, false, [])
        Qt.exit(root.screenChanges === 1 && root.window.screens.length === 0 ? 0 : 1)
    }
}
