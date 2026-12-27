// Token Lens integration for the Apache-2.0 Agent HUD 0.7.19 parser and index.
// The only host is Token Lens. No Tauri, account service, hooks, networking,
// agent launcher, remote service or agent command dispatch lives in this library.
use agent_hud_agents::{Base, Os, Places, ALL};
use agent_hud_core::{AgentHudCore, SourceRoot};
use serde_json::{json, Value};
use std::{ffi::{c_char, CStr, CString}, path::{Path, PathBuf}, panic::{catch_unwind, AssertUnwindSafe}};

struct Disk;
impl Places for Disk {
    fn exists(&self, path: &Path) -> bool { path.exists() }
    fn same(&self, a: &Path, b: &Path) -> bool {
        a.canonicalize().ok().zip(b.canonicalize().ok()).is_some_and(|(a,b)| a == b)
    }
    fn names(&self, folder: &Path) -> Vec<String> {
        std::fs::read_dir(folder).into_iter().flatten().flatten()
            .filter_map(|f| f.file_name().to_str().map(str::to_owned)).collect()
    }
}

// Adapted from platform/src/os/mod.rs. Resolve only locations listed for macOS.
// The inventory checks existence only. A scan gets the selected descriptors.
fn discover(home: &Path, choice: &Value) -> (Vec<SourceRoot>, Vec<Value>) {
    let mut roots: Vec<SourceRoot> = vec![];
    let mut available = vec![];
    for agent in ALL {
        let Some(sources) = agent.sources.on(Os::MacOs).value().copied() else { continue };
        if sources.is_empty() { continue }
        let selected = choice.as_array().is_some_and(|list| list.iter().any(|id| id == agent.id));
        let mut found = 0;
        for source in sources {
            let base = match source.location.base {
                Base::Home => home.to_owned(),
                Base::AppData => home.join("Library/Application Support"),
                Base::DataHome => home.join(".local/share"),
                Base::ConfigHome => home.join(".config"),
            };
            for path in source.location.resolve(&base, &|_| None, &Disk) {
                if !path.exists() || !path.canonicalize().is_ok_and(|v| v.starts_with(home)) {continue}
                found += 1;
                if selected && !roots.iter().any(|r| r.path == path && r.provider == source.reads_as) {
                    roots.push(SourceRoot{path, provider: source.reads_as});
                }
            }
        }
        available.push(json!({"id":agent.id,"name":agent.name,"found":found}));
    }
    (roots, available)
}

// Each opaque handle belongs to one Swift actor. No Rust reference escapes a call.
struct Context { core: Option<AgentHudCore> }

fn query(h: &mut Context, input: Value) -> Result<Value, String> {
    let method = input["method"].as_str().ok_or("method")?;
    let args = &input["params"];
    if method == "inventory" || method == "configure" {
        let home = PathBuf::from(args["home"].as_str().ok_or("home")?).canonicalize().map_err(|_| "home")?;
        let (roots, inventory) = discover(&home, &args["sources"]);
        if method == "inventory" {return Ok(json!({"items":inventory}));}
        let directory = PathBuf::from(args["directory"].as_str().ok_or("directory")?);
        if !directory.is_absolute() || roots.is_empty() {return Err("sources".into())}
        let mut core = AgentHudCore::new(roots, directory);
        core.set_platform("macos");
        h.core = Some(core);
        return Ok(json!({"ready":true}));
    }
    let core = h.core.as_mut().ok_or("not configured")?;
    match method {
        "snapshot" => {
            let snapshot = core.request("snapshot", json!({}))?;
            Ok(json!({"indexing":snapshot["indexing"], "totals":snapshot["totals"]}))
        },
        "sessions" | "session_detail" | "statistics" | "usage_buckets" | "session_directory" | "session_excerpt" =>
            core.request(method, args.clone()),
        _ => Err("unsupported".into()),
    }
}

#[no_mangle]
pub extern "C" fn lens_create() -> *mut std::ffi::c_void {
    Box::into_raw(Box::new(Context{core:None})).cast()
}
#[no_mangle]
pub unsafe extern "C" fn lens_destroy(ptr: *mut std::ffi::c_void) {
    if !ptr.is_null() { drop(Box::from_raw(ptr.cast::<Context>())); }
}
#[no_mangle]
pub unsafe extern "C" fn lens_read(ptr: *mut std::ffi::c_void, line: *const c_char) -> *mut c_char {
    if ptr.is_null() || line.is_null() {return std::ptr::null_mut()}
    let ctx = &mut *ptr.cast::<Context>();
    let outcome = catch_unwind(AssertUnwindSafe(|| {
        let request: Value = serde_json::from_slice(CStr::from_ptr(line).to_bytes()).map_err(|_| "json".to_string())?;
        query(ctx, request)
    }));
    let response = match outcome {
        Ok(Ok(value)) => json!({"id":1,"result":value}),
        Ok(Err(_)) => json!({"id":1,"error":"unavailable"}),
        Err(_) => {ctx.core = None; json!({"id":1,"error":"index"})},
    };
    CString::new(response.to_string()).map_or(std::ptr::null_mut(), CString::into_raw)
}
#[no_mangle]
pub unsafe extern "C" fn lens_release(ptr: *mut c_char) {
    if !ptr.is_null() { drop(CString::from_raw(ptr)); }
}
