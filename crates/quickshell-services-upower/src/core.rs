//! UPower and power-profiles-daemon clients on the system bus. Each core is one task on the D-Bus
//! thread: initial GetAll, then a signal stream; properties reach QML as JSON objects.

#[cxx_qt::bridge]
pub mod qobject {
    unsafe extern "C++" {
        include!("cxx-qt-lib/qstring.h");
        type QString = cxx_qt_lib::QString;
    }

    extern "RustQt" {
        #[qobject]
        #[qml_element = "UPowerCore"]
        #[qml_singleton]
        type UPowerCore = super::UPowerCoreRust;

        /// `path` is "/" for the UPower object itself (OnBattery, ...).
        #[qsignal]
        #[cxx_name = "propertiesChanged"]
        fn properties_changed(self: Pin<&mut UPowerCore>, path: QString, json: QString);
        #[qsignal]
        #[cxx_name = "displayDevice"]
        fn display_device(self: Pin<&mut UPowerCore>, path: QString);
        #[qsignal]
        #[cxx_name = "deviceRemoved"]
        fn device_removed(self: Pin<&mut UPowerCore>, path: QString);

        #[qobject]
        #[qml_element = "PowerProfilesCore"]
        #[qml_singleton]
        type PowerProfilesCore = super::PowerProfilesCoreRust;

        #[qinvokable]
        #[cxx_name = "setActiveProfile"]
        fn set_active_profile(self: &PowerProfilesCore, profile: &QString);
        #[qsignal]
        #[cxx_name = "propertiesChanged"]
        fn properties_changed(self: Pin<&mut PowerProfilesCore>, json: QString);
        #[qsignal]
        fn snapshot(self: Pin<&mut PowerProfilesCore>, json: QString);
        #[qsignal]
        #[cxx_name = "serviceLost"]
        fn service_lost(self: Pin<&mut PowerProfilesCore>);
        #[qsignal]
        #[cxx_name = "profileRejected"]
        fn profile_rejected(self: Pin<&mut PowerProfilesCore>);
    }

    impl cxx_qt::Initialize for UPowerCore {}
    impl cxx_qt::Threading for UPowerCore {}
    impl cxx_qt::Initialize for PowerProfilesCore {}
    impl cxx_qt::Threading for PowerProfilesCore {}
}

use core::pin::Pin;
use cxx_qt::{CxxQtType, Threading};
use cxx_qt_lib::QString;
use qs_dbus::rt::{next, subscribe, Subscription};
use qs_dbus::zbus::{self, Proxy};
use qs_dbus::{get_all, props_json, signals_from, Bus};
use std::collections::HashMap;
use std::sync::{Arc, Mutex};
use std::future::{Future, poll_fn};
use std::pin::pin;
use std::task::Poll;
use zbus::export::futures_core::Stream;
use zbus::zvariant::{OwnedObjectPath, OwnedValue, Value};

const UPOWER: &str = "org.freedesktop.UPower";
const UPOWER_PATH: &str = "/org/freedesktop/UPower";
const DEVICE_IFACE: &str = "org.freedesktop.UPower.Device";
const PROPS_IFACE: &str = "org.freedesktop.DBus.Properties";

#[derive(Default)]
pub struct UPowerCoreRust {
    subscription: Option<Subscription>,
}

fn json_of(props: &HashMap<String, OwnedValue>) -> String {
    props_json(props.iter().map(|(k, v)| (k, &**v)))
}

impl cxx_qt::Initialize for qobject::UPowerCore {
    fn initialize(mut self: Pin<&mut Self>) {
        let qt = self.qt_thread();
        self.as_mut().rust_mut().subscription = Some(subscribe(async move {
            let props = |path: String, json: String| {
                let _ = qt.queue(move |this| this.properties_changed(QString::from(&path), QString::from(&json)));
            };
            let run = async {
                let conn = Bus::System.connect().await?;
                let mut stream = signals_from(&conn, UPOWER).await?;
                let fetch = |path: String| {
                    let conn = conn.clone();
                    async move {
                        match get_all(&conn, UPOWER, &path, DEVICE_IFACE).await {
                            Ok(p) => props(path, json_of(&p)),
                            Err(e) => quickshell::qs_log!(warn, "quickshell.service.upower", "could not read {path}: {e}"),
                        }
                    }
                };
                props("/".into(), json_of(&get_all(&conn, UPOWER, UPOWER_PATH, UPOWER).await?));
                let upower = Proxy::new(&conn, UPOWER, UPOWER_PATH, UPOWER).await?;
                let display: OwnedObjectPath = upower.call("GetDisplayDevice", &()).await?;
                fetch(display.to_string()).await;
                let path = display.to_string();
                let _ = qt.queue(move |this| this.display_device(QString::from(&path)));
                let devices: Vec<OwnedObjectPath> = upower.call("EnumerateDevices", &()).await?;
                for d in &devices {
                    fetch(d.to_string()).await;
                }
                while let Some(msg) = next(&mut stream).await {
                    let msg = msg?;
                    let header = msg.header();
                    let (Some(member), Some(path)) = (header.member(), header.path()) else { continue };
                    // The connection is shared and a well-known sender is not checked on this side: NetworkManager's
                    // DeviceAdded arrives here too.
                    let ours = header.interface().is_some_and(|i| i.as_str() == UPOWER);
                    match member.as_str() {
                        "PropertiesChanged" => {
                            let Ok((iface, changed, _)) = msg.body().deserialize::<(String, HashMap<String, OwnedValue>, Vec<String>)>() else { continue };
                            let key = if iface == UPOWER && path.as_str() == UPOWER_PATH {
                                "/".to_string()
                            } else if iface == DEVICE_IFACE {
                                path.to_string()
                            } else {
                                continue
                            };
                            props(key, json_of(&changed));
                        }
                        "DeviceAdded" if ours => {
                            if let Ok(p) = msg.body().deserialize::<OwnedObjectPath>() {
                                fetch(p.to_string()).await;
                            }
                        }
                        "DeviceRemoved" if ours => {
                            if let Ok(p) = msg.body().deserialize::<OwnedObjectPath>() {
                                let p = p.to_string();
                                let _ = qt.queue(move |this| this.device_removed(QString::from(&p)));
                            }
                        }
                        _ => {}
                    }
                }
                zbus::Result::Ok(())
            };
            if let Err(e) = run.await {
                quickshell::qs_log!(warn, "quickshell.service.upower", "{e}");
            }
        }));
    }
}

/// power-profiles-daemon: the UPower name first, the legacy net.hadess name as fallback.
const PROFILES: [(&str, &str); 2] = [
    ("org.freedesktop.UPower.PowerProfiles", "/org/freedesktop/UPower/PowerProfiles"),
    ("net.hadess.PowerProfiles", "/net/hadess/PowerProfiles"),
];

// Call the unique owner, not a replaceable well-known name. The interface
// and path remain those of the selected modern or legacy service.
#[derive(Clone, PartialEq, Eq)]
struct ProfileTarget {
    owner: String,
    service: &'static str,
    path: &'static str,
}

pub struct PowerProfilesCoreRust {
    subscription: Option<Subscription>,
    target: Arc<Mutex<Option<ProfileTarget>>>,
    pending: Arc<Mutex<Option<String>>>,
    worker: qs_dbus::Worker,
}

impl Default for PowerProfilesCoreRust {
    fn default() -> Self {
        Self {
            subscription: None,
            target: Default::default(),
            pending: Default::default(),
            worker: qs_dbus::Worker::new(Bus::System, "PowerProfiles"),
        }
    }
}

impl Drop for PowerProfilesCoreRust {
    fn drop(&mut self) {
        *self.target.lock().unwrap() = None;
    }
}

async fn set_profile(conn: &zbus::Connection, target: &ProfileTarget, profile: &str) -> zbus::Result<()> {
    let p = Proxy::new(conn, target.owner.as_str(), target.path, PROPS_IFACE).await?;
    p.call::<_, _, ()>("Set", &(target.service, "ActiveProfile", Value::from(profile))).await
}

async fn current_target(bus: &Proxy<'_>) -> Option<ProfileTarget> {
    for (service, path) in PROFILES {
        if let Ok(owner) = bus.call::<_, _, String>("GetNameOwner", &(service,)).await {
            return Some(ProfileTarget { owner, service, path });
        }
    }
    None
}

impl cxx_qt::Initialize for qobject::PowerProfilesCore {
    fn initialize(mut self: Pin<&mut Self>) {
        let qt = self.qt_thread();
        let target = self.target.clone();
        let pending = self.pending.clone();
        self.as_mut().rust_mut().subscription = Some(subscribe(async move {
            let run = async {
                let conn = Bus::System.connect().await?;
                let mut modern = qs_dbus::name_owner_changes(&conn, PROFILES[0].0).await?;
                let mut legacy = qs_dbus::name_owner_changes(&conn, PROFILES[1].0).await?;
                let bus = Proxy::new(&conn, "org.freedesktop.DBus", "/org/freedesktop/DBus", "org.freedesktop.DBus").await?;
                let mut selected = current_target(&bus).await;
                // Preserve activation on systems with an installed D-Bus
                // service, but do not try to start a nonexistent daemon.
                if selected.is_none() {
                    let activatable: Vec<String> = bus.call("ListActivatableNames", &()).await?;
                    for (service, _) in PROFILES {
                        if !activatable.iter().any(|n| n == service) { continue; }
                        if let Err(e) = bus.call::<_, _, u32>("StartServiceByName", &(service, 0u32)).await {
                            quickshell::qs_log!(warn, "quickshell.service.powerprofiles", "{service}: {e}");
                            continue;
                        }
                        selected = current_target(&bus).await;
                        if selected.is_some() { break; }
                    }
                }
                loop {
                    let change = {
                        let mut active = pin!(async {
                            let Some(peer) = selected.as_ref() else { return zbus::Result::Ok(()) };
                            let mut stream = signals_from(&conn, &peer.owner).await?;
                            let props = get_all(&conn, &peer.owner, peer.path, peer.service).await?;
                            let asked = {
                                let mut target = target.lock().unwrap();
                                *target = Some(peer.clone());
                                pending.lock().unwrap().take()
                            };
                            let json = json_of(&props);
                            let _ = qt.queue(move |this| this.snapshot(QString::from(&json)));
                            if let Some(profile) = asked {
                                if let Err(e) = set_profile(&conn, peer, &profile).await {
                                    quickshell::qs_log!(warn, "quickshell.service.powerprofiles", "could not set the profile to {profile}: {e}");
                                }
                            }
                            while let Some(msg) = next(&mut stream).await {
                                let msg = msg?;
                                let header = msg.header();
                                if header.member().map(|m| m.as_str()) != Some("PropertiesChanged")
                                    || header.path().map(|p| p.as_str()) != Some(peer.path) { continue; }
                                if let Ok((iface, changed, invalidated)) = msg.body().deserialize::<(String, HashMap<String, OwnedValue>, Vec<String>)>()
                                    && iface == peer.service {
                                    let json = if invalidated.is_empty() {
                                        json_of(&changed)
                                    } else {
                                        json_of(&get_all(&conn, &peer.owner, peer.path, peer.service).await?)
                                    };
                                    let _ = qt.queue(move |this| this.properties_changed(QString::from(&json)));
                                }
                            }
                            Ok(())
                        });
                        let mut running = selected.is_some();
                        let change = poll_fn(|cx| {
                            for owners in [&mut modern, &mut legacy] {
                                loop {
                                    match Pin::new(&mut *owners).poll_next(cx) {
                                        Poll::Ready(Some(Ok(msg))) => {
                                            if let Some((name, old, new)) = qs_dbus::owner_change(&msg) {
                                                // Ignore a queued acquisition already included in our snapshot
                                                // and aliases of the same active service.
                                                let relevant = selected.as_ref().is_none_or(|peer|
                                                    (name == peer.service && old == peer.owner && new != peer.owner)
                                                    || (!running && !new.is_empty()));
                                                if relevant { return Poll::Ready(Ok(true)); }
                                            }
                                        }
                                        Poll::Ready(Some(Err(e))) => return Poll::Ready(Err(e)),
                                        Poll::Ready(None) => return Poll::Ready(Ok(false)),
                                        Poll::Pending => break,
                                    }
                                }
                            }
                            if running && let Poll::Ready(result) = active.as_mut().poll(cx) {
                                running = false;
                                *target.lock().unwrap() = None;
                                let _ = qt.queue(|this| this.service_lost());
                                if let Err(e) = result {
                                    quickshell::qs_log!(warn, "quickshell.service.powerprofiles", "{e}");
                                }
                            }
                            Poll::Pending
                        }).await;
                        // End the owner-bound subscription before reading the next
                        // owner. No stale request is sent to its replacement.
                        if running {
                            *target.lock().unwrap() = None;
                            let _ = qt.queue(|this| this.service_lost());
                        }
                        change
                    };
                    if !change? { return zbus::Result::Ok(()); }
                    selected = current_target(&bus).await;
                }
            };
            if let Err(e) = run.await {
                *target.lock().unwrap() = None;
                let _ = qt.queue(|this| this.service_lost());
                quickshell::qs_log!(warn, "quickshell.service.powerprofiles", "{e}");
            }
        }));
    }
}

impl qobject::PowerProfilesCore {
    fn set_active_profile(&self, profile: &QString) {
        let profile = profile.to_string();
        let target = self.target.lock().unwrap();
        let Some(peer) = target.clone() else {
            *self.pending.lock().unwrap() = Some(profile);
            return;
        };
        drop(target);
        let current = self.target.clone();
        let qt = self.qt_thread();
        self.worker.run(format!("PowerProfiles: set {profile}"), move |conn| async move {
            if current.lock().unwrap().as_ref() != Some(&peer) { return Ok(()) }
            let result = set_profile(&conn, &peer, &profile).await;
            if result.is_err() && current.lock().unwrap().as_ref() == Some(&peer) {
                let _ = qt.queue(move |this| this.profile_rejected());
            }
            result
        });
    }
}
