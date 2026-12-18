// A stronger neighbour with the same SSID is not the connected access point.
import QtQuick
import Quickshell
import Quickshell.Networking

ShellRoot {
    id: shell
    Timer { running: true; interval: 20; onTriggered: shell.exercise() }
    function exercise() {
        const n = Networking
        const d = n._wifiComponent.createObject(shell, { dbusPath: "/test/device" })
        const objects = n._objects
        const radio = { ActiveAccessPoint: "/weak", AccessPoints: ["/weak", "/strong"] }
        objects[d.dbusPath] = { [n._wifiIface]: radio }
        function ap(name, strength) {
            return { [n._apIface]: { Ssid: name, Mode: 2, Strength: strength } }
        }
        objects["/weak"] = ap("Home", 31)
        objects["/strong"] = ap("Home", 95)
        objects["/special"] = ap("constructor", 60)
        n._syncWifi(d, {}, null)
        const home = d._nets.Home
        if (home._referenceAp !== "/weak" || home.signalStrength !== 0.31) {
            console.log("wrong connected access point", home._referenceAp, home.signalStrength)
            return Qt.exit(1)
        }
        radio.ActiveAccessPoint = "/"
        radio.AccessPoints.push("/special")
        n._syncWifi(d, {}, null)
        if (d._nets.Home !== home || home._referenceAp !== "/strong" || d._nets.constructor.name !== "constructor")
            return Qt.exit(2)
        radio.AccessPoints = []
        n._syncWifi(d, {}, null)
        Qt.exit(Object.keys(d._nets).length ? 3 : 0)
    }
}
