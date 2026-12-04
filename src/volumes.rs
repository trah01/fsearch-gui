//! Independently saved indexes for mounted disks and explicitly refreshed folders.

use crate::engine::Found;
use crate::index::Index;
use crate::live::Live;
use crate::query::{Query, Searcher};
use crate::walk::{self, KIND_DIR, Listing, NONE, RawEnt};
use serde::{Deserialize, Serialize};
use serde_json::{Value, json};
use std::collections::HashMap;
use std::ffi::{CStr, CString};
use std::hash::{Hash, Hasher};
use std::os::unix::ffi::OsStrExt;
use std::os::unix::fs::MetadataExt;
use std::path::{Path, PathBuf};
use std::sync::{Arc, Mutex};

fn default_enabled() -> bool { true }

#[derive(Clone, Serialize, Deserialize)]
struct Record {
    id: String,
    path: PathBuf,
    entries: usize,
    indexed_at: u64,
    #[serde(default = "default_enabled")]
    enabled: bool,
}

#[derive(Default)]
struct State {
    records: Vec<Record>,
    indexes: HashMap<String, Arc<Live>>,
    jobs: HashMap<String, String>,
    readable: HashMap<String, bool>,
}

#[derive(Clone)]
pub(crate) struct VolumeIndexes {
    dir: PathBuf,
    home: String,
    state: Arc<Mutex<State>>,
}

impl VolumeIndexes {
    pub fn new(dir: &Path, home: &str) -> Result<Self, String> {
        let dir = dir.join("volumes");
        std::fs::create_dir_all(&dir).map_err(|e| e.to_string())?;
        let records: Vec<Record> = match std::fs::read(dir.join("registered.json")) {
            Ok(data) => serde_json::from_slice(&data).map_err(|e| format!("无法读取外置磁盘索引记录：{e}"))?,
            Err(e) if e.kind() == std::io::ErrorKind::NotFound => Vec::new(),
            Err(e) => return Err(e.to_string()),
        };
        let mut state = State { records, ..State::default() };
        for record in &state.records {
            if let Some(index) = Index::load(&dir.join(format!("{}.bin", record.id))) {
                state.indexes.insert(record.id.clone(), Arc::new(Live::lazy(index)));
            }
        }
        Ok(Self { dir, home: home.into(), state: Arc::new(Mutex::new(state)) })
    }

    pub fn status(&self) -> Vec<Value> {
        let mounts = mounted();
        let state = self.state.lock().unwrap();
        mounts.into_iter().map(|(path, id)| {
            let record = state.records.iter().find(|r| r.id == id && r.path == path);
            let job = state.jobs.get(&id);
            let has_index = record.is_some() && state.indexes.contains_key(&id);
            json!({
                "name": volume_name(&path),
                "path": path.to_string_lossy(),
                "readable": state.readable.get(&id),
                "included": has_index,
                "enabled": has_index && record.is_some_and(|r| r.enabled),
                "building": job.is_some_and(|s| s == "building"),
                "error": job.filter(|s| s.as_str() != "building"),
                "entries": record.map(|r| r.entries),
                "indexed_at": record.map(|r| r.indexed_at),
            })
        }).collect()
    }

    pub fn check_access(&self, path: &Path) -> Result<(), String> {
        let id = validate(path)?;
        let result = std::fs::read_dir(path);
        self.state.lock().unwrap().readable.insert(id, result.is_ok());
        result.map(|_| ()).map_err(|e| format!("无法读取此磁盘，请允许访问可移除宗卷或网络宗卷后重试。{e}"))
    }

    pub fn rebuild(&self, path: &Path) -> Result<(), String> {
        let id = validate(path)?;
        self.check_access(path)?;
        self.schedule(path, id, false)
    }

    pub fn set_enabled(&self, path: &Path, enabled: bool) -> Result<bool, String> {
        let id = validate(path)?;
        if enabled {
            let has_index = {
                let state = self.state.lock().unwrap();
                state.records.iter().any(|r| r.id == id && r.path == path) && state.indexes.contains_key(&id)
            };
            if !has_index {
                self.check_access(path)?;
                self.schedule(path, id, false)?;
                return Ok(true);
            }
        }
        let mut state = self.state.lock().unwrap();
        let mut records = state.records.clone();
        let mut changed = false;
        for record in &mut records {
            if record.id == id && record.path == path && record.enabled != enabled {
                record.enabled = enabled;
                changed = true;
            }
        }
        if changed {
            let encoded = serde_json::to_vec_pretty(&records).map_err(|e| e.to_string())?;
            let temporary = self.dir.join("registered.json.new");
            std::fs::write(&temporary, encoded)
                .and_then(|_| std::fs::rename(&temporary, self.dir.join("registered.json")))
                .map_err(|e| e.to_string())?;
            state.records = records;
        }
        Ok(false)
    }

    pub(crate) fn rebuild_folder(&self, path: &Path) -> Result<(), String> {
        let (path, id) = folder_target(path)?;
        self.schedule(&path, id, true)
    }

    pub(crate) fn folder_status(&self, path: &Path) -> Result<Value, String> {
        let (_, id) = folder_target(path)?;
        let state = self.state.lock().unwrap();
        let job = state.jobs.get(&id);
        Ok(json!({
            "ok": true,
            "building": job.is_some_and(|s| s == "building"),
            "error": job.filter(|s| s.as_str() != "building"),
            "ready": state.indexes.contains_key(&id),
        }))
    }

    pub(crate) fn folder_index(&self, scope: Option<&[u8]>) -> Option<Arc<Live>> {
        let path = Path::new(std::ffi::OsStr::from_bytes(scope?));
        {
            let state = self.state.lock().unwrap();
            if !state.records.iter().any(|record| record.path == path && record.id.starts_with("folder-")) {
                return None;
            }
        }
        let (_, id) = folder_target(path).ok()?;
        self.state.lock().unwrap().indexes.get(&id).cloned()
    }

    fn schedule(&self, path: &Path, id: String, folder: bool) -> Result<(), String> {
        {
            let mut state = self.state.lock().unwrap();
            if state.jobs.get(&id).is_some_and(|s| s == "building") {
                if folder { return Ok(()) }
                return Err("此磁盘正在建立索引。".into());
            }
            state.jobs.insert(id.clone(), "building".into());
        }
        let this = self.clone();
        let path = path.to_path_buf();
        let worker_id = id.clone();
        if let Err(error) = std::thread::Builder::new().name("fsearch-volume-index".into()).spawn(move || {
            let result = this.build(&path, &worker_id, folder);
            let mut state = this.state.lock().unwrap();
            match result {
                Ok(()) => { state.jobs.remove(&worker_id); }
                Err(error) => { state.jobs.insert(worker_id, error); }
            }
        }) {
            self.state.lock().unwrap().jobs.insert(id, error.to_string());
            return Err(error.to_string());
        }
        Ok(())
    }

    fn build(&self, path: &Path, id: &str, folder: bool) -> Result<(), String> {
        let root = path.as_os_str().as_bytes();
        let scanned = if folder {
            walk::scan_folder(root, 4).map_err(|e| if matches!(e.raw_os_error(), Some(libc::EPERM | libc::EACCES)) && (walk::SKIP.get().is_some() || !crate::has_full_disk_access()) {
                "无法读取此文件夹，请在系统设置中开启“完全磁盘访问权限”并重新载入权限后重试。".into()
            } else { format!("无法扫描此文件夹：{e}") })?
        } else {
            walk::scan_external(root, 4)
        };
        let components: Vec<_> = root.split(|&b| b == b'/').filter(|p| !p.is_empty()).collect();
        let shift = components.len() as u32;
        let mut listings: Vec<_> = components.iter().enumerate().map(|(i, name)| Listing {
            id: i as u32,
            names: name.to_vec(),
            ents: vec![RawEnt { name_off: 0, name_len: name.len() as u16, kind: KIND_DIR, size: 0, mtime: 0, child: i as u32 + 1 }],
        }).collect();
        for mut listing in scanned {
            listing.id += shift;
            for entry in listing.ents.iter_mut().filter(|e| e.child != NONE) { entry.child += shift; }
            listings.push(listing);
        }
        // Keep the previous index if the scan target was replaced or disconnected.
        if folder {
            if folder_target(path)?.1 != id { return Err("文件夹已移动或发生变化，请重新选择文件夹。".into()); }
        } else {
            if validate(path)? != id { return Err("磁盘已断开或发生变化，请重新选择磁盘。".into()); }
            std::fs::read_dir(path).map_err(|e| format!("磁盘读取中断：{e}"))?;
        }
        let index = Index::build(listings, 0, crate::query::now_secs(), self.home.as_bytes());
        let file = self.dir.join(format!("{id}.bin"));
        index.save(&file).map_err(|e| e.to_string())?;
        let index = Index::load(&file).ok_or("无法载入新建的索引。")?;
        let record = Record { id: id.into(), path: path.into(), entries: index.n.saturating_sub(shift as usize), indexed_at: crate::query::now_secs() as u64, enabled: true };
        let mut state = self.state.lock().unwrap();
        let mut records = state.records.clone();
        records.retain(|r| r.id != id);
        records.push(record);
        let encoded = serde_json::to_vec_pretty(&records).map_err(|e| e.to_string())?;
        let temporary = self.dir.join("registered.json.new");
        std::fs::write(&temporary, encoded).and_then(|_| std::fs::rename(&temporary, self.dir.join("registered.json"))).map_err(|e| e.to_string())?;
        state.records = records;
        state.indexes.insert(id.into(), Arc::new(Live::lazy(index)));
        Ok(())
    }

    pub(crate) fn active(&self) -> Vec<(PathBuf, Arc<Live>)> {
        let mounts = mounted();
        let state = self.state.lock().unwrap();
        mounts.into_iter().filter_map(|(path, id)| {
            state.records.iter().find(|r| r.id == id && r.path == path && r.enabled)?;
            Some((path, state.indexes.get(&id)?.clone()))
        }).collect()
    }

    pub fn search(&self, q: &Query) -> Vec<Found> {
        let mut found = Vec::new();
        for (path, live) in self.active() {
            let mut scoped = q.clone();
            let root = path.as_os_str().as_bytes();
            if !scope_for_volume(&mut scoped, root) { continue }
            for hit in (Searcher { live: &live }).search(&scoped) {
                let mut bytes = Vec::new();
                live.base.path(hit.idx as usize, &mut bytes);
                let i = hit.idx as usize;
                found.push(Found { path: PathBuf::from(std::ffi::OsStr::from_bytes(&bytes)), kind: live.base.kind(i), size: live.base.size_of(i), mtime: live.base.mtime(i), score: hit.score });
            }
        }
        found
    }

    pub(crate) fn contains_scope(&self, scope: &[u8]) -> bool {
        self.active().iter().any(|(root, _)| {
            let root = root.as_os_str().as_bytes();
            scope.starts_with(root) && (scope.len() == root.len() || scope[root.len()] == b'/')
        })
    }

    pub fn content_paths(&self, q: &Query) -> Vec<Vec<u8>> {
        let mut paths = Vec::new();
        for (path, live) in self.active() {
            let mut scoped = q.clone_for_scan();
            if scope_for_volume(&mut scoped, path.as_os_str().as_bytes()) {
                paths.extend(crate::content::scan_paths(&live, scoped));
            }
        }
        paths
    }
}

fn folder_target(path: &Path) -> Result<(PathBuf, String), String> {
    if !path.is_absolute() { return Err("请选择完整的文件夹路径。".into()); }
    let path = std::fs::canonicalize(path).map_err(|e| format!("无法打开此文件夹：{e}"))?;
    let root = path.as_os_str().as_bytes();
    let fs = filesystem(root)?;
    let mount = unsafe { CStr::from_ptr(fs.f_mntonname.as_ptr()) }.to_bytes();
    if root == b"/" || root == b"/Volumes" || root == mount || walk::is_mount(root) {
        return Err("请选择磁盘内的文件夹。".into());
    }
    let metadata = path.metadata().map_err(|e| format!("无法读取此文件夹：{e}"))?;
    if !metadata.is_dir() { return Err("请选择有效的文件夹。".into()); }
    let mut hasher = std::collections::hash_map::DefaultHasher::new();
    path.hash(&mut hasher);
    metadata.ino().hash(&mut hasher);
    // A replacement disk at the same mount path must not serve an old snapshot.
    if walk::is_external_mount(&fs) {
        match validate(Path::new(std::ffi::OsStr::from_bytes(mount))) {
            Ok(identity) => identity.hash(&mut hasher),
            Err(_) => unsafe { CStr::from_ptr(fs.f_mntfromname.as_ptr()) }.to_bytes().hash(&mut hasher),
        }
    }
    Ok((path, format!("folder-{:016x}", hasher.finish())))
}

pub fn scope_for_volume(q: &mut Query, root: &[u8]) -> bool {
    let within = |path: &[u8], parent: &[u8]| parent == b"/" || (path.starts_with(parent) && (path.len() == parent.len() || path[parent.len()] == b'/'));
    match &q.scope {
        Some(scope) if within(scope, root) => true,
        Some(scope) if !within(root, scope) => false,
        _ => { q.scope = Some(root.to_vec()); true }
    }
}

fn mounted_stats() -> Vec<libc::statfs> {
    // The mount table remains readable when a disk's root has no permission;
    // such disks must still be listed so the user can authorize them.
    let count = unsafe { libc::getfsstat(std::ptr::null_mut(), 0, libc::MNT_NOWAIT) };
    if count <= 0 { return Vec::new() }
    let mut buffer: Vec<libc::statfs> = (0..count + 8).map(|_| unsafe { std::mem::zeroed() }).collect();
    let count = unsafe { libc::getfsstat(buffer.as_mut_ptr(), std::mem::size_of_val(buffer.as_slice()) as _, libc::MNT_NOWAIT) };
    buffer.truncate(count.max(0) as usize);
    buffer.retain(walk::is_external_mount);
    buffer
}

fn mounted() -> Vec<(PathBuf, String)> {
    let mut mounts: Vec<_> = mounted_stats().into_iter().map(|stat| {
        let name = unsafe { CStr::from_ptr(stat.f_mntonname.as_ptr()) }.to_bytes();
        let path = PathBuf::from(std::ffi::OsStr::from_bytes(name));
        let id = volume_identity(&path, &stat);
        (path, id)
    }).collect();
    mounts.sort_by(|a, b| a.0.cmp(&b.0));
    mounts
}

fn validate(path: &Path) -> Result<String, String> {
    let root = path.as_os_str().as_bytes();
    let canonical = std::fs::canonicalize(path).ok();
    let matched = mounted_stats().into_iter().find(|stat| {
        let mount = unsafe { CStr::from_ptr(stat.f_mntonname.as_ptr()) }.to_bytes();
        mount == root || canonical.as_deref().is_some_and(|c| c.as_os_str().as_bytes() == mount)
    }).ok_or_else(|| "请选择已连接磁盘的根目录。".to_string())?;
    let mount = unsafe { CStr::from_ptr(matched.f_mntonname.as_ptr()) }.to_bytes();
    Ok(volume_identity(Path::new(std::ffi::OsStr::from_bytes(mount)), &matched))
}

fn volume_identity(path: &Path, stat: &libc::statfs) -> String {
    let root = path.as_os_str().as_bytes();
    if let Ok(cpath) = CString::new(root) {
        let mut attrs: libc::attrlist = unsafe { std::mem::zeroed() };
        attrs.bitmapcount = libc::ATTR_BIT_MAP_COUNT;
        attrs.volattr = 0x8004_0000; // ATTR_VOL_INFO | ATTR_VOL_UUID
        let mut buffer = [0u8; 20];
        let result = unsafe { libc::getattrlist(cpath.as_ptr(), (&raw mut attrs).cast(), buffer.as_mut_ptr().cast(), buffer.len(), 0) };
        if result == 0 {
            if buffer[4..].iter().any(|b| *b != 0) {
                return buffer[4..].iter().map(|b| format!("{b:02x}")).collect();
            }
        } else if matches!(std::io::Error::last_os_error().raw_os_error(), Some(libc::EPERM | libc::EACCES)) {
            return format!("unreadable:{}", path.display());
        }
    }
    // Network or virtual filesystems may not expose a volume UUID. Their mount
    // source is stable across reconnects, unlike a device number or mount-time fsid.
    let source = unsafe { CStr::from_ptr(stat.f_mntfromname.as_ptr()) }.to_bytes();
    let mut hasher = std::collections::hash_map::DefaultHasher::new();
    source.hash(&mut hasher);
    format!("network-{:016x}", hasher.finish())
}

fn volume_name(path: &Path) -> String {
    let fallback = || path.file_name().unwrap_or_default().to_string_lossy().into_owned();
    let Ok(cpath) = CString::new(path.as_os_str().as_bytes()) else { return fallback() };
    let mut attrs: libc::attrlist = unsafe { std::mem::zeroed() };
    attrs.bitmapcount = libc::ATTR_BIT_MAP_COUNT;
    attrs.volattr = 0x8000_2000; // ATTR_VOL_INFO | ATTR_VOL_NAME
    let mut buffer = [0u8; 1024];
    let result = unsafe { libc::getattrlist(cpath.as_ptr(), (&raw mut attrs).cast(), buffer.as_mut_ptr().cast(), buffer.len(), 0) };
    if result == 0 {
        let total = u32::from_ne_bytes(buffer[0..4].try_into().unwrap()) as usize;
        if total >= 12 && total <= buffer.len() {
            let offset = i32::from_ne_bytes(buffer[4..8].try_into().unwrap());
            let length = u32::from_ne_bytes(buffer[8..12].try_into().unwrap()) as usize;
            if offset >= 8 {
                let start = 4usize.saturating_add(offset as usize);
                let end = start.saturating_add(length);
                if end <= total {
                    let raw = &buffer[start..end];
                    let trimmed = raw.strip_suffix(&[0]).unwrap_or(raw);
                    if !trimmed.is_empty() {
                        return String::from_utf8_lossy(trimmed).into_owned();
                    }
                }
            }
        }
    }
    fallback()
}

fn filesystem(path: &[u8]) -> Result<libc::statfs, String> {
    let path = CString::new(path).map_err(|e| e.to_string())?;
    let mut stat = unsafe { std::mem::zeroed() };
    if unsafe { libc::statfs(path.as_ptr(), &mut stat) } != 0 {
        return Err(std::io::Error::last_os_error().to_string());
    }
    Ok(stat)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn custom_mountpoint_volumes_are_recognized_while_system_mounts_stay_excluded() {
        const ROOTFS: u32 = 0x0000_4000;
        const DONTBROWSE: u32 = 0x0010_0000;
        assert!(walk::is_external_mount_meta(
            b"/Users/demo/Library/Containers/com.tencent.xinWeChat/Data/Documents/xwechat_files/wxid/msg/file",
            b"apfs",
            0x04a0_9218 | DONTBROWSE,
        ));
        assert!(walk::is_external_mount_meta(b"/Volumes/AppPorts", b"apfs", 0x04a0_9218));
        assert!(walk::is_external_mount_meta(b"/Volumes/forgejo", b"smbfs", 0x0000_0018));
        assert!(!walk::is_external_mount_meta(b"/", b"apfs", ROOTFS));
        assert!(!walk::is_external_mount_meta(b"/System/Volumes/Data", b"apfs", DONTBROWSE));
        assert!(!walk::is_external_mount_meta(b"/dev", b"devfs", DONTBROWSE));
        assert!(!walk::is_external_mount_meta(b"/System/Volumes/Data/home", b"autofs", DONTBROWSE));
        assert!(!walk::is_external_mount_meta(b"/private/var/run/com.apple.security.cryptexd/mnt/x", b"apfs", DONTBROWSE));
        assert!(!walk::is_external_mount_meta(b"/private/var/folders/xx/yy/T/AppTranslocation/abc", b"nullfs", DONTBROWSE));
        assert!(!walk::is_external_mount_meta(b"/Volumes/.timemachine/snap", b"apfs", DONTBROWSE));
        assert!(!walk::is_external_mount_meta(b"/Library/Developer/CoreSimulator/Volumes/iOS_22", b"apfs", DONTBROWSE));
    }

    #[test]
    fn scope_for_custom_mount_handles_root_parent_and_subfolder() {
        let mount = b"/Users/demo/Library/Containers/com.tencent.xinWeChat/Data/Documents/xwechat_files/wxid/msg/file";
        let mut all = Query::parse("", "/Users/demo").unwrap();
        assert!(scope_for_volume(&mut all, mount));
        assert_eq!(all.scope.as_deref(), Some(mount.as_slice()));

        let mut parent = Query::parse("", "/Users/demo").unwrap();
        parent.scope = Some(b"/Users/demo/Library/Containers/com.tencent.xinWeChat".to_vec());
        assert!(scope_for_volume(&mut parent, mount));
        assert_eq!(parent.scope.as_deref(), Some(mount.as_slice()));

        let mut sub = Query::parse("", "/Users/demo").unwrap();
        let subdir = b"/Users/demo/Library/Containers/com.tencent.xinWeChat/Data/Documents/xwechat_files/wxid/msg/file/2026-02";
        sub.scope = Some(subdir.to_vec());
        assert!(scope_for_volume(&mut sub, mount));
        assert_eq!(sub.scope.as_deref(), Some(subdir.as_slice()));

        let mut sibling = Query::parse("", "/Users/demo").unwrap();
        sibling.scope = Some(b"/Users/demo/Documents".to_vec());
        assert!(!scope_for_volume(&mut sibling, mount));
    }
}
