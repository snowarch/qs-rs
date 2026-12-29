import QtQuick
import Quickshell
import Quickshell.Io

// Driven by tests/quitsignal/wrap.sh: SIGTERM quits the event loop (exit 0) instead of killing; a Process child ends
// with the shell, a detached one stays. The animation never ends: it is still running when the application goes.
ShellRoot {
	id: root
	property real turn: 0
	NumberAnimation on turn { from: 0; to: 1; duration: 1000; loops: Animation.Infinite }
	Process { id: owned; command: ["sleep", "3127"]; running: true; onStarted: console.log("READY") }
	Component.onCompleted: Quickshell.execDetached(["sleep", "3128"])
}
