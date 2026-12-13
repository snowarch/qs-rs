#!/usr/bin/env python3
import dbus
import dbus.service
from dbus.mainloop.glib import DBusGMainLoop
from gi.repository import GLib

NM = "org.freedesktop.NetworkManager"
ROOT = "/org/freedesktop/NetworkManager"
DEV = NM + ".Device"
WIRED = DEV + ".Wired"
WIFI = DEV + ".Wireless"
ACTIVE = NM + ".Connection.Active"
AP = NM + ".AccessPoint"
PROPS = "org.freedesktop.DBus.Properties"
LINK = ROOT + "/ActiveConnection/1"
VPN = ROOT + "/ActiveConnection/2"
CABLE = ROOT + "/ActiveConnection/3"
ACCESS = ROOT + "/AccessPoint/1"
NEARBY = ROOT + "/AccessPoint/2"


class Properties(dbus.service.Object):
    @dbus.service.signal(PROPS, signature="sa{sv}as")
    def PropertiesChanged(self, interface, changed, invalidated):
        pass


class Manager(dbus.service.Object):
    @dbus.service.method("org.freedesktop.DBus.ObjectManager", out_signature="a{oa{sa{sv}}}")
    def GetManagedObjects(self):
        self.snapshots += 1
        wireless = self.generation == 2
        objects = {
            dbus.ObjectPath(ROOT): {
                NM: {"WirelessEnabled": dbus.Boolean(True),
                     "WirelessHardwareEnabled": dbus.Boolean(True),
                     "Connectivity": dbus.UInt32(2 if wireless else 4),
                     "ActiveConnections": dbus.Array([VPN, LINK], signature="o"),
                     "PrimaryConnection": dbus.ObjectPath(VPN)}
            },
            dbus.ObjectPath(ROOT + "/Devices/1"): {
                DEV: {"DeviceType": dbus.UInt32(2 if wireless else 1), "Interface": "wifi2" if wireless else "wire1",
                      "State": dbus.UInt32(100), "Managed": dbus.Boolean(True),
                      "InterfaceFlags": dbus.UInt32(0x10000),
                      "ActiveConnection": dbus.ObjectPath(LINK),
                      "AvailableConnections": dbus.Array([], signature="o")},
                WIFI if wireless else WIRED: {"ActiveAccessPoint": dbus.ObjectPath(ACCESS),
                    "AccessPoints": dbus.Array([ACCESS, NEARBY], signature="o")} if wireless else {"Speed": dbus.UInt32(1000)}
            },
            dbus.ObjectPath(LINK): {ACTIVE: {"Type": "802-11-wireless" if wireless else "802-3-ethernet",
                                          "Id": "Wi-Fi: profile" if wireless else "Wired: profile", "State": dbus.UInt32(2)}},
            dbus.ObjectPath(VPN): {ACTIVE: {"Type": "vpn", "Id": "VPN", "State": dbus.UInt32(2)}}
        }
        if wireless:
            objects[ROOT][NM].update(ActiveConnections=dbus.Array([VPN, CABLE, LINK], signature="o"),
                                     PrimaryConnection=dbus.ObjectPath(LINK))
            objects[dbus.ObjectPath(CABLE)] = {ACTIVE: {"Type": "802-3-ethernet", "Id": "USB", "State": dbus.UInt32(2)}}
            objects[dbus.ObjectPath(ROOT + "/Devices/2")] = {
                DEV: {"DeviceType": dbus.UInt32(1), "Interface": "usb0", "State": dbus.UInt32(100),
                      "ActiveConnection": dbus.ObjectPath(CABLE), "AvailableConnections": dbus.Array([], signature="o")},
                WIRED: {"Speed": dbus.UInt32(1000)}}
            for path, strength in [(ACCESS, 35), (NEARBY, 90)]:
                objects[dbus.ObjectPath(path)] = {AP: {"Ssid": dbus.ByteArray(b"test"), "Mode": dbus.UInt32(2),
                                                      "Strength": dbus.Byte(strength)}}
        return objects


class Mock(dbus.service.Object):
    @dbus.service.method("org.qsrs.Mock", out_signature="u")
    def SnapshotCount(self):
        return manager.snapshots

    @dbus.service.method("org.qsrs.Mock", in_signature="i")
    def Step(self, step):
        if step == 1:
            manager.generation = 1
            bus.request_name(NM, dbus.bus.NAME_FLAG_DO_NOT_QUEUE)
        elif step == 2:
            bus.release_name(NM)
        elif step == 3:
            manager.generation = 2
            bus.request_name(NM, dbus.bus.NAME_FLAG_DO_NOT_QUEUE)
        elif step == 4:
            access.PropertiesChanged(AP, {"Strength": dbus.Byte(52)}, [])
        elif step == 5:
            nm.PropertiesChanged(NM, {"Connectivity": dbus.UInt32(3)}, [])
        elif step == 6:
            nm.PropertiesChanged(NM, {"PrimaryConnection": dbus.ObjectPath(CABLE)}, [])


DBusGMainLoop(set_as_default=True)
bus = dbus.SystemBus()
manager = Manager(bus, "/org/freedesktop")
manager.generation = 0
manager.snapshots = 0
nm = Properties(bus, ROOT)
access = Properties(bus, ACCESS)
mock = Mock(bus, "/org/qsrs/Mock")
name = dbus.service.BusName("org.qsrs.Mock", bus)
GLib.MainLoop().run()
