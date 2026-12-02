import QtQuick
import Quickshell

// A Region holds a pixel when its centre is inside the shape: every rounded corner and ellipse is the same curve turned,
// a radius keeps its fraction, an item's region follows its scale, and a corner left at 0 stays square.
ShellRoot {
    id: root
    property var errors: []
    function check(name, ok) { if (!ok) errors.push(name) }
    function symmetric(region, x0, y0, w, h) {
        for (let y = 0; y < h; ++y)
            for (let x = 0; x < w; ++x) {
                const held = region.holds(x0 + x, y0 + y)
                if (held !== region.holds(x0 + w - 1 - x, y0 + y) || held !== region.holds(x0 + x, y0 + h - 1 - y)) return false
            }
        return true
    }

    property Region rounded: Region { width: 40; height: 40; radius: 10 }
    property Region wide: Region { width: 40; height: 40; radius: 10.5 }
    property Region disc: Region { shape: RegionShape.Ellipse; width: 21; height: 21 }
    property Region squared: Region { width: 40; height: 40; radius: 10; topLeftRadius: 0 }
    property Region pill: Region { width: 30; height: 100; radius: 999 }
    property Region scaled: Region { item: pane; radius: 12 }

    PanelWindow {
        implicitWidth: 200; implicitHeight: 100
        Rectangle { id: pane; x: 50; y: 10; width: 60; height: 60; scale: 0.5 }
    }

    Timer {
        interval: 100; running: true
        onTriggered: {
            root.check("rounded.symmetric", root.symmetric(root.rounded, 0, 0, 40, 40))
            root.check("rounded.corner", !root.rounded.holds(0, 0) && !root.rounded.holds(2, 2) && root.rounded.holds(3, 3))
            root.check("rounded.edges", root.rounded.holds(0, 20) && root.rounded.holds(39, 20) && !root.rounded.holds(40, 20))
            root.check("wide.fraction", root.wide.holds(3, 3) && !root.wide.holds(3, 2) && root.rounded.holds(3, 2))
            root.check("disc.symmetric", root.symmetric(root.disc, 0, 0, 21, 21) && root.disc.holds(10, 0) && !root.disc.holds(1, 1))
            root.check("squared.corner", root.squared.holds(0, 0) && !root.squared.holds(39, 0))
            root.check("pill.ends", root.symmetric(root.pill, 0, 0, 30, 100) && root.pill.holds(15, 0) && !root.pill.holds(0, 5))
            root.check("scaled.symmetric", root.symmetric(root.scaled, 65, 25, 30, 30) && !root.scaled.holds(64, 40) && root.scaled.holds(65, 40))
            root.check("scaled.radius", !root.scaled.holds(66, 26) && root.scaled.holds(67, 27))
            if (root.errors.length) console.log("FAILED: " + root.errors.join(", "))
            Qt.exit(root.errors.length ? 1 : 0)
        }
    }
}
