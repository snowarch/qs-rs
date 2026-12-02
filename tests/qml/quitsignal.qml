import QtQuick
import Quickshell
import Quickshell.Io

// Driven by tests/quitsignal/wrap.sh: SIGTERM quits the event loop (exit 0) instead of killing; a Process child ends
// with the shell, a detached one stays.
ShellRoot {
	Process { id: owned; command: ["sleep", "3127"]; running: true; onStarted: console.log("READY") }
	Component.onCompleted: Quickshell.execDetached(["sleep", "3128"])
}
