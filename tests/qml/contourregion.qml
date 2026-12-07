import QtQuick
import Quickshell

ShellRoot {
    id: root
    property Region mask: Region {}
    property int notifications: 0
    Connections {
        target: root.mask
        function onChanged() { root.notifications++ }
    }
    Timer {
        interval: 1; running: true
        onTriggered: {
            const hole = [Qt.point(3, 3), Qt.point(7, 3), Qt.point(7, 7), Qt.point(3, 7)]
            root.mask.setOutsideContour(hole, Qt.rect(0, 0, 10, 10), Qt.size(10, 10))
            let ok = root.notifications === 1
            for (let y = 0; y < 10; ++y)
                for (let x = 0; x < 10; ++x)
                    ok = ok && root.mask.holds(x, y) === (x < 9 && y < 9 && !(x >= 3 && x < 7 && y >= 2 && y < 7))
            root.mask.setOutsideContour(hole, Qt.rect(0, 0, 10, 10), Qt.size(10, 10))
            ok = ok && root.notifications === 1
            root.mask.setOutsideContour([], Qt.rect(0, 0, 10, 10), Qt.size(10, 10))
            ok = ok && root.notifications === 2 && !root.mask.holds(0, 0)
            if (!ok) console.error("Contour raster or atomic update mismatch")
            Qt.exit(ok ? 0 : 1)
        }
    }
}
