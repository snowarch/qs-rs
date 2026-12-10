import QtQuick
import Quickshell

// A manually sampled texture chain must present one frame per sample, not a
// second frame requested by the capture itself. Exercise the rendered pixels
// and subsequent updates too: a lower frame count alone is not correctness.
ShellRoot {
    id: root
    property int phase: 0
    property int samples: 0
    property int swaps: 0
    property int capturesA: 0
    property int capturesB: 0
    property color ink: "red"
    property bool measuring: false
    property bool automatic: false
    property bool alternate: false
    property bool followup: false
    readonly property string out: Quickshell.env("QSRS_CAPTURE_ROOT")

    FloatingWindow {
        id: win
        implicitWidth: 160; implicitHeight: 120
        visible: true
        Rectangle { id: input; anchors.fill: parent; color: root.ink }
        Rectangle { id: other; anchors.fill: parent; color: "yellow"; visible: root.alternate }
        ShaderEffectSource {
            id: a
            anchors.fill: parent
            sourceItem: root.alternate ? other : input
            hideSource: true
            live: root.automatic
            onScheduledUpdateCompleted: {
                if (root.measuring) ++root.capturesA
                if (root.followup) {
                    root.followup = false
                    Qt.callLater(() => root.sample("magenta"))
                }
            }
        }
        ShaderEffect { id: middle; anchors.fill: parent; property var source: a }
        ShaderEffectSource {
            id: b
            anchors.fill: parent
            sourceItem: middle
            hideSource: true
            live: root.automatic
            onScheduledUpdateCompleted: if (root.measuring) ++root.capturesB
        }
    }
    Connections {
        target: win._backingWindow
        function onFrameSwapped() { if (root.measuring) ++root.swaps }
    }
    function sample(col: color): void {
        root.ink = col
        a.scheduleUpdate()
        b.scheduleUpdate()
    }
    function fail(message: string): void {
        console.error("MANUAL_CAPTURE_FAIL", message)
        Qt.exit(1)
    }
    function shot(name: string, next): void {
        b.grabToImage(r => {
            if (!r.saveToFile(root.out + "/" + name + ".png")) { root.fail(name); return }
            next()
        })
    }
    Timer {
        id: sequence
        interval: 500; running: true; repeat: true
        onTriggered: {
            if (root.phase === 0) {
                root.measuring = true
                root.phase = 1
                interval = 100
                return
            }
            if (root.phase === 1) {
                if (root.samples < 24) {
                    ++root.samples
                    root.sample(root.samples % 2 === 0 ? "lime" : "blue")
                    return
                }
                root.measuring = false
                console.log("MANUAL_CAPTURE_COUNTS", root.samples, root.swaps, root.capturesA, root.capturesB)
                if (root.capturesA !== 24 || root.capturesB !== 24 || root.swaps < 24 || root.swaps > 27) {
                    root.fail("capture count or redundant render"); return
                }
                stop()
                root.shot("manual", () => { root.automatic = true; root.phase = 2; interval = 250; start() })
            } else if (root.phase === 2) {
                // Automatic propagation must continue when a manual layer is
                // switched back to live, without an explicit sample.
                root.ink = "red"
                root.phase = 3
            } else if (root.phase === 3) {
                stop()
                root.shot("live", () => {
                    root.automatic = false
                    root.followup = true
                    root.sample("blue")
                    root.phase = 4
                    start()
                })
            } else if (root.phase === 4) {
                stop()
                if (root.followup) { root.fail("completion not delivered"); return }
                root.shot("followup", () => {
                    root.alternate = true
                    a.scheduleUpdate(); b.scheduleUpdate()
                    root.phase = 5
                    start()
                })
            } else if (root.phase === 5) {
                stop()
                root.shot("replacement", () => { console.log("MANUAL_CAPTURE_PASS"); Qt.exit(0) })
            }
        }
    }
}
