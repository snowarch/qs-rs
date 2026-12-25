import QtQuick
import Quickshell

// A panel built in the background while something moves must not cost the motion its frames. A slide runs for the whole
// test; one second in, a loader builds thousands of objects. wrap.sh reads the frames drawn meanwhile.
ShellRoot {
    id: root
    property real value: 0
    property real began: 0
    property real last: 0
    property var gaps: []
    NumberAnimation on value { from: 0; to: 1000000; duration: 1000000; running: true }

    FloatingWindow {
        id: win
        implicitWidth: 200
        implicitHeight: 100
        color: "black"
        Rectangle { width: 20; height: 20; color: "red"; x: root.value % 180 }
    }
    Connections {
        target: win._backingWindow
        function onFrameSwapped() {
            const now = Date.now()
            if (loader.loading) root.gaps.push(now - root.last)
            root.last = now
        }
    }
    LazyLoader {
        id: loader
        component: Item {
            Repeater {
                model: 6000
                Item {
                    required property int index
                    readonly property string label: "row " + index
                    Rectangle { width: parent.index % 90; height: 4; Text { text: "" + parent.width } }
                }
            }
        }
        onActiveChanged: {
            if (!active) return
            const sorted = root.gaps.slice().sort((a, b) => a - b)
            const late = sorted.filter(gap => gap > 25).length
            console.log(`built in ${Date.now() - root.began} ms, ${sorted.length} frames, median ${sorted[sorted.length >> 1]} ms, worst ${sorted[sorted.length - 1]} ms, late ${late}`)
            Qt.exit(sorted.length > 10 && late <= sorted.length / 5 ? 0 : 1)
        }
    }
    Timer { interval: 1500; running: true; onTriggered: { root.began = Date.now(); loader.loading = true } }
}
