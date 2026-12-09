import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Services.UPower

ShellRoot {
    id: root
    property int phase: 0
    property int ticks: 0
    function fail(reason) {
        console.error("POWER_OWNER_FAIL", phase, reason)
        Qt.exit(1)
    }
    function request(n) { mock.n = n; mock.running = true }
    Process {
        id: mock
        property int n: 0
        command: ["gdbus", "call", "--system", "-d", "org.qsrs.Mock", "-o", "/org/qsrs/Mock", "-m", "org.qsrs.Mock.ProfileStep", String(n)]
        onExited: code => { if (code !== 0) root.fail("mock command") }
    }
    Timer {
        interval: 100; repeat: true; running: true
        onTriggered: {
            if (++root.ticks > 80) { root.fail("timeout"); return }
            switch (root.phase) {
            case 0:
                if (!PowerProfiles.available || PowerProfiles.holds.length !== 1) return
                root.request(1); root.phase++; break
            case 1:
                if (PowerProfiles.available || PowerProfiles.holds.length !== 0 || PowerProfiles.hasPerformanceProfile) return
                root.request(2); root.phase++; break
            case 2:
                if (PowerProfiles.profile !== PowerProfile.Performance || !PowerProfiles.hasPerformanceProfile) return
                root.request(3); root.phase++; break
            case 3:
                if (PowerProfiles.profile !== PowerProfile.Balanced) return
                root.request(4); root.phase++; break
            case 4:
                if (!PowerProfiles.available || PowerProfiles.confirmedProfile !== PowerProfile.PowerSaver || !PowerProfiles.hasPerformanceProfile) return
                root.request(6); root.phase++; break
            case 5:
                if (mock.running) return
                PowerProfiles.profile = PowerProfile.Performance
                root.phase++; break
            case 6:
                if (PowerProfiles.profile !== PowerProfile.PowerSaver) return
                if (PowerProfiles.confirmedProfile !== PowerProfile.PowerSaver) { root.fail("denied profile was confirmed"); return }
                root.request(5); root.phase++; break
            case 7:
                if (PowerProfiles.available || PowerProfiles.holds.length !== 0 || PowerProfiles.hasPerformanceProfile) return
                console.log("POWER_OWNER_PASS")
                Qt.exit(0)
            }
        }
    }
}
