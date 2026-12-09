import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Networking

// Instantiate a watcher while NM is absent, then reload repeatedly. Only
// the current generation may fetch a snapshot when NM comes online.
ShellRoot {
    id: root
    FileView { id: marker; path: Quickshell.statePath("network-reload-generation"); blockLoading: true; printErrors: false }
    readonly property int generation: parseInt(marker.text() || "0")
    readonly property int backend: Networking.backend
    property int ticks: 0
    property bool requested: false
    Process {
        id: step
        command: ["gdbus", "call", "--system", "-d", "org.qsrs.Mock", "-o", "/org/qsrs/Mock", "-m", "org.qsrs.Mock.Step", "1"]
        onExited: code => { if (code !== 0) Qt.exit(1) }
    }
    Process {
        id: count
        command: ["gdbus", "call", "--system", "-d", "org.qsrs.Mock", "-o", "/org/qsrs/Mock", "-m", "org.qsrs.Mock.SnapshotCount"]
        stdout: StdioCollector {
            onStreamFinished: {
                const snapshots = Number(text.match(/uint32 (\d+)/)?.[1] ?? -1)
                console.log("NETWORK_RELOAD_SNAPSHOTS", snapshots)
                Qt.exit(snapshots === 1 ? 0 : 1)
            }
        }
        onExited: code => { if (code !== 0) Qt.exit(1) }
    }
    Timer {
        interval: 100; repeat: true; running: true
        onTriggered: {
            root.ticks++
            if (root.ticks > 60) { console.error("NETWORK_RELOAD_TIMEOUT"); Qt.exit(1); return }
            if (root.generation < 5) {
                if (root.ticks < 5) return
                if (root.backend !== NetworkBackendType.None) { Qt.exit(1); return }
                marker.setText(String(root.generation + 1))
                running = false
                Quickshell.reload(false)
            } else if (root.ticks === 5) {
                step.running = true
            } else if (root.ticks >= 15 && root.backend === NetworkBackendType.NetworkManager && !root.requested) {
                if (Networking.devices.values.length !== 1 || !Networking.linkState.ethernet) { Qt.exit(1); return }
                root.requested = true
                count.running = true
            }
        }
    }
}
