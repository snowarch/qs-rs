import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Networking

ShellRoot {
    id: root
    property int phase: 0
    property int ticks: 0
    property int connectionChanges: 0
    Connections {
        target: Networking
        function onConnectionsChanged() { root.connectionChanges++ }
    }
    function fail(message) { console.error("NETWORK_RECONNECT_FAIL", phase, message); Qt.exit(1) }
    function step(n) { mock.n = n; mock.running = true }
    Process {
        id: mock
        property int n: 0
        command: ["gdbus", "call", "--system", "-d", "org.qsrs.Mock", "-o", "/org/qsrs/Mock", "-m", "org.qsrs.Mock.Step", String(n)]
        onExited: code => { if (code !== 0) root.fail("mock failed: " + code) }
    }
    Timer {
        interval: 100; repeat: true; running: true
        onTriggered: {
            if (++root.ticks > 80) { root.fail("timeout"); return }
            const devices = Networking.devices.values
            const link = Networking.linkState
            switch (root.phase) {
            case 0:
                if (root.ticks < 5) return
                if (Networking.backend !== NetworkBackendType.None || devices.length !== 0) { root.fail("missing service"); return }
                root.step(1); root.phase++; break
            case 1:
                if (Networking.backend !== NetworkBackendType.NetworkManager || devices.length !== 1) return
                if (devices[0].name !== "wire1" || !devices[0].connected || !Networking.wifiEnabled
                    || Networking.connectivity !== NetworkConnectivity.Full) { root.fail("first owner snapshot"); return }
                if (!link.ethernet || link.wifiDevice || link.name !== "Wired: profile" || link.connectivity !== "full") { root.fail("wired state"); return }
                root.step(2); root.phase++; break
            case 2:
                if (Networking.backend !== NetworkBackendType.None) return
                if (devices.length !== 0 || Networking.wifiEnabled || Networking.wifiHardwareEnabled
                    || Networking.connectivity !== NetworkConnectivity.Unknown) { root.fail("stale manager after service loss"); return }
                if (link.ethernet || link.wifi || link.name !== "" || link.strength !== 0 || link.connectivity !== "unknown") { root.fail("stale link"); return }
                root.step(3); root.phase++; break
            case 3:
                if (Networking.backend !== NetworkBackendType.NetworkManager || devices.length !== 2) return
                if (!devices.some(d => d.name === "wifi2" && d.connected) || !Networking.wifiEnabled
                    || Networking.connectivity !== NetworkConnectivity.Portal) { root.fail("replacement owner snapshot"); return }
                if (link.ethernet || !link.wifi || !link.wifiDevice || link.name !== "Wi-Fi: profile" || link.strength !== 35 || link.connectivity !== "portal") { root.fail("wifi state"); return }
                root.connectionChanges = 0
                root.step(4); root.phase++; break
            case 4:
                if (link.strength !== 52) return
                if (root.connectionChanges !== 0) { root.fail("RSSI triggered connection refresh"); return }
                root.step(5); root.phase++; break
            case 5:
                if (link.connectivity !== "limited") return
                if (link.wifi || link.wifiStatus !== "limited" || link.strength !== 52 || root.connectionChanges !== 1) { root.fail("limited link"); return }
                root.step(6); root.phase++; break
            case 6:
                if (link.name !== "USB") return
                if (!link.ethernet || link.strength !== 52) { root.fail("switch primary to cable"); return }
                console.log("NETWORK_RECONNECT_PASS")
                Qt.exit(0)
            }
        }
    }
}
