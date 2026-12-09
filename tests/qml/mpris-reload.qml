import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Services.Mpris

ShellRoot {
    id: root
    FileView { id: marker; path: Quickshell.statePath("mpris-reload-generation"); blockLoading: true; printErrors: false }
    readonly property int generation: parseInt(marker.text() || "0")
    readonly property MprisPlayer player: Mpris.players.values[0] ?? null
    property int ticks: 0
    property int phase: 0
    Process {
        id: replace
        command: ["gdbus", "call", "--session", "-d", "org.qsrs.Mock", "-o", "/org/qsrs/Mock", "-m", "org.qsrs.Mock.ReplacePlayer"]
        onExited: code => { if (code !== 0) Qt.exit(1) }
    }
    Process {
        id: count
        command: ["gdbus", "call", "--session", "-d", "org.qsrs.Mock", "-o", "/org/qsrs/Mock", "-m", "org.qsrs.Mock.ReadCount"]
        stdout: StdioCollector {
            onStreamFinished: {
                const reads = Number(text.match(/uint32 (\d+)/)?.[1] ?? -1)
                console.log("MPRIS_RELOAD_READS", reads)
                Qt.exit(reads === 2 ? 0 : 1)
            }
        }
        onExited: code => { if (code !== 0) Qt.exit(1) }
    }
    Timer {
        interval: 100; repeat: true; running: true
        onTriggered: {
            if (++root.ticks > 70) { console.error("MPRIS_RELOAD_TIMEOUT", root.phase); Qt.exit(1); return }
            if (root.generation < 5) {
                if (root.ticks < 5 || root.player?.identity !== "Mock Player" || !root.player.positionSupported) return
                marker.setText(String(root.generation + 1))
                running = false
                Quickshell.reload(false)
            } else if (root.phase === 0 && root.player?.identity === "Mock Player" && root.player.positionSupported) {
                replace.running = true
                root.phase = 1
            } else if (root.phase === 1 && !root.player) {
                root.phase = 2
            } else if (root.phase === 2 && root.player?.identity === "Replacement Player" && root.player.positionSupported) {
                root.phase = 3
                root.ticks = 0
            } else if (root.phase === 3 && root.ticks >= 5) {
                if (Mpris.players.values.length !== 1) { Qt.exit(1); return }
                root.phase = 4
                count.running = true
            }
        }
    }
}
