//! ext-workspace-v1 on the existing shared Wayland dispatcher. The manager's
//! done event is the transaction boundary; never expose intermediate group
//! assignments or optimistically mark an activation successful.

#[cxx_qt::bridge]
pub mod qobject {
    unsafe extern "C++" {
        include!("cxx-qt-lib/qstring.h");
        type QString = cxx_qt_lib::QString;
    }

    extern "RustQt" {
        #[qobject]
        #[qml_element = "WorkspaceManager"]
        #[qml_singleton]
        #[qproperty(bool, available, READ, NOTIFY)]
        #[qproperty(QString, snapshot, READ, NOTIFY)]
        type WorkspaceManager = super::WorkspaceManagerRust;

        /// Request activation of a currently advertised handle. State changes
        /// only on the compositor's subsequent done event.
        #[qinvokable]
        fn activate(self: &WorkspaceManager, key: u32) -> bool;

        /// Ask a group to create a named workspace, if supported.
        #[qinvokable]
        fn create(self: &WorkspaceManager, group_key: u32, name: &QString) -> bool;

        /// Re-resolve Qt's screen names after QScreen creation/removal.
        #[qinvokable]
        fn refresh(self: Pin<&mut WorkspaceManager>);
    }

    impl cxx_qt::Initialize for WorkspaceManager {}
    impl cxx_qt::Threading for WorkspaceManager {}
}

use core::pin::Pin;
use cxx_qt::{CxxQtType, Threading};
use cxx_qt_lib::QString;
use qs_wayland::wayland_client::globals::{GlobalListContents, registry_queue_init};
use qs_wayland::wayland_client::protocol::{wl_output::WlOutput, wl_registry};
use qs_wayland::wayland_client::{
    Connection, Dispatch, Proxy, QueueHandle, WEnum, event_created_child,
};
use qs_wayland::wayland_protocols::ext::workspace::v1::client::{
    ext_workspace_group_handle_v1::{self as group_v1, ExtWorkspaceGroupHandleV1 as Group},
    ext_workspace_handle_v1::{self as handle_v1, ExtWorkspaceHandleV1 as Handle},
    ext_workspace_manager_v1::{self as manager_v1, ExtWorkspaceManagerV1 as Manager},
};
use std::collections::BTreeMap;
use std::sync::atomic::{AtomicU32, Ordering};
use std::sync::{Mutex, OnceLock};

#[derive(Default)]
pub struct WorkspaceManagerRust {
    available: bool,
    snapshot: QString,
}

type Qt = cxx_qt::CxxQtThread<qobject::WorkspaceManager>;

#[derive(Clone, Default, PartialEq)]
struct Info {
    id: String,
    name: String,
    coordinates: Vec<u32>,
    state: u32,
    capabilities: u32,
}

#[derive(Clone, Default, PartialEq)]
struct GroupInfo {
    capabilities: u32,
    outputs: Vec<WlOutput>,
    members: Vec<u32>,
}

#[derive(Clone, PartialEq)]
struct Row {
    key: u32,
    info: Info,
    outputs: Vec<WlOutput>,
}

#[derive(Clone, PartialEq)]
struct Snapshot {
    rows: Vec<Row>,
    groups: BTreeMap<u32, GroupInfo>,
}

#[derive(Default)]
struct Shared {
    manager: Option<Manager>,
    listeners: Vec<Qt>,
    handles: BTreeMap<u32, Handle>,
    infos: BTreeMap<u32, Info>,
    groups: BTreeMap<u32, GroupInfo>,
    group_handles: BTreeMap<u32, Group>,
    committed: Option<Snapshot>,
}

fn shared() -> &'static Mutex<Shared> {
    static SHARED: OnceLock<Mutex<Shared>> = OnceLock::new();
    SHARED.get_or_init(Default::default)
}

fn next_key() -> u32 {
    static NEXT: AtomicU32 = AtomicU32::new(1);
    NEXT.fetch_add(1, Ordering::Relaxed)
}

struct State;

impl Dispatch<wl_registry::WlRegistry, GlobalListContents> for State {
    fn event(
        _: &mut Self,
        _: &wl_registry::WlRegistry,
        _: wl_registry::Event,
        _: &GlobalListContents,
        _: &Connection,
        _: &QueueHandle<Self>,
    ) {
    }
}

impl Dispatch<Manager, ()> for State {
    fn event(
        _: &mut Self,
        _: &Manager,
        event: manager_v1::Event,
        _: &(),
        _: &Connection,
        _: &QueueHandle<Self>,
    ) {
        let mut s = shared().lock().unwrap();
        match event {
            manager_v1::Event::WorkspaceGroup { workspace_group } => {
                let key = *workspace_group.data::<u32>().unwrap();
                s.groups.insert(key, GroupInfo::default());
                s.group_handles.insert(key, workspace_group);
            }
            manager_v1::Event::Workspace { workspace } => {
                let key = *workspace.data::<u32>().unwrap();
                s.handles.insert(key, workspace);
                s.infos.insert(key, Info::default());
            }
            manager_v1::Event::Done => {
                let rows = s
                    .infos
                    .iter()
                    .map(|(&key, info)| {
                        let outputs = s
                            .groups
                            .values()
                            .find(|g| g.members.contains(&key))
                            .map(|g| g.outputs.clone())
                            .unwrap_or_default();
                        Row {
                            key,
                            info: info.clone(),
                            outputs,
                        }
                    })
                    .collect::<Vec<_>>();
                let snapshot = Snapshot {
                    rows,
                    groups: s.groups.clone(),
                };
                if s.committed.as_ref() != Some(&snapshot) {
                    s.committed = Some(snapshot);
                    publish(&mut s);
                }
            }
            manager_v1::Event::Finished => {
                s.manager = None;
                s.handles.clear();
                s.infos.clear();
                s.groups.clear();
                s.group_handles.clear();
                s.committed = None;
                publish(&mut s);
            }
            _ => {}
        }
    }

    event_created_child!(State, Manager, [
        manager_v1::EVT_WORKSPACE_GROUP_OPCODE => (Group, next_key()),
        manager_v1::EVT_WORKSPACE_OPCODE => (Handle, next_key()),
    ]);
}

impl Dispatch<Group, u32> for State {
    fn event(
        _: &mut Self,
        handle: &Group,
        event: group_v1::Event,
        key: &u32,
        _: &Connection,
        _: &QueueHandle<Self>,
    ) {
        let mut s = shared().lock().unwrap();
        if matches!(event, group_v1::Event::Removed) {
            handle.destroy();
            s.groups.remove(key);
            s.group_handles.remove(key);
            return;
        }
        let Some(group) = s.groups.get_mut(key) else {
            return;
        };
        match event {
            group_v1::Event::Capabilities { capabilities } => {
                group.capabilities = match capabilities {
                    WEnum::Value(v) => v.bits(),
                    WEnum::Unknown(v) => v,
                };
            }
            group_v1::Event::OutputEnter { output } => {
                if !group.outputs.contains(&output) {
                    group.outputs.push(output);
                }
            }
            group_v1::Event::OutputLeave { output } => group.outputs.retain(|o| o != &output),
            group_v1::Event::WorkspaceEnter { workspace } => {
                if let Some(&member) = workspace.data::<u32>()
                    && !group.members.contains(&member)
                {
                    group.members.push(member);
                }
            }
            group_v1::Event::WorkspaceLeave { workspace } => {
                if let Some(member) = workspace.data::<u32>() {
                    group.members.retain(|k| k != member);
                }
            }
            _ => {}
        }
    }
}

impl Dispatch<Handle, u32> for State {
    fn event(
        _: &mut Self,
        handle: &Handle,
        event: handle_v1::Event,
        key: &u32,
        _: &Connection,
        _: &QueueHandle<Self>,
    ) {
        let mut s = shared().lock().unwrap();
        if matches!(event, handle_v1::Event::Removed) {
            handle.destroy();
            s.handles.remove(key);
            s.infos.remove(key);
            for group in s.groups.values_mut() {
                group.members.retain(|k| k != key);
            }
            return;
        }
        let Some(info) = s.infos.get_mut(key) else {
            return;
        };
        match event {
            handle_v1::Event::Id { id } => info.id = id,
            handle_v1::Event::Name { name } => info.name = name,
            handle_v1::Event::Coordinates { coordinates } => {
                info.coordinates = coordinates
                    .chunks_exact(4)
                    .map(|c| u32::from_ne_bytes(c.try_into().unwrap()))
                    .collect();
            }
            handle_v1::Event::State { state } => {
                info.state = match state {
                    WEnum::Value(v) => v.bits(),
                    WEnum::Unknown(v) => v,
                }
            }
            handle_v1::Event::Capabilities { capabilities } => {
                info.capabilities = match capabilities {
                    WEnum::Value(v) => v.bits(),
                    WEnum::Unknown(v) => v,
                }
            }
            _ => {}
        }
    }
}

fn initialize() {
    static STARTED: OnceLock<()> = OnceLock::new();
    STARTED.get_or_init(|| {
        let Some(conn) = qs_wayland::connection() else {
            return;
        };
        let Ok((list, queue)) = registry_queue_init::<State>(&conn) else {
            return;
        };
        let Ok(manager) = list.bind::<Manager, _, _>(&queue.handle(), 1..=1, ()) else {
            return;
        };
        shared().lock().unwrap().manager = Some(manager);
        qs_wayland::spawn_dispatch("wayland-workspace", queue, State);
    });
}

// The output proxies are Qt's own; names may only be resolved on its thread.
fn output_names(outputs: &[WlOutput]) -> Vec<String> {
    let mut names: Vec<String> = outputs
        .iter()
        .filter(|output| output.is_alive())
        .map(qs_wayland::screen_name_for_output)
        .filter(|s| !s.is_empty())
        .collect();
    names.sort();
    names.dedup();
    names
}

fn apply(mut this: Pin<&mut qobject::WorkspaceManager>, available: bool, state: Option<Snapshot>) {
    let snapshot = state.map(|state| {
        let workspaces = state.rows.iter().map(|row| {
            serde_json::json!({
                "key": row.key, "id": row.info.id, "name": row.info.name,
                "coordinates": row.info.coordinates, "outputs": output_names(&row.outputs),
                "active": row.info.state & handle_v1::State::Active.bits() != 0,
                "urgent": row.info.state & handle_v1::State::Urgent.bits() != 0,
                "hidden": row.info.state & handle_v1::State::Hidden.bits() != 0,
                "canActivate": row.info.capabilities & handle_v1::WorkspaceCapabilities::Activate.bits() != 0,
            })
        }).collect::<Vec<_>>();
        let groups = state.groups.iter().map(|(&key, group)| {
            serde_json::json!({
                "key": key, "outputs": output_names(&group.outputs),
                "canCreate": group.capabilities & group_v1::GroupCapabilities::CreateWorkspace.bits() != 0,
            })
        }).collect::<Vec<_>>();
        QString::from(serde_json::json!({"workspaces": workspaces, "groups": groups}).to_string().as_str())
    }).unwrap_or_default();
    if this.available != available {
        this.as_mut().rust_mut().available = available;
        this.as_mut().available_changed();
    }
    if this.snapshot != snapshot {
        this.as_mut().rust_mut().snapshot = snapshot;
        this.snapshot_changed();
    }
}

fn apply_current(this: Pin<&mut qobject::WorkspaceManager>) {
    let (available, rows) = {
        let s = shared().lock().unwrap();
        (s.manager.is_some(), s.committed.clone())
    };
    apply(this, available, rows);
}

fn publish(s: &mut Shared) {
    s.listeners.retain(|qt| qt.queue(apply_current).is_ok());
}

impl cxx_qt::Initialize for qobject::WorkspaceManager {
    fn initialize(self: Pin<&mut Self>) {
        initialize();
        let qt = self.qt_thread();
        let mut s = shared().lock().unwrap();
        let _ = qt.queue(apply_current);
        s.listeners.push(qt);
    }
}

impl qobject::WorkspaceManager {
    fn refresh(self: Pin<&mut Self>) {
        apply_current(self);
    }

    fn activate(&self, key: u32) -> bool {
        let s = shared().lock().unwrap();
        let Some(manager) = s.manager.as_ref() else {
            return false;
        };
        let Some(handle) = s.handles.get(&key) else {
            return false;
        };
        let Some(info) = s.infos.get(&key) else {
            return false;
        };
        if !s.committed.as_ref().is_some_and(|snapshot| {
            snapshot.rows.iter().any(|r| {
                r.key == key
                    && r.info.capabilities & handle_v1::WorkspaceCapabilities::Activate.bits() != 0
                    && r.info.state & handle_v1::State::Hidden.bits() == 0
            })
        }) || !manager.is_alive()
            || !handle.is_alive()
            || info.capabilities & handle_v1::WorkspaceCapabilities::Activate.bits() == 0
            || info.state & handle_v1::State::Hidden.bits() != 0
        {
            return false;
        }
        handle.activate();
        manager.commit();
        qs_wayland::connection().is_some_and(|conn| conn.flush().is_ok())
    }

    fn create(&self, group_key: u32, name: &QString) -> bool {
        let name = name.to_string();
        if name.trim().is_empty() || name.contains('\0') {
            return false;
        }
        let s = shared().lock().unwrap();
        let (Some(manager), Some(handle), Some(group)) = (
            s.manager.as_ref(),
            s.group_handles.get(&group_key),
            s.groups.get(&group_key),
        ) else {
            return false;
        };
        let capability = group_v1::GroupCapabilities::CreateWorkspace.bits();
        if !s
            .committed
            .as_ref()
            .and_then(|snapshot| snapshot.groups.get(&group_key))
            .is_some_and(|g| g.capabilities & capability != 0)
            || group.capabilities & capability == 0
            || !manager.is_alive()
            || !handle.is_alive()
        {
            return false;
        }
        handle.create_workspace(name);
        manager.commit();
        qs_wayland::connection().is_some_and(|conn| conn.flush().is_ok())
    }
}
