import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Services.UPower

ShellRoot {
    id: root
    FileView { id: marker; path: Quickshell.statePath("upower-reload-generation"); blockLoading: true; printErrors: false }
    readonly property int generation: parseInt(marker.text() || "0")
    readonly property bool ready: UPower.displayDevice.ready && PowerProfiles.holds.length === 1 && UPower.devices.values.length === 1
    property int ticks: 0
    property int phase: 0
    Process {
        id: mock
        property int n: 2
        command: ["gdbus", "call", "--system", "-d", "org.qsrs.Mock", "-o", "/org/qsrs/Mock", "-m", "org.qsrs.Mock.Step", String(n)]
        onExited: code => { if (code !== 0) { console.error("UPOWER_MOCK_FAILED", n, code); Qt.exit(1) } }
    }
    Process {
        id: count
        command: ["gdbus", "call", "--system", "-d", "org.qsrs.Mock", "-o", "/org/qsrs/Mock", "-m", "org.qsrs.Mock.MouseReads"]
        stdout: StdioCollector {
            onStreamFinished: {
                const reads = Number(text.match(/uint32 (\d+)/)?.[1] ?? -1)
                console.log("UPOWER_RELOAD_READS", reads)
                const devices = UPower.devices.values.map(d => d.model)
                console.log("UPOWER_RELOAD_DEVICES", JSON.stringify(devices))
                Qt.exit(reads === 1 && devices.length === 2 && devices.includes("Mouse") && devices.includes("Test Battery") ? 0 : 1)
            }
        }
        onExited: code => { if (code !== 0) Qt.exit(1) }
    }
    Timer {
        interval: 100; repeat: true; running: true
        onTriggered: {
            if (++root.ticks > 70) { console.error("UPOWER_RELOAD_TIMEOUT", root.phase); Qt.exit(1); return }
            if (root.generation < 5) {
                if (root.ticks < 5 || !root.ready) return
                marker.setText(String(root.generation + 1))
                running = false
                Quickshell.reload(false)
            } else if (root.phase === 0 && root.ready) {
                mock.running = true
                root.phase = 1
            } else if (root.phase === 1 && UPower.devices.values.some(d => d.model === "Mouse")) {
                mock.n = 4
                mock.running = true
                root.phase = 2
            } else if (root.phase === 2 && PowerProfiles.degradationReason === PerformanceDegradationReason.HighTemperature) {
                root.phase = 3
                root.ticks = 0
            } else if (root.phase === 3 && root.ticks >= 5) {
                root.phase = 4
                count.running = true
            }
        }
    }
}
