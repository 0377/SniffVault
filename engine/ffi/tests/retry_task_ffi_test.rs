use std::ffi::{CStr, CString};

use tempfile::tempdir;
use video_sniffing_engine::Engine;
use video_sniffing_engine_ffi::handle::{engine_destroy, engine_free_string, engine_open};
use video_sniffing_engine_ffi::sync_dispatch::{engine_list_tasks, engine_retry_task};

fn seed_failed(data_dir: &std::path::Path, id: &str, source_url: &str) {
    let mut e = Engine::open(data_dir).unwrap();
    let generated = e.enqueue_single(id, source_url, None, None, None).unwrap();
    // Test-only fault injection. Retry itself goes through the public FFI.
    rusqlite::Connection::open(data_dir.join("tasks.db"))
        .unwrap()
        .execute(
            "UPDATE download_tasks SET id=?1,status='failed',error_message='err' WHERE id=?2",
            [id, &generated],
        )
        .unwrap();
}

#[test]
fn engine_retry_task_null_url_fast_path() {
    let dir = tempdir().unwrap();
    seed_failed(dir.path(), "t1", "https://example.com/a.mp4");
    let path = CString::new(dir.path().to_str().unwrap()).unwrap();
    let handle = unsafe { engine_open(path.as_ptr()) };
    assert!(!handle.is_null());

    let task_id = CString::new("t1").unwrap();
    let result = unsafe { engine_retry_task(handle, task_id.as_ptr(), std::ptr::null()) };
    assert!(!result.is_null());
    let json_str = unsafe { CStr::from_ptr(result).to_str().unwrap() };
    assert!(json_str.contains("\"ok\":true"));
    unsafe { engine_free_string(result) };
    unsafe { engine_destroy(handle) };
}

#[test]
fn engine_retry_task_with_new_url_updates_list_tasks() {
    let dir = tempdir().unwrap();
    seed_failed(dir.path(), "t2", "https://example.com/old.mp4");
    let path = CString::new(dir.path().to_str().unwrap()).unwrap();
    let handle = unsafe { engine_open(path.as_ptr()) };
    assert!(!handle.is_null());

    let task_id = CString::new("t2").unwrap();
    let new_url = CString::new("https://new.example/v.mp4").unwrap();
    let result = unsafe { engine_retry_task(handle, task_id.as_ptr(), new_url.as_ptr()) };
    assert!(!result.is_null());
    unsafe { engine_free_string(result) };

    let listed = unsafe { engine_list_tasks(handle) };
    assert!(!listed.is_null());
    let json_str = unsafe { CStr::from_ptr(listed).to_str().unwrap() };
    assert!(json_str.contains("https://new.example/v.mp4"));
    assert!(json_str.contains("\"status\":\"queued\""));
    unsafe { engine_free_string(listed) };
    unsafe { engine_destroy(handle) };
}
