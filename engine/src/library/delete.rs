use crate::error::EngineError;
use crate::ingest;
use crate::library::LibraryStore;
use crate::types::LibraryItem;
use std::path::{Path, PathBuf};

pub(crate) fn resolve_deletion_path(
    media_dir: &Path,
    file_path: &str,
) -> Result<PathBuf, EngineError> {
    match ingest::ensure_path_in_media_dir(media_dir, file_path) {
        Ok(path) => Ok(path),
        Err(EngineError::InvalidArg(msg))
            if msg.contains("not accessible") && !PathBuf::from(file_path).exists() =>
        {
            let path = PathBuf::from(file_path);
            let media = media_dir
                .canonicalize()
                .unwrap_or_else(|_| media_dir.to_path_buf());
            let parent = path
                .parent()
                .ok_or_else(|| EngineError::InvalidArg("file path has no parent".into()))?;
            let parent_canon = parent
                .canonicalize()
                .map_err(|e| EngineError::InvalidArg(format!("file path not accessible: {e}")))?;
            let resolved = parent_canon.join(
                path.file_name()
                    .ok_or_else(|| EngineError::InvalidArg("file path has no file name".into()))?,
            );
            if !resolved.starts_with(&media) {
                return Err(EngineError::InvalidArg(
                    "file path must be under media_dir".into(),
                ));
            }
            Ok(resolved)
        }
        Err(e) => Err(e),
    }
}

pub(crate) fn collect_deletion_paths(
    library: &LibraryStore,
    item: &LibraryItem,
    media_dir: &Path,
) -> Result<Vec<PathBuf>, EngineError> {
    let mut paths = Vec::new();
    for ep in library.list_episodes(&item.id)? {
        paths.push(resolve_deletion_path(media_dir, &ep.file_path)?);
    }
    if let Some(poster) = &item.poster_path {
        paths.push(resolve_deletion_path(media_dir, poster)?);
    }
    Ok(paths)
}

/// 按顺序删除；中途失败则 DB 不变，已删文件不回滚（规格 L9-5 允许）。
pub(crate) fn delete_unreferenced(
    tx: &rusqlite::Transaction<'_>,
    paths: &[PathBuf],
) -> Result<(), EngineError> {
    if paths.is_empty() {
        return Ok(());
    }
    let mut pending: std::collections::HashSet<_> = paths.iter().cloned().collect();
    // The transaction already excludes deleted rows. Legacy records can contain aliases.
    let mut stmt = tx.prepare(
        "SELECT file_path FROM library_episodes
         UNION ALL SELECT poster_path FROM library_items WHERE poster_path IS NOT NULL",
    )?;
    let mut rows = stmt.query([])?;
    while let Some(row) = rows.next()? {
        let file = PathBuf::from(row.get::<_, String>(0)?);
        if !pending.remove(&file) {
            if let Ok(path) = file.canonicalize() {
                pending.remove(&path);
            }
        }
    }
    for path in paths.iter().filter(|p| pending.contains(*p)) {
        match std::fs::remove_file(path) {
            Ok(()) => {}
            Err(e) if e.kind() == std::io::ErrorKind::NotFound => {}
            Err(e) => return Err(EngineError::Io(e)),
        }
    }
    Ok(())
}
