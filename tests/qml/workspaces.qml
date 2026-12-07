import QtQuick
import Quickshell
import Quickshell.Wayland

ShellRoot {
    Component.onCompleted: {
        // Unsupported/offscreen sessions must not publish invented workspaces.
        WorkspaceManager.refresh()
        if (WorkspaceManager.available || WorkspaceManager.snapshot !== "" || WorkspaceManager.activate(1) || WorkspaceManager.create(1, "test")) {
            console.error("Unexpected workspace support offscreen")
            Qt.exit(1)
        } else Qt.exit(0)
    }
}
