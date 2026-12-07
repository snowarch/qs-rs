//! Opt-in feedback on the next commit of a Qt-owned surface. Qt keeps ownership of the surface;
//! feedback uses the existing Wayland connection and dispatcher, never a second connection.
use qs_wayland::wayland_client::{Connection, Dispatch, Proxy, QueueHandle, WEnum, backend::ObjectId, globals::{GlobalListContents, registry_queue_init}, protocol::{wl_registry, wl_surface::WlSurface}};
use qs_wayland::wayland_protocols::wp::presentation_time::client::{wp_presentation::{self, WpPresentation}, wp_presentation_feedback::{self, WpPresentationFeedback}};
use serde_json::json;
use std::sync::{Mutex, OnceLock};

const MAX_PENDING: usize = 512;
const MAX_RECORDS: usize = 8192;

#[derive(Default)]
struct Capture {
    active: bool,
    generation: u64,
    clock_id: Option<u32>,
    pending: usize,
    dropped: usize,
    records: Vec<serde_json::Value>,
}

fn capture() -> &'static Mutex<Capture> {
    static CAPTURE: OnceLock<Mutex<Capture>> = OnceLock::new();
    CAPTURE.get_or_init(Default::default)
}

struct Feedback {
    generation: u64,
    surface: u32,
    window: String,
    request_ns: i64,
    outputs: Mutex<Vec<u32>>,
}

struct State;
struct Globals { manager: WpPresentation, queue: QueueHandle<State> }

fn globals() -> Option<&'static Globals> {
    static GLOBALS: OnceLock<Option<Globals>> = OnceLock::new();
    GLOBALS.get_or_init(|| {
        let connection = qs_wayland::connection()?;
        let (list, queue) = registry_queue_init::<State>(&connection).ok()?;
        let handle = queue.handle();
        let manager = list.bind(&handle, 1..=1, ()).ok()?;
        qs_wayland::spawn_dispatch("presentation", queue, State);
        Some(Globals { manager, queue: handle })
    }).as_ref()
}

impl Dispatch<wl_registry::WlRegistry, GlobalListContents> for State {
    fn event(_: &mut Self, _: &wl_registry::WlRegistry, _: wl_registry::Event, _: &GlobalListContents, _: &Connection, _: &QueueHandle<Self>) {}
}

impl Dispatch<WpPresentation, ()> for State {
    fn event(_: &mut Self, _: &WpPresentation, event: wp_presentation::Event, _: &(), _: &Connection, _: &QueueHandle<Self>) {
        if let wp_presentation::Event::ClockId { clk_id } = event {
            capture().lock().unwrap().clock_id = Some(clk_id);
        }
    }
}

impl Dispatch<WpPresentationFeedback, Feedback> for State {
    fn event(_: &mut Self, _: &WpPresentationFeedback, event: wp_presentation_feedback::Event, data: &Feedback, _: &Connection, _: &QueueHandle<Self>) {
        use wp_presentation_feedback::Event::*;
        let mut c = capture().lock().unwrap();
        if let SyncOutput { output } = event {
            data.outputs.lock().unwrap().push(output.id().protocol_id());
            return;
        }
        let result = match event {
            Presented { tv_sec_hi, tv_sec_lo, tv_nsec, refresh, seq_hi, seq_lo, flags } => {
                let flags = match flags { WEnum::Value(k) => k.bits(), WEnum::Unknown(k) => k };
                json!({"event":"presented", "seconds": (u64::from(tv_sec_hi) << 32) | u64::from(tv_sec_lo),
                    "nanoseconds":tv_nsec, "refresh_ns":refresh, "sequence": (u64::from(seq_hi) << 32) | u64::from(seq_lo), "flags":flags})
            }
            Discarded => json!({"event":"discarded"}),
            _ => return,
        };
        c.pending = c.pending.saturating_sub(1);
        if !c.active || data.generation != c.generation { return; }
        if c.records.len() == MAX_RECORDS { c.dropped += 1; return; }
        let mut result = result;
        result["clock_id"] = json!(c.clock_id);
        result["surface"] = json!(data.surface);
        result["window"] = json!(data.window);
        result["request_monotonic_ns"] = json!(data.request_ns);
        result["outputs"] = json!(*data.outputs.lock().unwrap());
        c.records.push(result);
    }
}

pub fn start() -> bool {
    if globals().is_none() { return false; }
    let mut c = capture().lock().unwrap();
    c.generation = c.generation.wrapping_add(1);
    c.records.clear();
    c.dropped = 0;
    c.active = true;
    true
}

/// Qt GUI thread only, from afterRendering before the basic render loop submits its buffer.
pub fn request(surface: usize, window: &str, request_ns: i64) {
    let Some(g) = globals() else { return; };
    let Some(conn) = qs_wayland::connection() else { return; };
    if surface == 0 { return; }
    // SAFETY: the caller supplies a live wl_surface borrowed from the Qt window on its GUI thread.
    let Ok(id) = (unsafe { ObjectId::from_ptr(WlSurface::interface(), surface as *mut _) }) else { return; };
    let Ok(surface) = WlSurface::from_id(&conn, id) else { return; };
    let data = {
        let mut c = capture().lock().unwrap();
        if !c.active { return; }
        if c.pending >= MAX_PENDING { c.dropped += 1; return; }
        c.pending += 1;
        Feedback { generation: c.generation, surface: surface.id().protocol_id(), window: window.into(), request_ns, outputs: Mutex::new(Vec::new()) }
    };
    g.manager.feedback(&surface, &g.queue, data);
}

pub fn drain(stop: bool) -> String {
    let mut c = capture().lock().unwrap();
    if stop { c.active = false; }
    let records = std::mem::take(&mut c.records);
    let dropped = std::mem::take(&mut c.dropped);
    let mut out = String::new();
    for record in records { out.push_str(&record.to_string()); out.push('\n'); }
    if dropped != 0 || stop {
        out.push_str(&json!({"event":"capture_status", "dropped":dropped, "pending":c.pending, "stopped":stop}).to_string());
        out.push('\n');
    }
    out
}
