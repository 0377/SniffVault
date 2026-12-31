use crate::error::EngineError;
use crate::library::schema::LIBRARY_SCHEMA;
use crate::tasks::schema::DB_PRAGMAS;
use crate::types::{LibraryEpisode, LibraryItem, LibraryItemKind};
use rusqlite::{params, Connection, OptionalExtension};
use std::path::Path;

pub(crate) struct LibraryStore {
    conn: Connection,
}

impl LibraryStore {
    pub fn open(db_path: &Path) -> Result<Self, EngineError> {
        if let Some(parent) = db_path.parent() {
            std::fs::create_dir_all(parent)?;
        }
        let conn = Connection::open(db_path)?;
        conn.execute_batch(DB_PRAGMAS)?;
        conn.execute_batch(LIBRARY_SCHEMA)?;
        let store = Self { conn };
        store.ensure_series_keys()?;
        Ok(store)
    }

    pub(crate) fn begin_write(&self) -> Result<rusqlite::Transaction<'_>, EngineError> {
        Ok(rusqlite::Transaction::new_unchecked(
            &self.conn,
            rusqlite::TransactionBehavior::Immediate,
        )?)
    }

    fn ensure_series_keys(&self) -> Result<(), EngineError> {
        let index_count: i64 = self.conn.query_row(
            "SELECT count(*) FROM sqlite_master
             WHERE type='index' AND name IN ('series_season','series_no_season')",
            [],
            |r| r.get(0),
        )?;
        if index_count == 2 {
            return Ok(());
        }
        let tx = self.begin_write()?;
        // Preserve every historical shell and its episode IDs, including conflicting indices.
        let mut stmt = tx.prepare(
            "SELECT id,title,season FROM (
                SELECT id,title,season,
                       row_number() OVER (PARTITION BY title,season ORDER BY created_at_ms,id) AS ordinal
                FROM library_items WHERE kind='series'
            ) WHERE ordinal>1 ORDER BY title,season,ordinal")?;
        let duplicates = stmt
            .query_map([], |r| {
                Ok((
                    r.get::<_, String>(0)?,
                    r.get::<_, String>(1)?,
                    r.get::<_, Option<u32>>(2)?,
                ))
            })?
            .collect::<Result<Vec<_>, _>>()?;
        drop(stmt);
        for (id, title, season) in duplicates {
            for n in 2.. {
                let copy = format!("{title}（副本 {n}）");
                if self.find_series_by_title_season(&copy, season)?.is_none() {
                    self.update_item_title(&id, &copy)?;
                    break;
                }
            }
        }
        tx.execute_batch(super::schema::SERIES_KEYS)?;
        tx.commit()?;
        Ok(())
    }

    fn kind_to_str(k: &LibraryItemKind) -> &'static str {
        match k {
            LibraryItemKind::Single => "single",
            LibraryItemKind::Series => "series",
        }
    }

    fn kind_from_str(s: &str) -> Result<LibraryItemKind, EngineError> {
        match s {
            "single" => Ok(LibraryItemKind::Single),
            "series" => Ok(LibraryItemKind::Series),
            other => Err(EngineError::InvalidArg(format!("unknown kind: {other}"))),
        }
    }

    pub fn upsert_item(&self, item: &LibraryItem) -> Result<(), EngineError> {
        self.conn.execute(
            r#"INSERT INTO library_items (id, kind, title, season, poster_path, created_at_ms)
               VALUES (?1, ?2, ?3, ?4, ?5, ?6)
               ON CONFLICT(id) DO UPDATE SET
                 kind=excluded.kind,
                 title=excluded.title,
                 season=excluded.season,
                 poster_path=excluded.poster_path"#,
            params![
                item.id,
                Self::kind_to_str(&item.kind),
                item.title,
                item.season.map(|s| s as i64),
                item.poster_path,
                item.created_at_ms,
            ],
        )?;
        Ok(())
    }

    pub fn upsert_episode(&self, ep: &LibraryEpisode) -> Result<(), EngineError> {
        self.conn.execute(
            r#"INSERT INTO library_episodes
               (id, item_id, idx, title, file_path, duration_ms, position_ms, source_url)
               VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8)
               ON CONFLICT(item_id, idx) DO UPDATE SET
                 title=excluded.title,
                 file_path=excluded.file_path,
                 duration_ms=COALESCE(excluded.duration_ms, library_episodes.duration_ms),
                 source_url=excluded.source_url"#,
            params![
                ep.id,
                ep.item_id,
                ep.index as i64,
                ep.title,
                ep.file_path,
                ep.duration_ms,
                ep.position_ms,
                ep.source_url,
            ],
        )?;
        Ok(())
    }

    pub fn get_item(&self, id: &str) -> Result<LibraryItem, EngineError> {
        self.conn
            .query_row(
                "SELECT id, kind, title, season, poster_path, created_at_ms FROM library_items WHERE id=?1",
                params![id],
                |row| {
                    Ok(LibraryItem {
                        id: row.get(0)?,
                        kind: Self::kind_from_str(&row.get::<_, String>(1)?)
                    .map_err(|e| rusqlite::Error::FromSqlConversionFailure(
                        1,
                        rusqlite::types::Type::Text,
                        Box::new(std::io::Error::new(std::io::ErrorKind::InvalidData, e.to_string())),
                    ))?,
                        title: row.get(2)?,
                        season: row.get::<_, Option<i64>>(3)?.map(|v| v as u32),
                        poster_path: row.get(4)?,
                        created_at_ms: row.get(5)?,
                    })
                },
            )
            .map_err(|e| match e {
                rusqlite::Error::QueryReturnedNoRows => {
                    EngineError::NotFound(format!("library item {id}"))
                }
                other => EngineError::Db(other),
            })
    }

    pub fn list_items(&self) -> Result<Vec<LibraryItem>, EngineError> {
        let mut stmt = self.conn.prepare(
            "SELECT id, kind, title, season, poster_path, created_at_ms FROM library_items ORDER BY created_at_ms DESC",
        )?;
        let rows = stmt.query_map([], |row| {
            Ok(LibraryItem {
                id: row.get(0)?,
                kind: match row.get::<_, String>(1)?.as_str() {
                    "single" => LibraryItemKind::Single,
                    "series" => LibraryItemKind::Series,
                    other => {
                        return Err(rusqlite::Error::FromSqlConversionFailure(
                            1,
                            rusqlite::types::Type::Text,
                            Box::new(std::io::Error::new(
                                std::io::ErrorKind::InvalidData,
                                format!("unknown kind: {other}"),
                            )),
                        ));
                    }
                },
                title: row.get(2)?,
                season: row.get::<_, Option<i64>>(3)?.map(|v| v as u32),
                poster_path: row.get(4)?,
                created_at_ms: row.get(5)?,
            })
        })?;
        let mut out = Vec::new();
        for r in rows {
            out.push(r?);
        }
        Ok(out)
    }

    pub fn list_episodes(&self, item_id: &str) -> Result<Vec<LibraryEpisode>, EngineError> {
        let mut stmt = self.conn.prepare(
            r#"SELECT id, item_id, idx, title, file_path, duration_ms, position_ms, source_url
               FROM library_episodes WHERE item_id=?1 ORDER BY idx ASC"#,
        )?;
        let rows = stmt.query_map(params![item_id], |row| {
            Ok(LibraryEpisode {
                id: row.get(0)?,
                item_id: row.get(1)?,
                index: row.get::<_, i64>(2)? as u32,
                title: row.get(3)?,
                file_path: row.get(4)?,
                duration_ms: row.get(5)?,
                position_ms: row.get(6)?,
                source_url: row.get(7)?,
            })
        })?;
        let mut out = Vec::new();
        for r in rows {
            out.push(r?);
        }
        Ok(out)
    }

    pub fn snapshot(&self) -> Result<crate::LibrarySnapshot, EngineError> {
        let tx = self.conn.unchecked_transaction()?;
        let items = self.list_items()?;
        let episodes = {
            let mut stmt = tx.prepare(
                "SELECT id,item_id,idx,title,file_path,duration_ms,position_ms,COALESCE(watched_at_ms,0)
                 FROM library_episodes LEFT JOIN episode_watch ON id=episode_id
                 ORDER BY item_id,idx",
            )?;
            let rows = stmt.query_map([], |row| {
                Ok((
                    LibraryEpisode {
                        id: row.get(0)?,
                        item_id: row.get(1)?,
                        index: row.get(2)?,
                        title: row.get(3)?,
                        file_path: row.get(4)?,
                        duration_ms: row.get(5)?,
                        position_ms: row.get(6)?,
                        source_url: None,
                    },
                    row.get(7)?,
                ))
            })?;
            rows.collect::<Result<Vec<_>, _>>()?
        };
        tx.commit()?;
        Ok(crate::LibrarySnapshot { items, episodes })
    }

    pub fn record_playback(
        &self,
        id: &str,
        position: i64,
        duration: Option<i64>,
        now: i64,
    ) -> Result<(), EngineError> {
        let tx = self.begin_write()?;
        self.set_position(id, position)?;
        if let Some(ms) = duration.filter(|v| *v > 0) {
            tx.execute(
                "UPDATE library_episodes SET duration_ms=?1 WHERE id=?2",
                params![ms, id],
            )?;
        }
        tx.execute(
            "INSERT INTO episode_watch (episode_id,watched_at_ms) VALUES (?1,?2)
            ON CONFLICT(episode_id) DO UPDATE SET watched_at_ms=excluded.watched_at_ms",
            params![id, now],
        )?;
        tx.commit()?;
        Ok(())
    }

    pub fn set_position(&self, episode_id: &str, position_ms: i64) -> Result<(), EngineError> {
        let n = self.conn.execute(
            "UPDATE library_episodes SET position_ms=?1 WHERE id=?2",
            params![position_ms, episode_id],
        )?;
        if n == 0 {
            return Err(EngineError::NotFound(format!("episode {episode_id}")));
        }
        Ok(())
    }

    pub fn update_item_title(&self, item_id: &str, title: &str) -> Result<(), EngineError> {
        let n = self.conn.execute(
            "UPDATE library_items SET title=?1 WHERE id=?2",
            params![title, item_id],
        )?;
        if n == 0 {
            return Err(EngineError::NotFound(format!("item {item_id}")));
        }
        Ok(())
    }

    pub fn update_item_poster_path(
        &self,
        item_id: &str,
        poster_path: &str,
    ) -> Result<(), EngineError> {
        let n = self.conn.execute(
            "UPDATE library_items SET poster_path=?1 WHERE id=?2",
            params![poster_path, item_id],
        )?;
        if n == 0 {
            return Err(EngineError::NotFound(format!("item {item_id}")));
        }
        Ok(())
    }

    pub fn update_episode_title(&self, episode_id: &str, title: &str) -> Result<(), EngineError> {
        let n = self.conn.execute(
            "UPDATE library_episodes SET title=?1 WHERE id=?2",
            params![title, episode_id],
        )?;
        if n == 0 {
            return Err(EngineError::NotFound(format!("episode {episode_id}")));
        }
        Ok(())
    }

    pub fn rename_library_item_titles(
        &self,
        item_id: &str,
        title: &str,
        single_episode_id: Option<&str>,
    ) -> Result<(), EngineError> {
        let tx = self.conn.unchecked_transaction()?;
        let n = tx.execute(
            "UPDATE library_items SET title=?1 WHERE id=?2",
            params![title, item_id],
        )?;
        if n == 0 {
            return Err(EngineError::NotFound(format!("item {item_id}")));
        }
        if let Some(episode_id) = single_episode_id {
            let n = tx.execute(
                "UPDATE library_episodes SET title=?1 WHERE id=?2",
                params![title, episode_id],
            )?;
            if n == 0 {
                return Err(EngineError::NotFound(format!("episode {episode_id}")));
            }
        }
        tx.commit()?;
        Ok(())
    }

    pub fn find_series_by_title_season(
        &self,
        title: &str,
        season: Option<u32>,
    ) -> Result<Option<LibraryItem>, EngineError> {
        let season_i = season.map(|s| s as i64);
        let row = self
            .conn
            .query_row(
                r#"SELECT id, kind, title, season, poster_path, created_at_ms FROM library_items
                   WHERE kind='series' AND title=?1 AND (
                     (season IS NULL AND ?2 IS NULL) OR season=?2
                   )
                   LIMIT 1"#,
                params![title, season_i],
                |row| {
                    Ok(LibraryItem {
                        id: row.get(0)?,
                        kind: LibraryItemKind::Series,
                        title: row.get(2)?,
                        season: row.get::<_, Option<i64>>(3)?.map(|v| v as u32),
                        poster_path: row.get(4)?,
                        created_at_ms: row.get(5)?,
                    })
                },
            )
            .optional()?;
        Ok(row)
    }

    pub fn get_episode(&self, id: &str) -> Result<Option<LibraryEpisode>, EngineError> {
        let row = self
            .conn
            .query_row(
                r#"SELECT id, item_id, idx, title, file_path, duration_ms, position_ms, source_url
                   FROM library_episodes WHERE id=?1"#,
                params![id],
                |row| {
                    Ok(LibraryEpisode {
                        id: row.get(0)?,
                        item_id: row.get(1)?,
                        index: row.get::<_, i64>(2)? as u32,
                        title: row.get(3)?,
                        file_path: row.get(4)?,
                        duration_ms: row.get(5)?,
                        position_ms: row.get(6)?,
                        source_url: row.get(7)?,
                    })
                },
            )
            .optional()?;
        Ok(row)
    }

    pub fn get_episode_by_item_index(
        &self,
        item_id: &str,
        index: u32,
    ) -> Result<Option<LibraryEpisode>, EngineError> {
        let row = self
            .conn
            .query_row(
                r#"SELECT id, item_id, idx, title, file_path, duration_ms, position_ms, source_url
                   FROM library_episodes WHERE item_id=?1 AND idx=?2"#,
                params![item_id, index as i64],
                |row| {
                    Ok(LibraryEpisode {
                        id: row.get(0)?,
                        item_id: row.get(1)?,
                        index: row.get::<_, i64>(2)? as u32,
                        title: row.get(3)?,
                        file_path: row.get(4)?,
                        duration_ms: row.get(5)?,
                        position_ms: row.get(6)?,
                        source_url: row.get(7)?,
                    })
                },
            )
            .optional()?;
        Ok(row)
    }

    pub fn count_episodes(&self, item_id: &str) -> Result<u32, EngineError> {
        let count: i64 = self.conn.query_row(
            "SELECT COUNT(*) FROM library_episodes WHERE item_id=?1",
            params![item_id],
            |row| row.get(0),
        )?;
        Ok(count as u32)
    }

    pub fn remove_episode(&self, episode_id: &str) -> Result<(), EngineError> {
        let n = self.conn.execute(
            "DELETE FROM library_episodes WHERE id=?1",
            params![episode_id],
        )?;
        if n == 0 {
            return Err(EngineError::NotFound(format!("episode {episode_id}")));
        }
        Ok(())
    }

    pub(crate) fn remove_item_in_tx(
        &self,
        tx: &rusqlite::Transaction,
        item_id: &str,
    ) -> Result<(), EngineError> {
        let n = tx.execute("DELETE FROM library_items WHERE id=?1", params![item_id])?;
        if n == 0 {
            return Err(EngineError::NotFound(format!("library item {item_id}")));
        }
        Ok(())
    }

    #[cfg(test)]
    pub fn remove_item(&self, id: &str) -> Result<(), EngineError> {
        self.conn
            .execute("DELETE FROM library_items WHERE id=?1", params![id])?;
        Ok(())
    }

    pub(crate) fn migrate_poster_path_in_tx(
        tx: &rusqlite::Transaction,
        source_item_id: &str,
        target_item_id: &str,
    ) -> Result<(), EngineError> {
        let source_poster: Option<String> = tx
            .query_row(
                "SELECT poster_path FROM library_items WHERE id=?1",
                params![source_item_id],
                |row| row.get(0),
            )
            .optional()?
            .flatten();
        if source_poster.is_none() {
            return Ok(());
        }
        let target_poster: Option<String> = tx
            .query_row(
                "SELECT poster_path FROM library_items WHERE id=?1",
                params![target_item_id],
                |row| row.get(0),
            )
            .optional()?
            .flatten();
        if target_poster.is_some() {
            return Ok(());
        }
        tx.execute(
            "UPDATE library_items SET poster_path=?1 WHERE id=?2",
            params![source_poster, target_item_id],
        )?;
        Ok(())
    }

    pub(crate) fn apply_merge_in_tx(
        tx: &rusqlite::Transaction<'_>,
        migrate: &[(String, String)],
        orphan_episode_ids: &[String],
        source_item_id: &str,
        target_item_id: &str,
    ) -> Result<(), EngineError> {
        for (episode_id, new_item_id) in migrate {
            let n = tx.execute(
                "UPDATE library_episodes SET item_id=?1 WHERE id=?2",
                params![new_item_id, episode_id],
            )?;
            if n == 0 {
                return Err(EngineError::NotFound(format!("episode {episode_id}")));
            }
        }
        for episode_id in orphan_episode_ids {
            let n = tx.execute(
                "DELETE FROM library_episodes WHERE id=?1",
                params![episode_id],
            )?;
            if n == 0 {
                return Err(EngineError::NotFound(format!("episode {episode_id}")));
            }
        }
        Self::migrate_poster_path_in_tx(tx, source_item_id, target_item_id)?;
        let n = tx.execute(
            "DELETE FROM library_items WHERE id=?1",
            params![source_item_id],
        )?;
        if n == 0 {
            return Err(EngineError::NotFound(format!("item {source_item_id}")));
        }
        Ok(())
    }
}
