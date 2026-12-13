import QtQuick
import Quickshell
import Quickshell.Wayland

// A background can become exposed again while its updates are still disabled
// (the shell resumes after the fullscreen window leaves). Qt Wayland consumes
// the frame callback then, but the skipped expose render strands its pending
// request. Re-enabling updates must draw the changed scene and keep animating.
// The wrapper uses Niri, whose occluded surfaces stop getting frame callbacks.
ShellRoot {
    id: root
    property int frames: 0
    property int pausedAt: 0
    property int resumedAt: 0
    property int phase: 0

    PanelWindow {
        id: background
        anchors { top: true; bottom: true; left: true; right: true }
        WlrLayershell.layer: WlrLayer.Background
        WlrLayershell.namespace: "updates-reexpose"
        exclusionMode: ExclusionMode.Ignore
        color: root.phase < 3 ? "red" : "lime"
        Rectangle {
            width: 40; height: 40; color: "blue"
            NumberAnimation on rotation { from: 0; to: 360; duration: 500; loops: Animation.Infinite }
        }
    }
    FloatingWindow {
        id: cover
        visible: false
        color: "black"
        implicitWidth: 800; implicitHeight: 600
    }
    Connections {
        target: background._backingWindow
        function onFrameSwapped() { root.frames++ }
    }
    function fail(message: string): void {
        console.log("FAILED", message)
        Qt.exit(1)
    }
    Timer {
        interval: 500; repeat: true; running: true
        onTriggered: {
            root.phase++
            if (root.phase === 2) {
                if (root.frames === 0) return root.fail("no initial frames")
                cover.visible = true
                cover._backingWindow.showFullScreen()
            }
            if (root.phase === 4) {
                background.updatesEnabled = false
                root.pausedAt = root.frames
            }
            if (root.phase === 6) cover.visible = false
            if (root.phase === 7) {
                if (root.frames !== root.pausedAt) return root.fail("drew while paused")
                root.resumedAt = root.frames
                background.updatesEnabled = true
            }
            if (root.phase === 10) {
                const frames = root.frames - root.resumedAt
                if (frames < 10) return root.fail("only " + frames + " frames after re-exposure")
                console.log("PASS re-exposure resumed", frames, "frames")
                Qt.exit(0)
            }
        }
    }
}
