import QtQuick
import Quickshell
import Quickshell.Wayland

// Normal surfaces follow the usable output; Ignore surfaces use the full output.
ShellRoot {
    PanelWindow {
        WlrLayershell.namespace: "qsrs:ui-reserve-left"
        WlrLayershell.layer: WlrLayer.Background
        anchors.left: true
        margins.left: 4
        implicitWidth: 1
        implicitHeight: 1
        exclusiveZone: 96
        color: "transparent"
        mask: Region {}
    }
    PanelWindow {
        WlrLayershell.namespace: "qsrs:ui-reserve-bottom"
        WlrLayershell.layer: WlrLayer.Background
        anchors.bottom: true
        margins.bottom: 6
        implicitWidth: 1
        implicitHeight: 1
        exclusiveZone: 44
        color: "transparent"
        mask: Region {}
    }
    PanelWindow {
        WlrLayershell.namespace: "qsrs:ui-normal"
        WlrLayershell.layer: WlrLayer.Top
        anchors.bottom: true
        implicitWidth: 200
        implicitHeight: 100
        exclusiveZone: 0
        color: "red"
    }
    PanelWindow {
        WlrLayershell.namespace: "qsrs:ui-ignore"
        WlrLayershell.layer: WlrLayer.Top
        anchors.top: true
        implicitWidth: 200
        implicitHeight: 100
        exclusionMode: ExclusionMode.Ignore
        color: "blue"
    }
}
