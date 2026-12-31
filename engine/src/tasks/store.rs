use crate::download::checkpoint::Checkpoint;
use crate::error::EngineError;
use crate::tasks::schema::{
    DB_PRAGMAS, TASK_MIGRATION_V2, TASK_MIGRATION_V3, TASK_MIGRATION_V4, TASK_MIGRATION_V5,
    TASK_SCHEMA, TASK_SCHEMA_VERSION,
};
use crate::types::{DownloadTask, TaskStatus};
use rusqlite::{params, Connection};
use std::path::Path;
use std::time::{SystemTime, UNIX_EPOCH};

const V1_COLUMNS: &[&str] = &[
    "id",
    "parent_id",
    "season",
    "title",
    "source_url",
    "quality_label",
    "status",
    "progress_bytes",
    "total_bytes",
    "error_message",
    "output_path",
    "library_item_id",
    "episode_index",
    "created_at_ms",
    "updated_at_ms",
];

pub(crate) struct TaskStore {
    conn: Connection,
}

impl TaskStore {
    pub fn open(db_path: &Path) -> Result<Self, EngineError> {
        if let Some(parent) = db_path.parent() {
            std::fs::create_dir_all(parent)?;
        }
        let conn = Connection::open(db_path)?;
        conn.execute_batch(DB_PRAGMAS)?;
        conn.execute_batch(TASK_SCHEMA)?;
        Self::migrate(&conn)?;
        Ok(Self { conn })
    }

    fn migrate(conn: &Connection) -> Result<(), EngineError> {
        let version: i64 = conn.query_row("PRAGMA user_version", [], |row| row.get(0))?;
        if version > TASK_SCHEMA_VERSION {
            return Err(EngineError::Message(format!(
                "unsupported tasks.db schema version {version}, expected <= {TASK_SCHEMA_VERSION}"
            )));
        }
        if version == 0 {
            Self::ensure_v1_columns(conn)?;
        }
        if version < 2 {
            let tx = conn.unchecked_transaction()?;
            if let Err(e) = tx.execute_batch(TASK_MIGRATION_V2) {
                if !e.to_string().contains("duplicate column name") {
                    return Err(EngineError::Db(e));
                }
            }
            tx.execute("PRAGMA user_version = 2", [])?;
            tx.commit()?;
        }
        let version: i64 = conn.query_row("PRAGMA user_version", [], |row| row.get(0))?;
        if version < 3 {
            let tx = conn.unchecked_transaction()?;
            Self::apply_alter_statements(&tx, TASK_MIGRATION_V3)?;
            tx.execute("PRAGMA user_version = 3", [])?;
            tx.commit()?;
        }
        let version: i64 = conn.query_row("PRAGMA user_version", [], |row| row.get(0))?;
        if version < 4 {
            let tx = conn.unchecked_transaction()?;
            Self::apply_alter_statements(&tx, TASK_MIGRATION_V4)?;
            tx.execute("PRAGMA user_version = 4", [])?;
            tx.commit()?;
        }
        let version: i64 = conn.query_row("PRAGMA user_version", [], |row| row.get(0))?;
        if version < 5 {
            let tx = conn.unchecked_transaction()?;
            Self::apply_alter_statements(&tx, TASK_MIGRATION_V5)?;
            tx.execute("PRAGMA user_version = 5", [])?;
            tx.commit()?;
        }
        Ok(())
    }

    fn apply_alter_statements(
        tx: &rusqlite::Transaction<'_>,
        sql: &str,
    ) -> Result<(), EngineError> {
        for stmt in sql.split(';') {
            let stmt = stmt.trim();
            if stmt.is_empty() {
                continue;
            }
            if let Err(e) = tx.execute_batch(stmt) {
                if !e.to_string().contains("duplicate column name") {
                    return Err(EngineError::Db(e));
                }
            }
        }
        Ok(())
    }

    fn ensure_v1_columns(conn: &Connection) -> Result<(), EngineError> {
        let mut stmt = conn.prepare("PRAGMA table_info(download_tasks)")?;
        let mut columns: Vec<String> = stmt
            .query_map([], |row| row.get::<_, String>(1))?
            .collect::<Result<Vec<_>, _>>()?;
        columns.sort();
        let mut expected: Vec<&str> = V1_COLUMNS.to_vec();
        expected.sort();
        if columns.len() != expected.len()
            || columns.iter().zip(expected.iter()).any(|(a, b)| a != *b)
        {
            return Err(EngineError::Message(
                "download_tasks column set does not match schema version 1".into(),
            ));
        }
        Ok(())
    }

    fn status_to_str(s: TaskStatus) -> &'static str {
        match s {
            TaskStatus::Queued => "queued",
            TaskStatus::Running => "running",
            TaskStatus::Paused => "paused",
            TaskStatus::NeedsSniff => "needs_sniff",
            TaskStatus::Completed => "completed",
            TaskStatus::Failed => "failed",
            TaskStatus::Cancelled => "cancelled",
        }
    }

    fn status_from_str(s: &str) -> Result<TaskStatus, EngineError> {
        match s {
            "queued" => Ok(TaskStatus::Queued),
            "running" => Ok(TaskStatus::Running),
            "paused" => Ok(TaskStatus::Paused),
            "needs_sniff" => Ok(TaskStatus::NeedsSniff),
            "completed" => Ok(TaskStatus::Completed),
            "failed" => Ok(TaskStatus::Failed),
            "cancelled" => Ok(TaskStatus::Cancelled),
            other => Err(EngineError::InvalidArg(format!("unknown status: {other}"))),
        }
    }

    fn now_ms() -> i64 {
        SystemTime::now()
            .duration_since(UNIX_EPOCH)
            .unwrap()
            .as_millis() as i64
    }

    fn row_to_task(row: &rusqlite::Row<'_>) -> Result<DownloadTask, rusqlite::Error> {
        let status_raw: String = row.get(6)?;
        let status = TaskStore::status_from_str(&status_raw).map_err(|e| {
            rusqlite::Error::FromSqlConversionFailure(
                6,
                rusqlite::types::Type::Text,
                Box::new(std::io::Error::new(
                    std::io::ErrorKind::InvalidData,
                    e.to_string(),
                )),
            )
        })?;
        Ok(DownloadTask {
            id: row.get(0)?,
            parent_id: row.get(1)?,
            season: row.get::<_, Option<i64>>(2)?.map(|v| v as u32),
            title: row.get(3)?,
            source_url: row.get(4)?,
            quality_label: row.get(5)?,
            status,
            progress_bytes: row.get::<_, i64>(7)? as u64,
            total_bytes: row.get::<_, Option<i64>>(8)?.map(|v| v as u64),
            error_message: row.get(9)?,
            output_path: row.get(10)?,
            library_item_id: row.get(11)?,
            episode_index: row.get::<_, Option<i64>>(12)?.map(|v| v as u32),
            created_at_ms: row.get(13)?,
            updated_at_ms: row.get(14)?,
            cookie_header: row.get(15)?,
            referer: row.get(16)?,
            resolved_media_url: row.get(17)?,
            poster_url: row.get(18)?,
        })
    }

    pub fn upsert(&self, task: &DownloadTask) -> Result<(), EngineError> {
        Self::upsert_conn(&self.conn, task)
    }

    fn upsert_conn(conn: &Connection, task: &DownloadTask) -> Result<(), EngineError> {
        conn.execute(
            r#"INSERT INTO download_tasks (
                 id, parent_id, season, title, source_url, quality_label, status,
                 progress_bytes, total_bytes, error_message, output_path,
                 library_item_id, episode_index, created_at_ms, updated_at_ms,
                 cookie_header, referer, resolved_media_url, poster_url
               ) VALUES (?1,?2,?3,?4,?5,?6,?7,?8,?9,?10,?11,?12,?13,?14,?15,?16,?17,?18,?19)
               ON CONFLICT(id) DO UPDATE SET
                 parent_id=excluded.parent_id,
                 season=excluded.season,
                 title=excluded.title,
                 source_url=excluded.source_url,
                 quality_label=excluded.quality_label,
                 status=excluded.status,
                 progress_bytes=excluded.progress_bytes,
                 total_bytes=excluded.total_bytes,
                 error_message=excluded.error_message,
                 output_path=excluded.output_path,
                 library_item_id=excluded.library_item_id,
                 episode_index=excluded.episode_index,
                 updated_at_ms=excluded.updated_at_ms,
                 cookie_header=excluded.cookie_header,
                 referer=excluded.referer,
                 resolved_media_url=excluded.resolved_media_url,
                 poster_url=excluded.poster_url"#,
            params![
                task.id,
                task.parent_id,
                task.season.map(|v| v as i64),
                task.title,
                task.source_url,
                task.quality_label,
                Self::status_to_str(task.status),
                task.progress_bytes as i64,
                task.total_bytes.map(|v| v as i64),
                task.error_message,
                task.output_path,
                task.library_item_id,
                task.episode_index.map(|v| v as i64),
                task.created_at_ms,
                task.updated_at_ms,
                task.cookie_header,
                task.referer,
                task.resolved_media_url,
                task.poster_url,
            ],
        )?;
        Ok(())
    }

    pub fn upsert_parent_with_children(
        &self,
        parent: &DownloadTask,
        children: &[DownloadTask],
    ) -> Result<(), EngineError> {
        let tx = self.conn.unchecked_transaction()?;
        Self::upsert_conn(&tx, parent)?;
        for child in children {
            if child.id.is_empty() {
                return Err(EngineError::InvalidArg("task id must not be empty".into()));
            }
            Self::upsert_conn(&tx, child)?;
        }
        tx.commit()?;
        Ok(())
    }

    pub fn complete_download(
        &mut self,
        id: &str,
        output_path: &str,
        library_item_id: &str,
    ) -> Result<(), EngineError> {
        let tx = self.begin_write()?;
        let task = self.get(id)?;
        if task.status != TaskStatus::Running {
            return Err(EngineError::InvalidArg("task is no longer running".into()));
        }
        let n = tx.execute(
            r#"UPDATE download_tasks
               SET output_path=?1,
                   library_item_id=?2,
                   status='completed',
                   error_message=NULL,
                   checkpoint_json=NULL,
                   updated_at_ms=?3
               WHERE id=?4"#,
            params![output_path, library_item_id, Self::now_ms(), id],
        )?;
        if n == 0 {
            return Err(EngineError::NotFound(format!("task {id}")));
        }
        if let Some(parent_id) = &task.parent_id {
            self.sync_parent_status(parent_id)?;
        }
        tx.commit()?;
        Ok(())
    }

    pub fn get(&self, id: &str) -> Result<DownloadTask, EngineError> {
        self.conn
            .query_row(
                r#"SELECT id, parent_id, season, title, source_url, quality_label, status,
                          progress_bytes, total_bytes, error_message, output_path,
                          library_item_id, episode_index, created_at_ms, updated_at_ms,
                          cookie_header, referer, resolved_media_url, poster_url
                   FROM download_tasks WHERE id=?1"#,
                params![id],
                Self::row_to_task,
            )
            .map_err(|e| match e {
                rusqlite::Error::QueryReturnedNoRows => EngineError::NotFound(format!("task {id}")),
                other => EngineError::Db(other),
            })
    }

    pub fn list_all(&self) -> Result<Vec<DownloadTask>, EngineError> {
        let mut stmt = self.conn.prepare(
            r#"SELECT id, parent_id, season, title, source_url, quality_label, status,
                      progress_bytes, total_bytes, error_message, output_path,
                      library_item_id, episode_index, created_at_ms, updated_at_ms,
                      cookie_header, referer, resolved_media_url, poster_url
               FROM download_tasks ORDER BY created_at_ms DESC"#,
        )?;
        let rows = stmt.query_map([], Self::row_to_task)?;
        let mut out = Vec::new();
        for r in rows {
            out.push(r?);
        }
        Ok(out)
    }

    #[cfg(test)]
    pub fn list_children(&self, parent_id: &str) -> Result<Vec<DownloadTask>, EngineError> {
        let mut stmt = self.conn.prepare(
            r#"SELECT id, parent_id, season, title, source_url, quality_label, status,
                      progress_bytes, total_bytes, error_message, output_path,
                      library_item_id, episode_index, created_at_ms, updated_at_ms,
                      cookie_header, referer, resolved_media_url, poster_url
               FROM download_tasks WHERE parent_id=?1 ORDER BY episode_index ASC"#,
        )?;
        let rows = stmt.query_map(params![parent_id], Self::row_to_task)?;
        let mut out = Vec::new();
        for r in rows {
            out.push(r?);
        }
        Ok(out)
    }

    pub fn update_progress(
        &self,
        id: &str,
        progress_bytes: u64,
        total_bytes: Option<u64>,
        status: TaskStatus,
    ) -> Result<(), EngineError> {
        let n = self.conn.execute(
            r#"UPDATE download_tasks
               SET progress_bytes=?1, total_bytes=?2, status=?3, updated_at_ms=?4
               WHERE id=?5"#,
            params![
                progress_bytes as i64,
                total_bytes.map(|v| v as i64),
                Self::status_to_str(status),
                Self::now_ms(),
                id,
            ],
        )?;
        if n == 0 {
            return Err(EngineError::NotFound(format!("task {id}")));
        }
        Ok(())
    }

    pub(crate) fn record_segment_progress(
        &self,
        id: &str,
        done: u64,
        total: u64,
    ) -> Result<bool, EngineError> {
        Ok(self.conn.execute(
            "UPDATE download_tasks SET progress_bytes=?1, total_bytes=?2, updated_at_ms=?3
             WHERE id=?4 AND status='running'",
            params![done as i64, total as i64, Self::now_ms(), id],
        )? != 0)
    }

    pub(crate) fn record_worker_checkpoint(
        &self,
        id: &str,
        checkpoint: &Checkpoint,
        progress: u64,
    ) -> Result<bool, EngineError> {
        // A pause can be resumed while its old worker is still flushing to disk.
        Ok(self.conn.execute(
            "UPDATE download_tasks SET checkpoint_json=?1, progress_bytes=?2, updated_at_ms=?3
             WHERE id=?4 AND status IN ('running','paused','queued')",
            params![
                serde_json::to_string(checkpoint)?,
                progress as i64,
                Self::now_ms(),
                id
            ],
        )? != 0)
    }

    pub fn mark_failed(&self, id: &str, message: &str) -> Result<(), EngineError> {
        self.transition(id, TaskStatus::Failed, Some(message))
    }

    #[cfg(test)]
    pub fn parent_progress(&self, parent_id: &str) -> Result<(u32, u32), EngineError> {
        let total: u32 = self.conn.query_row(
            "SELECT COUNT(*) FROM download_tasks WHERE parent_id=?1",
            params![parent_id],
            |row| row.get::<_, i64>(0).map(|v| v as u32),
        )?;
        let done: u32 = self.conn.query_row(
            "SELECT COUNT(*) FROM download_tasks WHERE parent_id=?1 AND status='completed'",
            params![parent_id],
            |row| row.get::<_, i64>(0).map(|v| v as u32),
        )?;
        Ok((done, total))
    }

    pub fn save_checkpoint(
        &mut self,
        id: &str,
        checkpoint: &Checkpoint,
    ) -> Result<(), EngineError> {
        let json = serde_json::to_string(checkpoint)?;
        let n = self.conn.execute(
            "UPDATE download_tasks SET checkpoint_json=?1, updated_at_ms=?2 WHERE id=?3",
            params![json, Self::now_ms(), id],
        )?;
        if n == 0 {
            return Err(EngineError::NotFound(format!("task {id}")));
        }
        Ok(())
    }

    pub fn load_checkpoint(&self, id: &str) -> Result<Option<Checkpoint>, EngineError> {
        let json: Option<String> = self
            .conn
            .query_row(
                "SELECT checkpoint_json FROM download_tasks WHERE id=?1",
                params![id],
                |row| row.get(0),
            )
            .map_err(|e| match e {
                rusqlite::Error::QueryReturnedNoRows => EngineError::NotFound(format!("task {id}")),
                other => EngineError::Db(other),
            })?;
        match json {
            Some(raw) => Ok(Some(serde_json::from_str(&raw)?)),
            None => Ok(None),
        }
    }

    #[cfg(test)]
    pub fn clear_checkpoint(&mut self, id: &str) -> Result<(), EngineError> {
        let n = self.conn.execute(
            "UPDATE download_tasks SET checkpoint_json=NULL, updated_at_ms=?1 WHERE id=?2",
            params![Self::now_ms(), id],
        )?;
        if n == 0 {
            return Err(EngineError::NotFound(format!("task {id}")));
        }
        Ok(())
    }

    #[cfg(test)]
    pub fn update_progress_and_checkpoint(
        &mut self,
        id: &str,
        progress_bytes: u64,
        total_bytes: Option<u64>,
        checkpoint: &Checkpoint,
    ) -> Result<(), EngineError> {
        let json = serde_json::to_string(checkpoint)?;
        let tx = self.conn.unchecked_transaction()?;
        let n = tx.execute(
            r#"UPDATE download_tasks
               SET progress_bytes=?1, total_bytes=?2, checkpoint_json=?3, updated_at_ms=?4
               WHERE id=?5"#,
            params![
                progress_bytes as i64,
                total_bytes.map(|v| v as i64),
                json,
                Self::now_ms(),
                id,
            ],
        )?;
        if n == 0 {
            return Err(EngineError::NotFound(format!("task {id}")));
        }
        tx.commit()?;
        Ok(())
    }

    pub fn list_runnable_tasks(&self, limit: usize) -> Result<Vec<DownloadTask>, EngineError> {
        let mut stmt = self.conn.prepare(
            r#"SELECT id, parent_id, season, title, source_url, quality_label, status,
                      progress_bytes, total_bytes, error_message, output_path,
                      library_item_id, episode_index, created_at_ms, updated_at_ms,
                      cookie_header, referer, resolved_media_url, poster_url
               FROM download_tasks
               WHERE status='queued'
                 AND source_url != ''
                 AND (parent_id IS NOT NULL OR episode_index IS NULL)
               ORDER BY created_at_ms ASC
               LIMIT ?1"#,
        )?;
        let rows = stmt.query_map(params![limit as i64], Self::row_to_task)?;
        let mut out = Vec::new();
        for r in rows {
            out.push(r?);
        }
        Ok(out)
    }

    /// 统计实际下载中的任务数（排除父容器行，与 `list_runnable_tasks` 口径一致）。
    pub fn count_running_downloads(&self) -> Result<usize, EngineError> {
        let count: i64 = self.conn.query_row(
            r#"SELECT COUNT(*)
               FROM download_tasks
               WHERE status='running'
                 AND source_url != ''
                 AND (parent_id IS NOT NULL OR episode_index IS NULL)"#,
            [],
            |row| row.get(0),
        )?;
        Ok(count as usize)
    }

    /// Serialize commands and worker callbacks against the current row.
    pub(crate) fn transition(
        &self,
        id: &str,
        status: TaskStatus,
        error_message: Option<&str>,
    ) -> Result<(), EngineError> {
        use TaskStatus::*;
        let tx = self.begin_write()?;
        let task = self.get(id)?;
        let allowed = matches!(
            (task.status, status),
            (Queued, Running | Paused | Cancelled | Failed)
                | (Running, Paused | Cancelled | Failed | NeedsSniff | Queued)
                | (Paused, Queued | Cancelled)
                | (NeedsSniff, Cancelled)
        );
        if task.source_url.is_empty() || !allowed {
            return Err(EngineError::InvalidArg(format!(
                "cannot change task from {:?} to {status:?}",
                task.status
            )));
        }
        self.set_task_status(id, status, error_message)?;
        if status == Cancelled {
            self.conn.execute(
                "UPDATE download_tasks SET checkpoint_json=NULL, progress_bytes=0, total_bytes=NULL
                 WHERE id=?1",
                [id],
            )?;
        }
        if let Some(parent_id) = &task.parent_id {
            self.sync_parent_status(parent_id)?;
        }
        tx.commit()?;
        Ok(())
    }

    pub fn set_task_status(
        &self,
        id: &str,
        status: TaskStatus,
        error_message: Option<&str>,
    ) -> Result<(), EngineError> {
        let n = self.conn.execute(
            r#"UPDATE download_tasks
               SET status=?1, error_message=?2, updated_at_ms=?3
               WHERE id=?4"#,
            params![
                Self::status_to_str(status),
                error_message,
                Self::now_ms(),
                id,
            ],
        )?;
        if n == 0 {
            return Err(EngineError::NotFound(format!("task {id}")));
        }
        Ok(())
    }

    pub fn set_library_item_id(&self, id: &str, library_item_id: &str) -> Result<(), EngineError> {
        let n = self.conn.execute(
            r#"UPDATE download_tasks SET library_item_id=?1, updated_at_ms=?2 WHERE id=?3"#,
            params![library_item_id, Self::now_ms(), id],
        )?;
        if n == 0 {
            return Err(EngineError::NotFound(format!("task {id}")));
        }
        Ok(())
    }

    pub fn set_resolved_media_url(&self, id: &str, url: &str) -> Result<(), EngineError> {
        let n = self.conn.execute(
            r#"UPDATE download_tasks
               SET resolved_media_url=?1, updated_at_ms=?2
               WHERE id=?3"#,
            params![url, Self::now_ms(), id],
        )?;
        if n == 0 {
            return Err(EngineError::NotFound(format!("task {id}")));
        }
        Ok(())
    }

    pub(crate) fn begin_write(&self) -> Result<rusqlite::Transaction<'_>, EngineError> {
        Ok(rusqlite::Transaction::new_unchecked(
            &self.conn,
            rusqlite::TransactionBehavior::Immediate,
        )?)
    }

    pub fn requeue_failed_with_url(
        &self,
        id: &str,
        source_url: &str,
        same_origin: bool,
    ) -> Result<(), EngineError> {
        let n = self.conn.execute(
            r#"UPDATE download_tasks
               SET source_url=?1,
                   cookie_header=CASE WHEN ?6 THEN cookie_header END,
                   referer=CASE WHEN ?6 THEN referer END,
                   resolved_media_url=NULL,
                   progress_bytes=0,
                   total_bytes=NULL,
                   output_path=NULL,
                   checkpoint_json=NULL,
                   error_message=NULL,
                   status=?2,
                   updated_at_ms=?3
               WHERE id=?4 AND status=?5
                 AND COALESCE(error_message, '') != 'needs_sniff'"#,
            params![
                source_url,
                Self::status_to_str(TaskStatus::Queued),
                Self::now_ms(),
                id,
                Self::status_to_str(TaskStatus::Failed),
                same_origin,
            ],
        )?;
        if n == 0 {
            return Err(EngineError::NotFound(format!("task {id}")));
        }
        Ok(())
    }

    /// Repair groups left active by older versions after the last cancellation.
    pub(crate) fn repair_cancelled_groups(&self) -> Result<(), EngineError> {
        let tx = self.begin_write()?;
        let parents = self
            .conn
            .prepare(
                "SELECT p.id FROM download_tasks p
             WHERE p.source_url='' AND p.status IN ('queued','running','paused')
               AND EXISTS (SELECT 1 FROM download_tasks c
                           WHERE c.parent_id=p.id AND c.status='cancelled')",
            )?
            .query_map([], |row| row.get::<_, String>(0))?
            .collect::<Result<Vec<_>, _>>()?;
        for parent in parents {
            self.sync_parent_status(&parent)?;
        }
        tx.commit()?;
        Ok(())
    }

    pub fn sync_parent_status(&self, parent_id: &str) -> Result<(), EngineError> {
        use TaskStatus::*;
        // Only the distinct states matter. Avoid decoding every episode's URL and headers.
        let mut stmt = self
            .conn
            .prepare_cached("SELECT DISTINCT status FROM download_tasks WHERE parent_id=?1")?;
        let mut rows = stmt.query([parent_id])?;
        let mut statuses = Vec::new();
        while let Some(row) = rows.next()? {
            statuses.push(Self::status_from_str(&row.get::<_, String>(0)?)?);
        }
        if let Some(status) = [
            Running, Queued, Paused, NeedsSniff, Failed, Cancelled, Completed,
        ]
        .into_iter()
        .find(|status| statuses.contains(status))
        {
            // A group waiting for sniffing stays in the active section.
            let summary = if status == NeedsSniff {
                Running
            } else {
                status
            };
            self.set_task_status(parent_id, summary, None)?;
        }
        Ok(())
    }

    pub fn count_by_status(&self, status: TaskStatus) -> Result<u32, EngineError> {
        let count: i64 = self.conn.query_row(
            "SELECT COUNT(*) FROM download_tasks WHERE status=?1 AND source_url != ''",
            params![Self::status_to_str(status)],
            |row| row.get(0),
        )?;
        Ok(count as u32)
    }
}
