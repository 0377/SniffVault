use super::support;

use support::fixture_server;
use tempfile::tempdir;
use video_sniffing_engine::test_api::download_hls_with_new_client;
use video_sniffing_engine::test_api::{Checkpoint, CheckpointBody};

fn fixtures_hls_dir() -> std::path::PathBuf {
    fixture_server::fixtures_dir().join("hls")
}

fn output_contains_ftyp(path: &std::path::Path) -> bool {
    let bytes = std::fs::read(path).unwrap();
    bytes.windows(4).any(|window| window == b"ftyp")
}

#[tokio::test]
async fn recovery_hls_resolves_redirects_and_fetches_each_playlist_once() {
    use axum::{response::Redirect, routing::get, Router};
    use std::sync::{
        atomic::{AtomicUsize, Ordering},
        Arc,
    };
    use tokio::net::TcpListener;
    let master = Arc::new(AtomicUsize::new(0));
    let media = Arc::new(AtomicUsize::new(0));
    let (m, v) = (master.clone(), media.clone());
    let server = Router::new()
        .route(
            "/start.m3u8",
            get(|| async { Redirect::temporary("/set/index.m3u8") }),
        )
        .route(
            "/set/index.m3u8",
            get(move || async move {
                m.fetch_add(1, Ordering::SeqCst);
                "#EXTM3U\n#EXT-X-STREAM-INF:BANDWIDTH=2000000,RESOLUTION=1280x720\nvariant.m3u8\n"
            }),
        )
        .route(
            "/set/variant.m3u8",
            get(|| async { Redirect::temporary("/media/list.m3u8") }),
        )
        .route(
            "/media/list.m3u8",
            get(move || async move {
                v.fetch_add(1, Ordering::SeqCst);
                include_str!("../fixtures/hls/media.m3u8")
            }),
        )
        .route(
            "/media/segments/seg0.ts",
            get(|| async { include_bytes!("../fixtures/hls/segments/seg0.ts").as_slice() }),
        );
    let listener = TcpListener::bind("127.0.0.1:0").await.unwrap();
    let addr = listener.local_addr().unwrap();
    let handle = tokio::spawn(async move {
        axum::serve(listener, server).await.unwrap();
    });
    let dir = tempdir().unwrap();
    let output = dir.path().join("file.mp4");
    let temp = dir.path().join("temp");
    download_hls_with_new_client(
        &format!("http://{addr}/start.m3u8"),
        &temp,
        &output,
        None,
        None,
    )
    .await
    .unwrap();
    assert!(output_contains_ftyp(&output));
    assert_eq!(master.load(Ordering::SeqCst), 1);
    assert_eq!(media.load(Ordering::SeqCst), 1);
    assert_eq!(
        std::fs::read_to_string(temp.join("media.url")).unwrap(),
        format!("http://{addr}/media/list.m3u8")
    );
    handle.abort();
}

#[tokio::test]
async fn recovery_hls_repairs_missing_segments_in_playlist_order() {
    let dir = tempdir().unwrap();
    let temp = dir.path().join(".dl/task");
    std::fs::create_dir_all(&temp).unwrap();
    let seg = std::fs::read(fixtures_hls_dir().join("segments/seg0.ts")).unwrap();
    std::fs::write(temp.join("seg0001.ts"), &seg).unwrap();
    std::fs::write(dir.path().join("first.ts"), &seg).unwrap();
    std::fs::write(dir.path().join("list.m3u8"),
        "#EXTM3U\n#EXT-X-TARGETDURATION:10\n#EXTINF:1.5,\nfirst.ts\n#EXTINF:1.5,\nsecond.ts\n#EXT-X-ENDLIST\n").unwrap();
    let (addr, _guard) = fixture_server::serve_dir(dir.path().to_owned()).await;
    let url = format!("http://{addr}/list.m3u8");
    let checkpoint = Checkpoint {
        version: 1,
        body: CheckpointBody::Hls {
            temp_dir: temp.to_string_lossy().into(),
            media_playlist_url: url.clone(),
            variant_url: None,
            segments_done: vec![0, 1],
            segment_paths: vec![
                temp.join("seg0000.ts").to_string_lossy().into(),
                temp.join("seg0001.ts").to_string_lossy().into(),
            ],
            encryption: None,
        },
    };
    download_hls_with_new_client(
        &url,
        &temp,
        &dir.path().join("ok.mp4"),
        None,
        Some(checkpoint),
    )
    .await
    .unwrap();
    let list = std::fs::read_to_string(temp.join("concat.txt")).unwrap();
    assert!(list.find("seg0000.ts").unwrap() < list.find("seg0001.ts").unwrap());
}

#[tokio::test]
async fn recovery_hls_changed_playlist_cannot_reuse_old_files_after_retry() {
    let dir = tempdir().unwrap();
    let temp = dir.path().join(".dl/task");
    std::fs::create_dir_all(&temp).unwrap();
    let (addr, _guard) = fixture_server::serve_dir(dir.path().to_owned()).await;
    let url = format!("http://{addr}/list.m3u8");
    let body = "#EXTM3U\n#EXT-X-TARGETDURATION:10\n#EXTINF:1.5,\nnew.ts\n#EXT-X-ENDLIST\n";
    std::fs::write(dir.path().join("list.m3u8"), body).unwrap();
    std::fs::write(temp.join("media.url"), &url).unwrap();
    std::fs::write(temp.join("media.m3u8"), body.replace("new.ts", "old.ts")).unwrap();
    let old = temp.join("seg0000.ts");
    std::fs::copy(fixtures_hls_dir().join("segments/seg0.ts"), &old).unwrap();
    let checkpoint = Checkpoint {
        version: 1,
        body: CheckpointBody::Hls {
            temp_dir: temp.to_string_lossy().into(),
            media_playlist_url: url.clone(),
            variant_url: None,
            segments_done: vec![0],
            segment_paths: vec![old.to_string_lossy().into()],
            encryption: None,
        },
    };
    let output = dir.path().join("wrong.mp4");
    for _ in 0..2 {
        assert!(
            download_hls_with_new_client(&url, &temp, &output, None, Some(checkpoint.clone()))
                .await
                .is_err()
        );
        assert!(!output.exists());
    }
}

#[tokio::test]
async fn hls_plain_merge_produces_ftyp() {
    let dir = tempdir().unwrap();
    let temp = dir.path().join(".dl/task-hls-plain");
    let output = dir.path().join("media/plain.mp4");
    let (addr, _guard) = fixture_server::serve_dir(fixtures_hls_dir()).await;
    let url = format!("http://{addr}/media.m3u8");

    let final_path = download_hls_with_new_client(&url, &temp, &output, None, None)
        .await
        .unwrap();

    assert!(final_path.exists());
    assert!(output_contains_ftyp(&final_path));
}

#[tokio::test]
async fn hls_aes128_to_mp4() {
    let dir = tempdir().unwrap();
    let temp = dir.path().join(".dl/task-hls-encrypted");
    let output = dir.path().join("media/encrypted.mp4");
    let (addr, _guard) = fixture_server::serve_dir(fixtures_hls_dir()).await;
    let url = format!("http://{addr}/encrypted.m3u8");

    let final_path = download_hls_with_new_client(&url, &temp, &output, None, None)
        .await
        .unwrap();

    assert!(final_path.exists());
    assert!(output_contains_ftyp(&final_path));
    assert!(std::fs::metadata(&final_path).unwrap().len() > 1024);
}

#[tokio::test]
async fn hls_master_highest() {
    let dir = tempdir().unwrap();
    let temp = dir.path().join(".dl/task-hls-master");
    let output = dir.path().join("media/master.mp4");
    let (addr, _guard) = fixture_server::serve_dir(fixtures_hls_dir()).await;
    let url = format!("http://{addr}/master.m3u8");

    let final_path = download_hls_with_new_client(&url, &temp, &output, Some("highest"), None)
        .await
        .unwrap();

    assert!(final_path.exists());
    assert!(output_contains_ftyp(&final_path));
}

#[tokio::test]
async fn hls_resumes_from_checkpoint() {
    let dir = tempdir().unwrap();
    let hls_dir = dir.path().join("hls");
    let fixtures = fixtures_hls_dir();
    let seg = std::fs::read(fixtures.join("segments/seg0.ts")).unwrap();
    std::fs::create_dir_all(hls_dir.join("segments")).unwrap();
    std::fs::write(hls_dir.join("segments/seg0.ts"), &seg).unwrap();
    std::fs::write(hls_dir.join("segments/seg1.ts"), &seg).unwrap();
    std::fs::write(
        hls_dir.join("two.m3u8"),
        "#EXTM3U\n#EXT-X-VERSION:3\n#EXT-X-TARGETDURATION:10\n#EXT-X-MEDIA-SEQUENCE:0\n#EXTINF:1.5,\nsegments/seg0.ts\n#EXTINF:1.5,\nsegments/seg1.ts\n#EXT-X-ENDLIST\n",
    )
    .unwrap();

    let temp = dir.path().join(".dl/task-hls-resume");
    let output = dir.path().join("media/resumed.mp4");
    std::fs::create_dir_all(&temp).unwrap();
    std::fs::write(temp.join("seg0000.ts"), &seg).unwrap();

    let (addr, _guard) = fixture_server::serve_dir(hls_dir).await;
    let playlist_url = format!("http://{addr}/two.m3u8");
    let checkpoint = Checkpoint {
        version: 1,
        body: CheckpointBody::Hls {
            temp_dir: temp.to_string_lossy().into_owned(),
            media_playlist_url: playlist_url.clone(),
            variant_url: None,
            segments_done: vec![0],
            segment_paths: vec![temp.join("seg0000.ts").to_string_lossy().into_owned()],
            encryption: None,
        },
    };

    let final_path =
        download_hls_with_new_client(&playlist_url, &temp, &output, None, Some(checkpoint))
            .await
            .unwrap();

    assert!(final_path.exists());
    assert!(output_contains_ftyp(&final_path));
    assert!(temp.join("seg0001.ts").is_file());
}
