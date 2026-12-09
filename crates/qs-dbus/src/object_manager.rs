//! Client for a service exposing org.freedesktop.DBus.ObjectManager (BlueZ, UDisks, ...):
//! GetManagedObjects, then InterfacesAdded/Removed and PropertiesChanged from the service.

use crate::props_json;
use std::collections::HashMap;
use std::future::{Future, poll_fn};
use std::pin::{Pin, pin};
use std::task::Poll;
use zbus::export::futures_core::Stream;
use zbus::zvariant::{OwnedObjectPath, OwnedValue};
use zbus::{Connection, Proxy};

pub enum Event {
    /// Object path and `{interface: {property: value}}` as JSON.
    InterfacesAdded(String, String),
    /// Object path and the removed interface names.
    InterfacesRemoved(String, Vec<String>),
    /// Object path, interface, changed properties as JSON.
    PropertiesChanged(String, String, String),
    /// Any other signal from the service (NetworkManager's StateChanged, Updated, ...).
    Signal(zbus::Message),
}

type Props = HashMap<String, OwnedValue>;

fn interfaces_json(ifaces: &HashMap<String, Props>) -> String {
    let mut out = String::from("{");
    for (i, (name, props)) in ifaces.iter().enumerate() {
        if i > 0 {
            out.push(',');
        }
        crate::json_string(name, &mut out);
        out.push(':');
        out.push_str(&props_json(props.iter().map(|(k, v)| (k, &**v))));
    }
    out.push('}');
    out
}

/// Runs for the life of the connection, reporting through `emit`.
pub async fn run(conn: &Connection, service: &str, root: &str, emit: impl Fn(Event)) -> zbus::Result<()> {
    let mut stream = crate::signals_from(conn, service).await?;
    let manager = Proxy::new(conn, service.to_string(), root.to_string(), "org.freedesktop.DBus.ObjectManager").await?;
    let objects: HashMap<OwnedObjectPath, HashMap<String, Props>> = manager.call("GetManagedObjects", &()).await?;
    let mut sorted: Vec<_> = objects.iter().collect();
    sorted.sort_by(|a, b| a.0.as_str().cmp(b.0.as_str()));
    for (path, ifaces) in sorted {
        emit(Event::InterfacesAdded(path.to_string(), interfaces_json(ifaces)));
    }
    while let Some(msg) = crate::rt::next(&mut stream).await {
        let msg = msg?;
        let header = msg.header();
        let (Some(member), Some(path)) = (header.member(), header.path()) else { continue };
        let body = msg.body();
        match member.as_str() {
            "InterfacesAdded" => {
                if let Ok((p, ifaces)) = body.deserialize::<(OwnedObjectPath, HashMap<String, Props>)>() {
                    emit(Event::InterfacesAdded(p.to_string(), interfaces_json(&ifaces)));
                }
            }
            "InterfacesRemoved" => {
                if let Ok((p, ifaces)) = body.deserialize::<(OwnedObjectPath, Vec<String>)>() {
                    emit(Event::InterfacesRemoved(p.to_string(), ifaces));
                }
            }
            "PropertiesChanged" => {
                if let Ok((iface, changed, _)) = body.deserialize::<(String, Props, Vec<String>)>() {
                    emit(Event::PropertiesChanged(path.to_string(), iface, props_json(changed.iter().map(|(k, v)| (k, &**v)))));
                }
            }
            _ => emit(Event::Signal(msg.clone())),
        }
    }
    Ok(())
}

pub async fn watch(conn: &Connection, service: &str, root: &str, emit: impl Fn(Event), lost: impl Fn()) -> zbus::Result<()> {
    let mut owners = crate::name_owner_changes(conn, service).await?;
    let bus = Proxy::new(conn, "org.freedesktop.DBus", "/org/freedesktop/DBus", "org.freedesktop.DBus").await?;
    let mut owner: Option<String> = bus.call("GetNameOwner", &(service,)).await.ok();
    loop {
        let Some(current) = owner.take() else {
            let Some(msg) = crate::rt::next(&mut owners).await else { return Ok(()) };
            owner = crate::owner_change(&msg?).and_then(|(_, _, new)| (!new.is_empty()).then_some(new));
            continue;
        };
        let mut active = pin!(run(conn, &current, root, &emit));
        let mut running = true;
        let replacement = poll_fn(|cx| {
            loop {
                match Pin::new(&mut owners).poll_next(cx) {
                    Poll::Ready(Some(Ok(msg))) => {
                        if let Some((_, old, new)) = crate::owner_change(&msg)
                            && old == current && new != current {
                            return Poll::Ready(Ok(Some(new)));
                        }
                    }
                    Poll::Ready(Some(Err(e))) => return Poll::Ready(Err(e)),
                    Poll::Ready(None) => return Poll::Ready(Ok(None)),
                    Poll::Pending => break,
                }
            }
            if running && let Poll::Ready(result) = active.as_mut().poll(cx) {
                running = false;
                lost();
                if let Err(e) = result {
                    quickshell::qs_log!(warn, "quickshell.dbus", "{service}: {e}");
                }
            }
            Poll::Pending
        }).await;
        if running { lost(); }
        let Some(next) = replacement? else { return Ok(()) };
        owner = (!next.is_empty()).then_some(next);
    }
}
