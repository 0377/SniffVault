use std::ffi::{CStr, CString};
use std::fs;
use tempfile::tempdir;
use video_sniffing_engine::Engine;
use video_sniffing_engine_ffi::handle::{engine_destroy, engine_free_string, engine_open};
use video_sniffing_engine_ffi::sync_dispatch::{
    engine_list_episodes, engine_list_library, engine_merge_library_items, engine_rename_episode,
    engine_rename_library_item,
};

#[test]
fn rename_and_merge_ffi_ok_json() {
    let dir = tempdir().unwrap();
    let mut engine = Engine::open(dir.path()).unwrap();
    let media = engine.media_dir().join("a.mp4");
    fs::write(&media, b"x").unwrap();
    let (item, _) = engine
        .register_completed_single("旧", media.to_str().unwrap(), None, None)
        .unwrap();
    let mut register = |title: &str, idx: u32| {
        let path = engine.media_dir().join(format!("ep{idx}.mp4"));
        fs::write(&path, b"x").unwrap();
        engine
            .register_completed_episode(
                title,
                Some(1),
                idx,
                "集",
                path.to_str().unwrap(),
                None,
                None,
            )
            .unwrap()
            .0
            .id
    };
    let src = register("示意剧（副本 2）", 1);
    let tgt = register("示意剧", 2);
    drop(engine);

    let path = CString::new(dir.path().to_str().unwrap()).unwrap();
    let handle = unsafe { engine_open(path.as_ptr()) };
    let item_id = CString::new(item.id).unwrap();
    let new_title = CString::new("新").unwrap();
    let rename_ptr =
        unsafe { engine_rename_library_item(handle, item_id.as_ptr(), new_title.as_ptr()) };
    let rename_json: serde_json::Value =
        serde_json::from_str(unsafe { CStr::from_ptr(rename_ptr).to_str().unwrap() }).unwrap();
    assert_eq!(rename_json["ok"], true);
    unsafe { engine_free_string(rename_ptr) };

    let src_id = CString::new(src).unwrap();
    let tgt_id = CString::new(tgt).unwrap();
    let merge_ptr =
        unsafe { engine_merge_library_items(handle, src_id.as_ptr(), tgt_id.as_ptr(), 0) };
    let merge_json: serde_json::Value =
        serde_json::from_str(unsafe { CStr::from_ptr(merge_ptr).to_str().unwrap() }).unwrap();
    assert_eq!(merge_json["ok"], true);
    unsafe { engine_free_string(merge_ptr) };

    let lib_ptr = unsafe { engine_list_library(handle) };
    let lib: serde_json::Value =
        serde_json::from_str(unsafe { CStr::from_ptr(lib_ptr).to_str().unwrap() }).unwrap();
    assert_eq!(lib["data"].as_array().unwrap().len(), 2); // single + merged series
    unsafe { engine_free_string(lib_ptr) };
    unsafe { engine_destroy(handle) };
}

#[test]
fn rename_episode_ffi_ok_json() {
    let dir = tempdir().unwrap();
    let mut engine = Engine::open(dir.path()).unwrap();
    let media = engine.media_dir().join("ep1.mp4");
    fs::write(&media, b"x").unwrap();
    let (item, ep) = engine
        .register_completed_episode(
            "示意剧",
            Some(1),
            1,
            "第1集",
            media.to_str().unwrap(),
            None,
            None,
        )
        .unwrap();
    let ep_id_str = ep.id.clone();
    drop(engine);

    let path = CString::new(dir.path().to_str().unwrap()).unwrap();
    let handle = unsafe { engine_open(path.as_ptr()) };
    let ep_id = CString::new(ep_id_str.clone()).unwrap();
    let new_title = CString::new("新第1集").unwrap();
    let ptr = unsafe { engine_rename_episode(handle, ep_id.as_ptr(), new_title.as_ptr()) };
    let v: serde_json::Value =
        serde_json::from_str(unsafe { CStr::from_ptr(ptr).to_str().unwrap() }).unwrap();
    assert_eq!(v["ok"], true);
    unsafe { engine_free_string(ptr) };

    let item_id = CString::new(item.id).unwrap();
    let eps_ptr = unsafe { engine_list_episodes(handle, item_id.as_ptr()) };
    let eps: serde_json::Value =
        serde_json::from_str(unsafe { CStr::from_ptr(eps_ptr).to_str().unwrap() }).unwrap();
    let episodes = eps["data"].as_array().unwrap();
    assert_eq!(episodes.len(), 1);
    assert_eq!(episodes[0]["id"], ep_id_str);
    assert_eq!(episodes[0]["title"], "新第1集");
    unsafe { engine_free_string(eps_ptr) };
    unsafe { engine_destroy(handle) };
}

#[test]
fn rename_ffi_invalid_title_returns_error_json() {
    let dir = tempdir().unwrap();
    let mut engine = Engine::open(dir.path()).unwrap();
    let media = engine.media_dir().join("a.mp4");
    fs::write(&media, b"x").unwrap();
    let (item, _) = engine
        .register_completed_single("x", media.to_str().unwrap(), None, None)
        .unwrap();
    drop(engine);

    let path = CString::new(dir.path().to_str().unwrap()).unwrap();
    let handle = unsafe { engine_open(path.as_ptr()) };
    let item_id = CString::new(item.id).unwrap();
    let blank = CString::new("   ").unwrap();
    let ptr = unsafe { engine_rename_library_item(handle, item_id.as_ptr(), blank.as_ptr()) };
    let v: serde_json::Value =
        serde_json::from_str(unsafe { CStr::from_ptr(ptr).to_str().unwrap() }).unwrap();
    assert_ne!(v.get("ok"), Some(&serde_json::Value::Bool(true)));
    unsafe { engine_free_string(ptr) };
    unsafe { engine_destroy(handle) };
}
