use video_sniffing_engine::Engine;

#[test]
fn watch_time_and_duration_survive_restart_and_redownload() {
    let dir = tempfile::tempdir().unwrap();
    let mut engine = Engine::open(dir.path()).unwrap();
    let media = dir.path().join(&engine.settings().media_dir);
    std::fs::create_dir_all(&media).unwrap();
    let file = media.join("a.mp4");
    std::fs::write(&file, b"clip").unwrap();
    let register = |e: &mut Engine| {
        e.register_completed_episode(
            "show",
            None,
            3,
            "",
            file.to_str().unwrap(),
            Some("https://example.invalid/?token=secret"),
            None,
        )
        .unwrap()
        .1
    };
    let ep = register(&mut engine);
    engine.record_playback(&ep.id, 321, Some(4321)).unwrap();
    assert_eq!(register(&mut engine).id, ep.id);
    drop(engine);
    let engine = Engine::open(dir.path()).unwrap();
    let snapshot = engine.library_snapshot().unwrap();
    let (saved, time) = &snapshot.episodes[0];
    assert_eq!((saved.position_ms, saved.duration_ms), (321, Some(4321)));
    assert!(time > &0);
    assert!(saved.source_url.is_none());
    assert!(engine.record_playback("missing", 2, None).is_err());
}

#[path = "support/fixture_server.rs"]
mod fixture_server;

#[tokio::test(flavor = "multi_thread")]
async fn mp4_reports_byte_samples_before_completion() {
    use std::time::Duration;
    use video_sniffing_engine::TaskStatus;
    let dir = tempfile::tempdir().unwrap();
    let mut engine = Engine::open(dir.path()).unwrap();
    let (addr, _guard) = fixture_server::serve_dir(fixture_server::fixtures_dir()).await;
    engine
        .enqueue_single(
            "movie",
            &format!("http://{addr}/sample.mp4"),
            None,
            None,
            None,
        )
        .unwrap();
    engine.start_downloads().unwrap();
    let rx = engine.take_task_event_receiver().unwrap();
    engine
        .drain_downloads_for_test(Duration::from_secs(10))
        .unwrap();
    engine.stop_downloads().unwrap();
    assert!(rx
        .try_iter()
        .filter_map(|e| e.task)
        .any(|t| t.status == TaskStatus::Running
            && t.progress_bytes > 0
            && t.total_bytes.is_some()));
}

#[test]
fn legacy_progress_survives_upgrade_and_failed_watch_write() {
    let dir = tempfile::tempdir().unwrap();
    let mut engine = Engine::open(dir.path()).unwrap();
    let media = dir.path().join(&engine.settings().media_dir);
    std::fs::create_dir_all(&media).unwrap();
    let file = media.join("legacy.mp4");
    std::fs::write(&file, b"media").unwrap();
    let (item, ep) = engine
        .register_completed_episode("legacy", None, 2, "", file.to_str().unwrap(), None, None)
        .unwrap();
    engine.set_episode_position(&ep.id, 975).unwrap();
    drop(engine);

    // Recreate the pre-watch schema inside this isolated test database.
    let db = rusqlite::Connection::open(dir.path().join("library.db")).unwrap();
    db.execute_batch("DROP TABLE episode_watch").unwrap();
    let engine = Engine::open(dir.path()).unwrap();
    let old = engine.library_snapshot().unwrap();
    assert_eq!(old.episodes[0].0.position_ms, 975);
    assert_eq!(old.episodes[0].1, 0);
    engine.record_playback(&ep.id, 1000, Some(4000)).unwrap();
    let previous = engine.library_snapshot().unwrap().episodes[0].1;
    db.execute_batch(
        "CREATE TRIGGER reject_watch BEFORE UPDATE ON episode_watch
         BEGIN SELECT RAISE(ABORT, 'watch write failed'); END;",
    )
    .unwrap();
    assert!(engine.record_playback(&ep.id, 2000, Some(5000)).is_err());
    drop(engine);

    let mut engine = Engine::open(dir.path()).unwrap();
    let after = engine.library_snapshot().unwrap();
    let (saved, watched) = &after.episodes[0];
    assert_eq!(
        (saved.position_ms, saved.duration_ms, *watched),
        (1000, Some(4000), previous)
    );
    engine.remove_library_item(&item.id, false).unwrap();
    assert!(file.exists());
    let remaining: i64 = db
        .query_row("SELECT count(*) FROM episode_watch", [], |r| r.get(0))
        .unwrap();
    assert_eq!(remaining, 0);
}
