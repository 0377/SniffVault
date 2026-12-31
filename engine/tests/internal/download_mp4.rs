use super::support;

use support::fixture_server;
use tempfile::tempdir;
use video_sniffing_engine::test_api::{download_mp4_with_new_client, Checkpoint, CheckpointBody};

#[tokio::test]
async fn recovery_direct_get_works_without_head_and_checks_ranges() {
    use axum::{
        http::{header, HeaderMap, StatusCode},
        routing::get,
        Router,
    };
    use tokio::net::TcpListener;
    let server = Router::new()
        .route(
            "/get-only",
            get(|| async { "abcdef" }).head(|| async { StatusCode::METHOD_NOT_ALLOWED }),
        )
        .route(
            "/ignored",
            get(|| async { ([(header::ACCEPT_RANGES, "bytes")], "abcdef") }),
        )
        .route(
            "/stale",
            get(|h: HeaderMap| async move {
                if h.contains_key(header::RANGE) {
                    (StatusCode::RANGE_NOT_SATISFIABLE, "")
                } else {
                    (StatusCode::OK, "abcdef")
                }
            }),
        )
        .route(
            "/wrong",
            get(|h: HeaderMap| async move {
                if h.contains_key(header::RANGE) {
                    (
                        StatusCode::PARTIAL_CONTENT,
                        [(header::CONTENT_RANGE, "bytes 0-2/6")],
                        "abc",
                    )
                } else {
                    (StatusCode::OK, [(header::ACCEPT_RANGES, "bytes")], "abcdef")
                }
            }),
        )
        .route(
            "/resume",
            get(|h: HeaderMap| async move {
                if h.get(header::RANGE).is_some_and(|v| v == "bytes=3-") {
                    (
                        StatusCode::PARTIAL_CONTENT,
                        [(header::CONTENT_RANGE, "bytes 3-5/6")],
                        "def",
                    )
                } else {
                    (
                        StatusCode::BAD_REQUEST,
                        [(header::ACCEPT_RANGES, "bytes")],
                        "",
                    )
                }
            }),
        );
    let listener = TcpListener::bind("127.0.0.1:0").await.unwrap();
    let addr = listener.local_addr().unwrap();
    let handle = tokio::spawn(async move {
        axum::serve(listener, server).await.unwrap();
    });
    for case in ["get-only", "ignored", "stale", "resume", "wrong"] {
        let dir = tempdir().unwrap();
        let part = dir.path().join("file.mp4.part");
        let output = dir.path().join("file.mp4");
        let checkpoint = (case != "get-only").then(|| {
            std::fs::write(&part, b"abc").unwrap();
            Checkpoint {
                version: 1,
                body: CheckpointBody::Mp4 {
                    temp_dir: dir.path().to_string_lossy().into(),
                    part_path: part.to_string_lossy().into(),
                    bytes_done: 3,
                },
            }
        });
        let result = download_mp4_with_new_client(
            &format!("http://{addr}/{case}"),
            dir.path(),
            &output,
            checkpoint,
        )
        .await;
        if case == "wrong" {
            assert!(result.is_err());
            assert!(!output.exists());
            assert_eq!(std::fs::read(part).unwrap(), b"abc");
        } else {
            assert_eq!(result.unwrap_or_else(|err| panic!("{case}: {err}")).1, 6);
            assert_eq!(std::fs::read(output).unwrap(), b"abcdef");
        }
    }
    handle.abort();
}

#[tokio::test]
async fn mp4_download_completes() {
    let dir = tempdir().unwrap();
    let temp = dir.path().join(".dl/task-1");
    let output = dir.path().join("media/sample.mp4");
    let (addr, _guard) = fixture_server::serve_dir(fixture_server::fixtures_dir()).await;
    let url = format!("http://{addr}/sample.mp4");

    let (final_path, bytes) = download_mp4_with_new_client(&url, &temp, &output, None)
        .await
        .unwrap();

    let expected = std::fs::read(fixture_server::fixtures_dir().join("sample.mp4")).unwrap();
    assert_eq!(bytes as usize, expected.len());
    assert!(final_path.exists());
    assert_eq!(std::fs::read(&final_path).unwrap(), expected);
}

#[tokio::test]
async fn mp4_resume_after_interrupt() {
    let dir = tempdir().unwrap();
    let temp = dir.path().join(".dl/task-1");
    let output = dir.path().join("media/sample.mp4");
    let fixture_bytes = std::fs::read(fixture_server::fixtures_dir().join("sample.mp4")).unwrap();
    let half = fixture_bytes.len() / 2;

    let part = temp.join("sample.mp4.part");
    std::fs::create_dir_all(&temp).unwrap();
    std::fs::write(&part, &fixture_bytes[..half]).unwrap();

    let checkpoint = Checkpoint {
        version: 1,
        body: CheckpointBody::Mp4 {
            temp_dir: temp.to_string_lossy().into(),
            part_path: part.to_string_lossy().into(),
            bytes_done: half as u64,
        },
    };

    let (addr, _guard) = fixture_server::serve_dir(fixture_server::fixtures_dir()).await;
    let url = format!("http://{addr}/sample.mp4");

    let (final_path, bytes) = download_mp4_with_new_client(&url, &temp, &output, Some(checkpoint))
        .await
        .unwrap();

    assert_eq!(bytes as usize, fixture_bytes.len());
    assert_eq!(std::fs::read(&final_path).unwrap(), fixture_bytes);
}

#[tokio::test]
async fn mp4_resume_missing_part_resets() {
    let dir = tempdir().unwrap();
    let temp = dir.path().join(".dl/task-1");
    let output = dir.path().join("media/sample.mp4");
    let fixture_bytes = std::fs::read(fixture_server::fixtures_dir().join("sample.mp4")).unwrap();
    let half = fixture_bytes.len() / 2;

    std::fs::create_dir_all(&temp).unwrap();
    let part = temp.join("sample.mp4.part");

    let checkpoint = Checkpoint {
        version: 1,
        body: CheckpointBody::Mp4 {
            temp_dir: temp.to_string_lossy().into(),
            part_path: part.to_string_lossy().into(),
            bytes_done: half as u64,
        },
    };

    let (addr, _guard) = fixture_server::serve_dir(fixture_server::fixtures_dir()).await;
    let url = format!("http://{addr}/sample.mp4");

    let (final_path, bytes) = download_mp4_with_new_client(&url, &temp, &output, Some(checkpoint))
        .await
        .unwrap();

    assert_eq!(bytes as usize, fixture_bytes.len());
    assert_eq!(std::fs::read(&final_path).unwrap(), fixture_bytes);
    assert!(!part.exists());
}
