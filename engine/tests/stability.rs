use rusqlite::Connection;
use tempfile::tempdir;
use video_sniffing_engine::{DownloadAuth, Engine};

#[test]
fn registration_failure_rolls_back_after_reopen() {
    let dir = tempdir().unwrap();
    let mut e = Engine::open(dir.path()).unwrap();
    let p = e.media_dir().join("v.mp4");
    std::fs::write(&p, b"x").unwrap();
    let db = Connection::open(dir.path().join("library.db")).unwrap();
    db.execute_batch("CREATE TRIGGER fail BEFORE INSERT ON library_episodes BEGIN SELECT RAISE(ABORT,'test'); END;").unwrap();
    assert!(e
        .register_completed_single("a", p.to_str().unwrap(), None, None)
        .is_err());
    assert!(e
        .register_completed_episode("b", None, 1, "ep", p.to_str().unwrap(), None, None)
        .is_err());
    drop(e);
    assert!(Engine::open(dir.path())
        .unwrap()
        .list_library()
        .unwrap()
        .is_empty());
}

#[test]
fn no_season_dedupe_preserves_progress_and_rejects_rename_collision() {
    let dir = tempdir().unwrap();
    let mut e = Engine::open(dir.path()).unwrap();
    let p = e.media_dir().join("v.mp4");
    std::fs::write(&p, b"x").unwrap();
    let (i, ep) = e
        .register_completed_episode("a", None, 1, "ep", p.to_str().unwrap(), None, None)
        .unwrap();
    e.set_episode_position(&ep.id, 999).unwrap();
    drop(e);
    let mut e = Engine::open(dir.path()).unwrap();
    let (j, x) = e
        .register_completed_episode("a", None, 1, "ep2", p.to_str().unwrap(), None, None)
        .unwrap();
    assert_eq!((i.id, ep.id, 999), (j.id, x.id, x.position_ms));
    let (k, _) = e
        .register_completed_episode("b", None, 1, "ep", p.to_str().unwrap(), None, None)
        .unwrap();
    assert!(e.rename_library_item(&k.id, "a").is_err());
}

#[test]
fn legacy_duplicates_migrate_without_losing_episodes() {
    let dir = tempdir().unwrap();
    let db = Connection::open(dir.path().join("library.db")).unwrap();
    db.execute_batch(
        r#"
CREATE TABLE IF NOT EXISTS library_items (
  id TEXT PRIMARY KEY NOT NULL,
  kind TEXT NOT NULL,
  title TEXT NOT NULL,
  season INTEGER,
  poster_path TEXT,
  created_at_ms INTEGER NOT NULL
);

CREATE TABLE IF NOT EXISTS library_episodes (
  id TEXT PRIMARY KEY NOT NULL,
  item_id TEXT NOT NULL,
  idx INTEGER NOT NULL,
  title TEXT NOT NULL,
  file_path TEXT NOT NULL,
  duration_ms INTEGER,
  position_ms INTEGER NOT NULL DEFAULT 0,
  source_url TEXT,
  FOREIGN KEY(item_id) REFERENCES library_items(id) ON DELETE CASCADE,
  UNIQUE(item_id, idx)
);

CREATE INDEX IF NOT EXISTS idx_episodes_item ON library_episodes(item_id);
CREATE INDEX IF NOT EXISTS idx_items_title_season ON library_items(title, season);
"#,
    )
    .unwrap();
    db.execute_batch("INSERT INTO library_items VALUES ('1','series','A',NULL,NULL,1), ('2','series','A',NULL,NULL,2),('3','series','A（副本 2）',NULL,NULL,3),('4','series','A',1,NULL,4),('5','series','A',1,NULL,5);
 INSERT INTO library_episodes VALUES ('ep','2',1,'x','old',100,56,NULL);").unwrap();
    db.execute_batch("CREATE TRIGGER block_migration BEFORE UPDATE ON library_items WHEN OLD.id='5' BEGIN SELECT RAISE(ABORT,'blocked'); END;").unwrap();
    assert!(Engine::open(dir.path()).is_err());
    assert_eq!(
        db.query_row("SELECT title FROM library_items WHERE id='2'", [], |r| {
            r.get::<_, String>(0)
        })
        .unwrap(),
        "A"
    );
    db.execute_batch("DROP TRIGGER block_migration").unwrap();
    for _ in 0..2 {
        let e = Engine::open(dir.path()).unwrap();
        let items = e.list_library().unwrap();
        assert_eq!(items.len(), 5);
        assert_eq!(
            items.iter().find(|i| i.id == "2").unwrap().title,
            "A（副本 3）"
        );
        assert_eq!(e.list_episodes("2").unwrap()[0].position_ms, 56);
    }
    for season in ["NULL", "1"] {
        assert!(db
            .execute(
                &format!("INSERT INTO library_items VALUES ('other','series','A',{season},NULL,6)"),
                []
            )
            .is_err());
    }
}

#[test]
fn shared_files_survive_until_last_reference() {
    let dir = tempdir().unwrap();
    let mut e = Engine::open(dir.path()).unwrap();
    let p = e.media_dir().join("v.mp4");
    std::fs::write(&p, b"x").unwrap();
    let (a, _) = e
        .register_completed_single("a", p.to_str().unwrap(), None, None)
        .unwrap();
    let (b, ep) = e
        .register_completed_episode("b", None, 1, "ep", p.to_str().unwrap(), None, None)
        .unwrap();
    e.register_completed_episode("b", None, 2, "ep", p.to_str().unwrap(), None, None)
        .unwrap();
    e.remove_library_item(&a.id, true).unwrap();
    assert!(p.exists());
    e.remove_episode(&ep.id, true).unwrap();
    assert!(p.exists());
    e.remove_library_item(&b.id, true).unwrap();
    assert!(!p.exists());
}

#[test]
fn reject_drive_relative_on_read_and_write() {
    let dir = tempdir().unwrap();
    let mut e = Engine::open(dir.path()).unwrap();
    let mut s = e.settings();
    s.media_dir = "C:".into();
    assert!(e.save_settings(s.clone()).is_err());
    drop(e);
    std::fs::write(
        dir.path().join("settings.json"),
        serde_json::to_vec(&s).unwrap(),
    )
    .unwrap();
    assert!(Engine::open(dir.path()).is_err());
}

#[cfg(unix)]
#[test]
fn reject_symlink_media_root() {
    let dir = tempdir().unwrap();
    let outside = tempdir().unwrap();
    std::os::unix::fs::symlink(outside.path(), dir.path().join("media")).unwrap();
    assert!(Engine::open(dir.path()).is_err());
}

#[test]
fn retry_auth_scoped_to_origin() {
    for (url, retain) in [
        ("https://EXAMPLE.com:443/new", true),
        ("http://example.com/new", false),
        ("https://example.com:444/new", false),
        ("https://other.example/new", false),
    ] {
        let dir = tempdir().unwrap();
        let mut e = Engine::open(dir.path()).unwrap();
        let auth = DownloadAuth {
            cookies: Some("session=private".into()),
            referer: Some("https://example.com/secret".into()),
        };
        let id = e
            .enqueue_single("x", "https://example.com/old", None, Some(&auth), None)
            .unwrap();
        Connection::open(dir.path().join("tasks.db"))
            .unwrap()
            .execute("UPDATE download_tasks SET status='failed'", [])
            .unwrap();
        e.retry_task(&id, Some(url)).unwrap();
        drop(e);
        let t = Engine::open(dir.path())
            .unwrap()
            .list_tasks()
            .unwrap()
            .pop()
            .unwrap();
        assert_eq!(t.cookie_header.is_some(), retain);
        assert_eq!(t.referer.is_some(), retain);
    }
}

#[test]
fn parent_failure_rolls_back_retry() {
    let dir = tempdir().unwrap();
    let mut e = Engine::open(dir.path()).unwrap();
    let (_, ids) = e
        .enqueue_episodes(
            "x",
            None,
            &[(1, "ep".into(), "https://old.example/x".into())],
            None,
            None,
            None,
        )
        .unwrap();
    let db = Connection::open(dir.path().join("tasks.db")).unwrap();
    db.execute_batch("UPDATE download_tasks SET status='failed';
 CREATE TRIGGER fail_parent BEFORE UPDATE ON download_tasks WHEN OLD.parent_id IS NULL BEGIN SELECT RAISE(ABORT,'fail parent'); END;").unwrap();
    assert!(e
        .retry_task(&ids[0], Some("https://new.example/x"))
        .is_err());
    drop(e);
    let e = Engine::open(dir.path()).unwrap();
    let child = e
        .list_tasks()
        .unwrap()
        .into_iter()
        .find(|t| t.id == ids[0])
        .unwrap();
    assert_eq!(child.source_url, "https://old.example/x");
    assert_eq!(child.status, video_sniffing_engine::TaskStatus::Failed);
}

#[test]
fn failed_delete_keeps_file_and_record() {
    let dir = tempdir().unwrap();
    let mut e = Engine::open(dir.path()).unwrap();
    let p = e.media_dir().join("clip.mp4");
    std::fs::write(&p, b"clip").unwrap();
    let (item, _) = e
        .register_completed_single("clip", p.to_str().unwrap(), None, None)
        .unwrap();
    Connection::open(dir.path().join("library.db")).unwrap().execute_batch(
 "CREATE TRIGGER block BEFORE DELETE ON library_items BEGIN SELECT RAISE(ABORT,'blocked'); END;").unwrap();
    assert!(e.remove_library_item(&item.id, true).is_err());
    assert!(p.is_file());
    drop(e);
    assert_eq!(
        Engine::open(dir.path())
            .unwrap()
            .list_episodes(&item.id)
            .unwrap()
            .len(),
        1
    );
}

#[test]
fn merge_preserves_shared_target_file() {
    let dir = tempdir().unwrap();
    let mut e = Engine::open(dir.path()).unwrap();
    let p = e.media_dir().join("clip.mp4");
    std::fs::write(&p, b"clip").unwrap();
    let (target, ep) = e
        .register_completed_episode("A", None, 1, "target", p.to_str().unwrap(), None, None)
        .unwrap();
    let (source, _) = e
        .register_completed_episode(
            "A（副本 2）",
            None,
            1,
            "source",
            p.to_str().unwrap(),
            None,
            None,
        )
        .unwrap();
    e.merge_library_items(&source.id, &target.id, true).unwrap();
    assert!(p.exists());
    assert_eq!(e.list_episodes(&target.id).unwrap()[0].id, ep.id);
}
