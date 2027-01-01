// SPDX-License-Identifier: AGPL-3.0-or-later
use super::{read_settings, save_settings_at, AppSettings};
use std::fs;

#[test]
fn tab_save_preserves_incompatible_and_truncated_files() {
    let dir = tempfile::tempdir().unwrap();
    let path = dir.path().join("app-settings.json");
    let mut original = serde_json::to_value(AppSettings::default()).unwrap();
    original["hostname"] = "custom.example".into();
    original["node_config"]["num_cpus"] = 6.into();
    original["image_tag"] = "future-backend".into();
    let incompatible = serde_json::to_vec(&original).unwrap();
    for bytes in [incompatible.as_slice(), &b"{\"node_config\":"[..]] {
        fs::write(&path, bytes).unwrap();
        let mut fallback = read_settings(&path).unwrap_or_default();
        fallback.active_tab = "settings".into();
        assert!(save_settings_at(&path, &fallback).is_err());
        assert_eq!(fs::read(&path).unwrap(), bytes);
    }
}

#[test]
fn first_run_and_valid_updates_still_work() {
    let dir = tempfile::tempdir().unwrap();
    let path = dir.path().join("app-settings.json");
    let mut settings = read_settings(&path).unwrap();
    settings.hostname = "custom.example".into();
    save_settings_at(&path, &settings).unwrap();
    settings.active_tab = "dashboard".into();
    save_settings_at(&path, &settings).unwrap();
    let saved = read_settings(&path).unwrap();
    assert_eq!(saved.hostname, "custom.example");
    assert_eq!(saved.active_tab, "dashboard");
}
