import QtQuick
import QtQuick.Effects
import Quickshell

// A changing source, several hidden crops, and live blur captures model the
// shared wallpaper/material pipeline. No explicit sampling or frame cap.
ShellRoot {
    id: root
    property int phase: 0
    property int samples: 0
    property int swaps: 0
    property int completions: 0
    property color ink: "red"
    property bool measuring: false
    property bool alternate: false
    property bool lateChange: false
    readonly property string out: Quickshell.env("QSRS_CAPTURE_ROOT")

    FloatingWindow {
        id: win
        implicitWidth: 360; implicitHeight: 240
        visible: true
        Rectangle { id: input; anchors.fill: parent; color: root.ink }
        Rectangle { id: replacement; anchors.fill: parent; color: "yellow"; visible: root.alternate }
        ShaderEffectSource {
            id: sceneTexture
            anchors.fill: parent
            sourceItem: root.alternate ? replacement : input
            hideSource: true
            live: true
            visible: false
            onScheduledUpdateCompleted: if (root.phase > 0) ++root.completions
        }
        Item {
            id: material
            anchors.fill: parent
            Repeater {
                model: 6
                Item {
                    required property int index
                    x: index % 3 * 120; y: Math.floor(index / 3) * 120
                    width: 120; height: 120
                    ShaderEffectSource {
                        id: crop
                        anchors.fill: parent
                        sourceItem: sceneTexture
                        sourceRect: Qt.rect(parent.x, parent.y, width, height)
                        textureSize: root.alternate ? Qt.size(96, 96) : Qt.size(60, 60)
                        live: true
                        visible: false
                    }
                    MultiEffect {
                        id: frost
                        anchors.fill: parent
                        source: crop
                        blurEnabled: true; blur: 0.5; blurMax: 16
                    }
                    ShaderEffectSource {
                        anchors.fill: parent
                        sourceItem: frost
                        textureSize: Qt.size(120, 120)
                        hideSource: true
                        live: true
                    }
                }
            }
        }
    }
    Connections {
        target: win._backingWindow
        function onFrameSwapped() {
            if (root.measuring) ++root.swaps
            if (root.lateChange) {
                root.lateChange = false
                // A real change arriving after this frame must still wake
                // the next one; don't turn the optimization into a throttle.
                root.ink = "magenta"
            }
        }
    }
    function fail(message: string): void { console.error("LIVE_CAPTURE_FAIL", message); Qt.exit(1) }
    function shot(name: string, next): void {
        material.grabToImage(r => {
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
                    root.ink = root.samples % 2 === 0 ? "lime" : "blue"
                    return
                }
                root.measuring = false
                console.log("LIVE_CAPTURE_COUNTS", root.samples, root.swaps, root.completions)
                if (root.swaps < 24 || root.swaps > 27 || root.completions !== 0) {
                    root.fail("redundant render, dropped sample or unsolicited completion"); return
                }
                stop()
                root.shot("live", () => {
                    root.phase = 2
                    root.lateChange = true
                    root.ink = "blue"
                    interval = 300
                    start()
                })
            } else if (root.phase === 2) {
                stop()
                if (root.lateChange) { root.fail("late update was never presented"); return }
                root.shot("late", () => {
                    root.phase = 3
                    root.alternate = true
                    sceneTexture.scheduleUpdate()
                    start()
                })
            } else if (root.phase === 3) {
                stop()
                if (root.completions !== 1) { root.fail("explicit live capture completion"); return }
                root.shot("replacement", () => { console.log("LIVE_CAPTURE_PASS"); Qt.exit(0) })
            }
        }
    }
}
