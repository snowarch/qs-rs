pragma Singleton
import QtQml
import Quickshell.Services.UPower

// power-profiles-daemon state. Writing `profile` asks the daemon; the value it confirms comes
// back through PropertiesChanged.
QtObject {
    id: root
    property int profile: PowerProfile.Balanced
    property bool hasPerformanceProfile: false
    property int degradationReason: PerformanceDegradationReason.None
    property var holds: []
    property bool _syncing: false
    readonly property bool available: _available
    property bool _available: false
    readonly property int confirmedProfile: _confirmedProfile
    property int _confirmedProfile: PowerProfile.Balanced

    onProfileChanged: {
        if (_syncing) return
        if (profile === PowerProfile.Performance && !hasPerformanceProfile) {
            console.warn("PowerProfiles: cannot request the performance profile, it is not present on this device")
            root._restoreConfirmed()
            return
        }
        PowerProfilesCore.setActiveProfile(PowerProfile._wire[profile] ?? "balanced")
    }

    function _profile(wire) { return Math.max(0, PowerProfile._wire.indexOf(wire)) }

    function _restoreConfirmed() {
        root._syncing = true
        root.profile = root.confirmedProfile
        root._syncing = false
    }

    function _apply(p) {
        root._syncing = true
        if (p.ActiveProfile !== undefined) {
            root.profile = root._profile(p.ActiveProfile)
            root._confirmedProfile = root.profile
        }
        if (p.Profiles !== undefined) root.hasPerformanceProfile = p.Profiles.some(e => e.Profile === "performance")
        if (p.PerformanceDegraded !== undefined)
            root.degradationReason = ({ "lap-detected": PerformanceDegradationReason.LapDetected,
                                        "high-operating-temperature": PerformanceDegradationReason.HighTemperature })[p.PerformanceDegraded]
                                     ?? PerformanceDegradationReason.None
        if (p.ActiveProfileHolds !== undefined)
            root.holds = p.ActiveProfileHolds.map(h => ({ profile: root._profile(h.Profile), applicationId: h.ApplicationId ?? "", reason: h.Reason ?? "" }))
        root._syncing = false
    }

    property Connections _core: Connections {
        target: PowerProfilesCore
        function onSnapshot(json) {
            root._apply(JSON.parse(json))
            root._available = true
        }
        function onPropertiesChanged(json) {
            if (root.available) root._apply(JSON.parse(json))
        }
        function onProfileRejected() { root._restoreConfirmed() }
        function onServiceLost() {
            root._available = false
            root._apply({ ActiveProfile: "balanced", Profiles: [], PerformanceDegraded: "", ActiveProfileHolds: [] })
        }
    }
}
