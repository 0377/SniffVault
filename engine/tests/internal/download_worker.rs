use super::support;

use std::sync::{mpsc, Arc, OnceLock};
use std::time::Duration;
use support::engine_download::interruptible_mp4_fixture_bytes as build_interruptible_mp4;
use support::fixture_server;
use support::hls_fixture::{build_multi_segment_hls_fixture, fixtures_hls_dir};
use tempfile::tempdir;
use tokio::sync::Mutex;
use uuid::Uuid;
use video_sniffing_engine::test_api::{
    run_worker, BundledFfmpegLocator, DownloadCommand, LibraryStore, TaskStore, WorkerConfig,
};
use video_sniffing_engine::{DownloadTask, TaskStatus};

fn large_mp4_fixture_bytes() -> Vec<u8> {
    let sample = std::fs::read(fixture_server::fixtures_dir().join("sample.mp4")).unwrap();
    build_interruptible_mp4(&sample)
}

fn serve_throttled_fixture(
    fixture_dir: std::path::PathBuf,
) -> impl std::future::Future<Output = (std::net::SocketAddr, fixture_server::ServerGuard)> {
    fixture_server::serve_dir_throttled(fixture_dir, 8_192, Duration::from_millis(5))
}

static WORKER_TEST_LOCK: OnceLock<Mutex<()>> = OnceLock::new();

async fn lock_worker_tests() -> tokio::sync::MutexGuard<'static, ()> {
    WORKER_TEST_LOCK.get_or_init(|| Mutex::new(())).lock().await
}

fn spawn_worker(
    data_dir: &std::path::Path,
) -> (mpsc::Sender<DownloadCommand>, std::thread::JoinHandle<()>) {
    let (cmd_tx, cmd_rx) = mpsc::channel();
    let config = WorkerConfig {
        data_dir: data_dir.to_path_buf(),
        media_dir: data_dir.join("media"),
        max_concurrency: 1,
        user_agent: None,
        default_quality_label: Some("highest".into()),
        ffmpeg: Arc::new(BundledFfmpegLocator::default()),
        task_event_tx: None,
    };
    let worker = std::thread::spawn(move || {
        let rt = tokio::runtime::Runtime::new().unwrap();
        rt.block_on(run_worker(config, cmd_rx));
    });
    (cmd_tx, worker)
}

fn stop_worker(cmd_tx: &mpsc::Sender<DownloadCommand>, worker: std::thread::JoinHandle<()>) {
    let (stop_tx, stop_rx) = mpsc::channel();
    cmd_tx.send(DownloadCommand::Stop { ack: stop_tx }).unwrap();
    let _ = stop_rx.recv();
    worker.join().unwrap();
}

async fn wait_for_task_status(
    store: &TaskStore,
    task_id: &str,
    want: TaskStatus,
    timeout: Duration,
) {
    let deadline = tokio::time::Instant::now() + timeout;
    loop {
        let task = store.get(task_id).unwrap();
        if task.status == want {
            return;
        }
        if task.status == TaskStatus::Failed {
            panic!("task failed: {:?}", task.error_message);
        }
        if tokio::time::Instant::now() > deadline {
            panic!("timeout waiting for {:?}, got {:?}", want, task.status);
        }
        tokio::time::sleep(Duration::from_millis(50)).await;
    }
}

async fn wait_until_running_or_progress(
    store: &TaskStore,
    task_id: &str,
    timeout: Duration,
) -> bool {
    let deadline = tokio::time::Instant::now() + timeout;
    loop {
        let task = store.get(task_id).unwrap();
        if matches!(
            task.status,
            TaskStatus::Completed | TaskStatus::Cancelled | TaskStatus::Failed
        ) {
            return false;
        }
        if task.status == TaskStatus::Running || task.progress_bytes > 0 {
            return true;
        }
        if tokio::time::Instant::now() > deadline {
            return false;
        }
        tokio::time::sleep(Duration::from_millis(10)).await;
    }
}

async fn wait_for_part_progress(
    store: &TaskStore,
    task_id: &str,
    part_path: &std::path::Path,
    min_bytes: u64,
    timeout: Duration,
) -> bool {
    let deadline = tokio::time::Instant::now() + timeout;
    loop {
        let task = store.get(task_id).unwrap();
        if matches!(
            task.status,
            TaskStatus::Completed | TaskStatus::Cancelled | TaskStatus::Failed
        ) {
            return false;
        }
        if part_path.is_file() {
            let bytes = std::fs::metadata(part_path).map(|m| m.len()).unwrap_or(0);
            if bytes >= min_bytes {
                return true;
            }
        }
        if tokio::time::Instant::now() > deadline {
            return false;
        }
        tokio::time::sleep(Duration::from_millis(10)).await;
    }
}

#[tokio::test]
async fn worker_downloads_mp4_and_registers_library() {
    let _guard = lock_worker_tests().await;
    let dir = tempdir().unwrap();
    let data_dir = dir.path();
    std::fs::create_dir_all(data_dir.join("media")).unwrap();

    let store = TaskStore::open(&data_dir.join("tasks.db")).unwrap();
    let now = 1i64;
    let task_id = Uuid::new_v4().to_string();
    store
        .upsert(&DownloadTask {
            id: task_id.clone(),
            parent_id: None,
            season: None,
            title: "sample".into(),
            source_url: String::new(),
            quality_label: None,
            status: TaskStatus::Queued,
            progress_bytes: 0,
            total_bytes: None,
            error_message: None,
            output_path: None,
            library_item_id: None,
            episode_index: None,
            created_at_ms: now,
            updated_at_ms: now,
            cookie_header: None,
            referer: None,
            resolved_media_url: None,
            poster_url: None,
        })
        .unwrap();

    let (addr, _guard) = fixture_server::serve_dir(fixture_server::fixtures_dir()).await;
    let url = format!("http://{addr}/sample.mp4");
    store
        .upsert(&DownloadTask {
            id: task_id.clone(),
            parent_id: None,
            season: None,
            title: "sample".into(),
            source_url: url,
            quality_label: None,
            status: TaskStatus::Queued,
            progress_bytes: 0,
            total_bytes: None,
            error_message: None,
            output_path: None,
            library_item_id: None,
            episode_index: None,
            created_at_ms: now,
            updated_at_ms: now,
            cookie_header: None,
            referer: None,
            resolved_media_url: None,
            poster_url: None,
        })
        .unwrap();

    let (cmd_tx, cmd_rx) = mpsc::channel();
    let config = WorkerConfig {
        data_dir: data_dir.to_path_buf(),
        media_dir: data_dir.join("media"),
        max_concurrency: 1,
        user_agent: None,
        default_quality_label: Some("highest".into()),
        ffmpeg: Arc::new(BundledFfmpegLocator::default()),
        task_event_tx: None,
    };

    let worker = std::thread::spawn(move || {
        let rt = tokio::runtime::Runtime::new().unwrap();
        rt.block_on(run_worker(config, cmd_rx));
    });

    let deadline = tokio::time::Instant::now() + Duration::from_secs(30);
    loop {
        let task = store.get(&task_id).unwrap();
        if task.status == TaskStatus::Completed {
            break;
        }
        if task.status == TaskStatus::Failed {
            panic!("task failed: {:?}", task.error_message);
        }
        if tokio::time::Instant::now() > deadline {
            panic!("timeout waiting for completion");
        }
        tokio::time::sleep(Duration::from_millis(50)).await;
    }

    let (stop_tx, stop_rx) = mpsc::channel();
    cmd_tx.send(DownloadCommand::Stop { ack: stop_tx }).unwrap();
    let _ = stop_rx.recv();
    worker.join().unwrap();

    let task = store.get(&task_id).unwrap();
    assert_eq!(task.status, TaskStatus::Completed);
    assert!(task.output_path.is_some());
    assert!(task.library_item_id.is_some());

    let library = LibraryStore::open(&data_dir.join("library.db")).unwrap();
    let items = library.list_items().unwrap();
    assert_eq!(items.len(), 1);
    assert_eq!(items[0].title, "sample");
}

#[tokio::test]
async fn worker_downloads_hls_and_registers_library() {
    let _guard = lock_worker_tests().await;
    let dir = tempdir().unwrap();
    let data_dir = dir.path();
    std::fs::create_dir_all(data_dir.join("media")).unwrap();

    let store = TaskStore::open(&data_dir.join("tasks.db")).unwrap();
    let now = 1i64;
    let task_id = Uuid::new_v4().to_string();
    let (addr, _guard) = fixture_server::serve_dir(fixtures_hls_dir()).await;
    let url = format!("http://{addr}/media.m3u8");

    store
        .upsert(&DownloadTask {
            id: task_id.clone(),
            parent_id: None,
            season: None,
            title: "hls-plain".into(),
            source_url: url,
            quality_label: None,
            status: TaskStatus::Queued,
            progress_bytes: 0,
            total_bytes: None,
            error_message: None,
            output_path: None,
            library_item_id: None,
            episode_index: None,
            created_at_ms: now,
            updated_at_ms: now,
            cookie_header: None,
            referer: None,
            resolved_media_url: None,
            poster_url: None,
        })
        .unwrap();

    let (cmd_tx, worker) = spawn_worker(data_dir);
    wait_for_task_status(
        &store,
        &task_id,
        TaskStatus::Completed,
        Duration::from_secs(60),
    )
    .await;
    stop_worker(&cmd_tx, worker);

    let task = store.get(&task_id).unwrap();
    assert!(task.output_path.is_some());
    assert!(task.library_item_id.is_some());

    let library = LibraryStore::open(&data_dir.join("library.db")).unwrap();
    assert_eq!(library.list_items().unwrap().len(), 1);
}

#[tokio::test]
async fn worker_cancel_cleans_temp_dir() {
    let _guard = lock_worker_tests().await;
    let dir = tempdir().unwrap();
    let data_dir = dir.path();
    let fixture_dir = data_dir.join("fixtures");
    std::fs::create_dir_all(&fixture_dir).unwrap();
    std::fs::write(fixture_dir.join("large.mp4"), large_mp4_fixture_bytes()).unwrap();
    std::fs::create_dir_all(data_dir.join("media")).unwrap();

    let store = TaskStore::open(&data_dir.join("tasks.db")).unwrap();
    let now = 1i64;
    let task_id = Uuid::new_v4().to_string();
    let (addr, _guard) = serve_throttled_fixture(fixture_dir).await;
    let url = format!("http://{addr}/large.mp4");

    store
        .upsert(&DownloadTask {
            id: task_id.clone(),
            parent_id: None,
            season: None,
            title: "large".into(),
            source_url: url,
            quality_label: None,
            status: TaskStatus::Queued,
            progress_bytes: 0,
            total_bytes: None,
            error_message: None,
            output_path: None,
            library_item_id: None,
            episode_index: None,
            created_at_ms: now,
            updated_at_ms: now,
            cookie_header: None,
            referer: None,
            resolved_media_url: None,
            poster_url: None,
        })
        .unwrap();

    let (cmd_tx, worker) = spawn_worker(data_dir);
    if wait_until_running_or_progress(&store, &task_id, Duration::from_secs(5)).await {
        cmd_tx
            .send(DownloadCommand::Cancel {
                task_id: task_id.clone(),
            })
            .unwrap();
        wait_for_task_status(
            &store,
            &task_id,
            TaskStatus::Cancelled,
            Duration::from_secs(10),
        )
        .await;
    } else {
        panic!("download finished before cancel could be tested");
    }
    stop_worker(&cmd_tx, worker);

    let temp = data_dir.join("media").join(".dl").join(&task_id);
    assert!(!temp.exists(), "cancelled task should remove temp dir");
}

#[tokio::test]
async fn worker_pause_preserves_temp_dir() {
    let _guard = lock_worker_tests().await;
    let dir = tempdir().unwrap();
    let data_dir = dir.path();
    let fixture_dir = data_dir.join("fixtures");
    std::fs::create_dir_all(&fixture_dir).unwrap();
    std::fs::write(fixture_dir.join("large.mp4"), large_mp4_fixture_bytes()).unwrap();
    std::fs::create_dir_all(data_dir.join("media")).unwrap();

    let store = TaskStore::open(&data_dir.join("tasks.db")).unwrap();
    let now = 1i64;
    let task_id = Uuid::new_v4().to_string();
    let (addr, _guard) =
        fixture_server::serve_dir_throttled(fixture_dir, 512, Duration::from_millis(50)).await;
    let url = format!("http://{addr}/large.mp4");

    store
        .upsert(&DownloadTask {
            id: task_id.clone(),
            parent_id: None,
            season: None,
            title: "large".into(),
            source_url: url,
            quality_label: None,
            status: TaskStatus::Queued,
            progress_bytes: 0,
            total_bytes: None,
            error_message: None,
            output_path: None,
            library_item_id: None,
            episode_index: None,
            created_at_ms: now,
            updated_at_ms: now,
            cookie_header: None,
            referer: None,
            resolved_media_url: None,
            poster_url: None,
        })
        .unwrap();

    let (cmd_tx, worker) = spawn_worker(data_dir);
    let part_path = data_dir
        .join("media")
        .join(".dl")
        .join(&task_id)
        .join("large.mp4.part");
    if wait_for_part_progress(&store, &task_id, &part_path, 4_096, Duration::from_secs(30)).await {
        cmd_tx
            .send(DownloadCommand::Pause {
                task_id: task_id.clone(),
            })
            .unwrap();
        wait_for_task_status(
            &store,
            &task_id,
            TaskStatus::Paused,
            Duration::from_secs(10),
        )
        .await;

        let temp = data_dir.join("media").join(".dl").join(&task_id);
        let has_checkpoint = matches!(store.load_checkpoint(&task_id), Ok(Some(_)));
        assert!(
            temp.exists() || has_checkpoint,
            "paused task should keep temp dir or checkpoint for resume"
        );
    } else {
        panic!("download finished before pause could be tested");
    }
    stop_worker(&cmd_tx, worker);

    let task = store.get(&task_id).unwrap();
    assert_eq!(task.status, TaskStatus::Paused);
}

async fn wait_for_task_failed(store: &TaskStore, task_id: &str, timeout: Duration) {
    let deadline = tokio::time::Instant::now() + timeout;
    loop {
        let task = store.get(task_id).unwrap();
        if task.status == TaskStatus::Failed {
            return;
        }
        if task.status == TaskStatus::Completed {
            panic!("task completed unexpectedly");
        }
        if tokio::time::Instant::now() > deadline {
            panic!("timeout waiting for failed, got {:?}", task.status);
        }
        tokio::time::sleep(Duration::from_millis(50)).await;
    }
}

#[tokio::test]
async fn worker_hls_failure_preserves_checkpoint_for_retry() {
    let _guard = lock_worker_tests().await;
    let dir = tempdir().unwrap();
    let data_dir = dir.path();
    std::fs::create_dir_all(data_dir.join("media")).unwrap();

    let hls_fixture = data_dir.join("fixtures/hls");
    build_multi_segment_hls_fixture(&hls_fixture, 3);

    let store = TaskStore::open(&data_dir.join("tasks.db")).unwrap();
    let now = 1i64;
    let task_id = Uuid::new_v4().to_string();
    let (addr, _guard) =
        fixture_server::serve_dir_fail_path(hls_fixture.clone(), "segments/seg1.ts").await;
    let url = format!("http://{addr}/many.m3u8");

    store
        .upsert(&DownloadTask {
            id: task_id.clone(),
            parent_id: None,
            season: None,
            title: "hls-retry".into(),
            source_url: url,
            quality_label: None,
            status: TaskStatus::Queued,
            progress_bytes: 0,
            total_bytes: None,
            error_message: None,
            output_path: None,
            library_item_id: None,
            episode_index: None,
            created_at_ms: now,
            updated_at_ms: now,
            cookie_header: None,
            referer: None,
            resolved_media_url: None,
            poster_url: None,
        })
        .unwrap();

    let (cmd_tx, worker) = spawn_worker(data_dir);
    wait_for_task_failed(&store, &task_id, Duration::from_secs(30)).await;

    let failed = store.get(&task_id).unwrap();
    assert!(
        failed.progress_bytes > 0,
        "should have partial segment progress"
    );
    let checkpoint = store.load_checkpoint(&task_id).unwrap();
    assert!(
        checkpoint.is_some(),
        "failed HLS download should persist checkpoint for retry"
    );
    let temp = data_dir.join("media").join(".dl").join(&task_id);
    assert!(
        temp.join("seg0000.ts").is_file(),
        "failed HLS download should keep downloaded segments on disk"
    );

    stop_worker(&cmd_tx, worker);
}
