import QtQuick
import Quickshell

// A closure made inside a loop gives each turn a scope of its own on the JS heap. With a property written before the
// loop, a collection while Qt 6.12.0 makes that scope reads a bad value off the JS stack, and the shell died drawing
// ANSi's clock. 6.12.1 doesn't. wrap.sh collects on every allocation, so the first paints find it.
ShellRoot {
    id: root
    readonly property var glyphs: [["#.#", "###"], ["##.", ".##"], ["###", "#.#"]]
    property int painted: 0

    FloatingWindow {
        implicitWidth: 60
        implicitHeight: 20
        Canvas {
            id: canvas
            anchors.fill: parent
            onPaint: {
                const ctx = getContext("2d")
                ctx.reset()
                const w = canvas.width / 9
                let left = 0
                ctx.fillStyle = "white"
                for (const glyph of root.glyphs) {
                    const on = (x, y) => glyph[y][x] === "#"
                    for (let y = 0; y < 2; y++)
                        for (let x = 0; x < 3; x++)
                            if (on(x, y)) ctx.fillRect((left + x) * w, y * w, w, w)
                    left += 3
                }
            }
            onPainted: if (++root.painted === 40) Qt.exit(0)
        }
    }
    Timer { interval: 10; running: true; repeat: true; onTriggered: canvas.requestPaint() }
}
