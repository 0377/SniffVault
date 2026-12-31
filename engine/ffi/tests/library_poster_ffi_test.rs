use std::ffi::{CStr, CString};
use std::path::{Path, PathBuf};
use std::time::Duration;

use tempfile::tempdir;
use video_sniffing_engine::{
    Engine, MediaKind, ResolveOutcome, ResolveUrlResult, ResourceCandidate,
};
use video_sniffing_engine_ffi::handle::{engine_destroy, engine_free_string, engine_open};
use video_sniffing_engine_ffi::sync_dispatch::engine_refresh_library_poster;

#[path = "../../tests/support/poster_server.rs"]
mod poster_server;
use poster_server::spawn_file_server_for;

fn write_poster_page(page_root: &Path, poster_url: &str) -> PathBuf {
    let page = page_root.join("page.html");
    let html = format!(
        r#"<!DOCTYPE html><html><head>
<meta property="og:image" content="{poster_url}">
</head><body></body></html>"#
    );
    std::fs::write(&page, html).unwrap();
    page
}

#[test]
fn refresh_library_poster_ffi_returns_item() {
    let dir = tempdir().unwrap();
    let mut engine = Engine::open(dir.path()).unwrap();
    let fixtures = PathBuf::from(env!("CARGO_MANIFEST_DIR")).join("../tests/fixtures/posters");
    let (poster_addr, poster_server) = spawn_file_server_for(Duration::from_secs(5), fixtures, 1);

    let page_root = dir.path().join("pages");
    std::fs::create_dir_all(&page_root).unwrap();
    let poster_url = format!("http://{}/sample.jpg", poster_addr);
    write_poster_page(&page_root, &poster_url);
    let (page_addr, page_server) = spawn_file_server_for(Duration::from_secs(5), page_root, 1);

    let media = engine.media_dir().join("m.mp4");
    std::fs::write(&media, b"v").unwrap();
    let page_source = format!("http://{}/page.html", page_addr);
    let (item, _) = engine
        .register_completed_single("片", media.to_str().unwrap(), Some(&page_source), None)
        .unwrap();
    assert!(item.poster_path.is_none());
    let item_id = item.id.clone();
    drop(engine);

    let path = CString::new(dir.path().to_str().unwrap()).unwrap();
    let handle = unsafe { engine_open(path.as_ptr()) };
    assert!(!handle.is_null());

    let item_id_c = CString::new(item_id).unwrap();
    let result =
        unsafe { engine_refresh_library_poster(handle, item_id_c.as_ptr(), std::ptr::null()) };
    assert!(!result.is_null());

    let json_str = unsafe { CStr::from_ptr(result).to_str().unwrap() };
    let parsed: serde_json::Value = serde_json::from_str(json_str).unwrap();
    assert_eq!(parsed["ok"], true);
    assert!(parsed["data"]["item"]["poster_path"]
        .as_str()
        .unwrap()
        .contains(".posters"));

    unsafe { engine_free_string(result) };
    poster_server.join().unwrap();
    page_server.join().unwrap();
    unsafe { engine_destroy(handle) };
}

#[test]
fn resolve_url_result_serde_roundtrip_includes_poster_url() {
    let original = ResolveUrlResult {
        outcome: ResolveOutcome::Single(ResourceCandidate {
            id: "c1".into(),
            url: "https://example.com/v.mp4".into(),
            title: Some("t".into()),
            kind: MediaKind::Mp4,
            quality: None,
            page_url: None,
        }),
        poster_url: Some("https://example.com/p.jpg".into()),
    };
    let json = serde_json::to_string(&original).unwrap();
    assert!(json.contains("poster_url"));
    let back: ResolveUrlResult = serde_json::from_str(&json).unwrap();
    assert_eq!(back.poster_url, original.poster_url);
    assert_eq!(back.outcome, original.outcome);
}
