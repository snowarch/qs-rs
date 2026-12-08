import QtQuick
import Quickshell

// Native springs and Qt animations must advance on the same logical clock,
// including when the GUI thread misses several refreshes.
ShellRoot {
    id: root
    property real reference: 0
    property real maxError: 0
    property bool stalled: false
    property bool compared: false
    SpringValue {
        id: spring
        emerge: ({response: 450, bounce: 0, curve: [0,0,1,1]})
    }
    NumberAnimation {
        id: referenceAnimation
        target: root
        property: "reference"
        from: 0; to: 1; duration: 450
        onFinished: Qt.callLater(() => {
            console.log("SPRING_CLOCK", root.maxError, spring.value, root.compared)
            Qt.exit(root.stalled && root.compared && root.maxError < 0.09 && spring.value === 1 ? 0 : 1)
        })
    }
    Connections {
        target: spring
        function onValueChanged() {
            if (spring.value > 0.12 && !root.stalled) {
                root.stalled = true
                const until = Date.now() + 150
                while (Date.now() < until) {}
            }
            // Compare after both animations have received the same clock update.
            Qt.callLater(() => {
                if (root.stalled && root.reference > 0.5) {
                    root.compared = true
                    root.maxError = Math.max(root.maxError, Math.abs(root.reference - spring.value))
                }
            })
        }
    }
    Component.onCompleted: {
        referenceAnimation.start()
        spring.to = 1
    }
}
