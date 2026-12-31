#[path = "support/fixture_server.rs"]
mod fixture_server;
use std::time::Duration;
use video_sniffing_engine::{Engine, TaskStatus};
#[tokio::test(flavor = "multi_thread")]
async fn final_event_matches_db() {
    let data = tempfile::tempdir().unwrap();
    let mut e = Engine::open(data.path()).unwrap();
    let (addr, _guard) = fixture_server::serve_dir(fixture_server::fixtures_dir()).await;
    let url = format!("http://{addr}/sample.mp4");
    e.enqueue_single("clip", &url, None, None, None).unwrap();
    e.start_downloads().unwrap();
    let rx = e.take_task_event_receiver().unwrap();
    e.drain_downloads_for_test(Duration::from_secs(10)).unwrap();
    e.stop_downloads().unwrap();
    let statuses: Vec<_> = rx
        .try_iter()
        .filter_map(|v| v.task.map(|t| t.status))
        .collect();
    assert_eq!(e.list_tasks().unwrap()[0].status, TaskStatus::Completed);
    assert_eq!(e.list_library().unwrap().len(), 1);
    assert_eq!(statuses.last(), Some(&TaskStatus::Completed));
}

#[tokio::test(flavor = "multi_thread")]
async fn no_page_token_in_cast_metadata() {
    use video_sniffing_engine::{
        lan::sanitize_episode, resolve_url_for_ffi, ResolveOptions, ResolveOutcome,
    };
    let data = tempfile::tempdir().unwrap();
    let site = tempfile::tempdir().unwrap();
    std::fs::write(
        site.path().join("index.html"),
        r#"<title>Demo Series</title><a href="/one.mp4">第1集</a><a href="/two.mp4">第2集</a>"#,
    )
    .unwrap();
    std::fs::copy(
        fixture_server::fixtures_dir().join("sample.mp4"),
        site.path().join("one.mp4"),
    )
    .unwrap();
    let (addr, _guard) = fixture_server::serve_dir(site.path().to_owned()).await;
    let url = format!("http://{addr}/index.html?token=TEST_ONLY");
    let result = resolve_url_for_ffi(
        None,
        &url,
        ResolveOptions {
            cookies: None,
            referer: None,
            page_url: None,
        },
    )
    .await
    .unwrap();
    let ResolveOutcome::EpisodeList(series) = result.outcome else {
        panic!("expected episodes")
    };
    assert_eq!(series.title, "Demo Series");
    let ep = &series.episodes[0];
    let mut e = Engine::open(data.path()).unwrap();
    e.enqueue_episodes(
        &series.title,
        series.season,
        &[(ep.index, ep.title.clone(), ep.url.clone())],
        None,
        None,
        None,
    )
    .unwrap();
    e.start_downloads().unwrap();
    e.drain_downloads_for_test(Duration::from_secs(10)).unwrap();
    e.stop_downloads().unwrap();
    let item = &e.list_library().unwrap()[0];
    let episode = &e.list_episodes(&item.id).unwrap()[0];
    let metadata = serde_json::to_string(&sanitize_episode(item, episode)).unwrap();
    let mut legacy = item.clone();
    legacy.title = url.clone();
    let mut old_episode = episode.clone();
    old_episode.title = format!("episode {url}");
    let old_json = serde_json::to_string(&sanitize_episode(&legacy, &old_episode)).unwrap();
    assert!(!old_json.contains("TEST_ONLY"));
    assert!(!metadata.contains("TEST_ONLY"));
}

#[tokio::test(flavor = "multi_thread")]
async fn save_changes_running_worker_and_reports_failures() {
    let data = tempfile::tempdir().unwrap();
    let mut e = Engine::open(data.path()).unwrap();
    let (addr, _guard) = fixture_server::serve_dir(fixture_server::fixtures_dir()).await;
    e.start_downloads().unwrap();
    let rx = e.take_task_event_receiver().unwrap();
    let mut settings = e.settings();
    settings.media_dir = "updated".into();
    settings.max_concurrency = 1;
    e.save_settings(settings).unwrap();
    e.enqueue_single(
        "clip",
        &format!("http://{addr}/sample.mp4"),
        None,
        None,
        None,
    )
    .unwrap();
    let failed = e
        .enqueue_single(
            "missing",
            &format!("http://{addr}/absent.mp4"),
            None,
            None,
            None,
        )
        .unwrap();
    e.drain_downloads_for_test(Duration::from_secs(10)).unwrap();
    e.stop_downloads().unwrap();
    let items = e.list_library().unwrap();
    let eps = e.list_episodes(&items[0].id).unwrap();
    assert!(std::path::Path::new(&eps[0].file_path)
        .starts_with(data.path().join("updated").canonicalize().unwrap()));
    assert!(rx
        .try_iter()
        .filter_map(|v| v.task)
        .any(|t| t.id == failed && t.status == TaskStatus::Failed));
}
