import QtQuick
import Quickshell

ShellRoot {
    id: root
    property var popup: null
    property real position: 0
    NumberAnimation on position { from: 0; to: 10000; duration: 10000; running: true }

    Component {
        id: panel
        FloatingWindow {
            implicitWidth: 200
            implicitHeight: 80
            Rectangle { width: 20; height: 20; x: root.position % 170; color: "red" }
        }
    }
    Timer {
        interval: 500
        running: true
        onTriggered: root.popup = panel.createObject(root)
    }
    Timer {
        interval: 2400
        running: true
        onTriggered: {
            root.popup.destroy()
            root.popup = null
        }
    }
    Timer { interval: 8000; running: true; onTriggered: Qt.exit(0) }
}
