//! Storage permissions and independently managed disk indexes for settings.

use fsearch::Engine;
use serde_json::{Value, json};

fn gated_paths(home: &str) -> Vec<String> {
    fsearch::gated(home)
        .into_iter()
        .filter(|path| path.as_slice() != b"/Volumes")
        .map(|path| String::from_utf8_lossy(&path).into_owned())
        .collect()
}

pub fn status(engine: &Engine) -> Value {
    json!({
        "ok": true,
        "full_disk_access": fsearch::has_full_disk_access(),
        "active_full_disk_access": engine.status().full_disk_access,
        "gated_paths": gated_paths(engine.home()),
        "internal": engine.internal_index_status(),
        "volumes": engine.external_storage_status(),
        "settings": engine.index_settings(),
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn gated_paths_cover_home_containers_and_exclude_volumes() {
        let paths = gated_paths("/Users/demo/");
        assert!(paths.contains(&"/Users/demo/Library/Containers".to_string()));
        assert!(paths.contains(&"/Users/demo/Library/Group Containers".to_string()));
        assert!(paths.contains(&"/Users/demo/Desktop".to_string()));
        assert!(!paths.iter().any(|p| p == "/Volumes"));
    }
}
