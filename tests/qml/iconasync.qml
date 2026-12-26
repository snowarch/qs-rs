// Icons asked for in the background while the config asks which ones exist: the theme's loader is one for the process and
// guards nothing, so the GUI thread reads it for both. Leaving with some still asked for keeps neither thread waiting.
import QtQuick
import Quickshell

ShellRoot {
	id: root
	readonly property var names: ["folder", "user-home", "system-run", "firefox", "kitty", "utilities-terminal", "audio-volume-high", "network-wireless",
		"battery", "edit-copy", "document-open", "preferences-system", "application-x-executable", "media-playback-start", "go-next", "help-about"]
	property int ready: 0
	property int round: 0

	Item {
		Repeater {
			model: 96
			Image {
				required property int index
				asynchronous: true
				cache: false
				source: "image://icon/" + root.names[(index + root.round) % root.names.length] + "?fallback=folder"
				sourceSize: Qt.size(16 + (index * 7 + root.round) % 90, 16 + (index * 7 + root.round) % 90)
				onStatusChanged: if (status === Image.Ready || status === Image.Error) root.ready++
			}
		}
	}
	Timer {
		interval: 2
		repeat: true
		running: true
		onTriggered: {
			for (let i = 0; i < 60; i++) Quickshell.hasThemeIcon(root.names[i % root.names.length] + (i % 3 === 0 ? "-" + root.round + "-" + i : ""))
			if (root.ready < 96 * (root.round + 1)) return
			if (++root.round < 20) return
			Qt.callLater(Qt.exit, 0)
		}
	}
}
