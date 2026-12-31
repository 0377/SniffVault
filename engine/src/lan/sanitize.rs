use crate::types::{LibraryEpisode, LibraryItem};
use std::path::Path;

use super::types::CastMetadata;

pub(crate) fn safe_title(title: &str) -> Option<&str> {
    let title = title.trim();
    let lower = title.to_ascii_lowercase();
    (!title.is_empty()
        && ![
            "://",
            "cookie:",
            "referer:",
            "authorization:",
            "token=",
            "signature=",
        ]
        .iter()
        .any(|key| lower.contains(key)))
    .then_some(title)
}

pub fn sanitize_episode(item: &LibraryItem, episode: &LibraryEpisode) -> CastMetadata {
    CastMetadata {
        title: safe_title(&item.title).unwrap_or("视频").to_owned(),
        season: item.season,
        episode_index: episode.index,
        episode_title: safe_title(&episode.title)
            .map(str::to_owned)
            .unwrap_or_else(|| format!("第 {} 集", episode.index)),
        duration_ms: episode.duration_ms,
        position_ms: episode.position_ms,
        mime: mime_from_path(&episode.file_path),
    }
}

fn mime_from_path(path: &str) -> String {
    Path::new(path)
        .extension()
        .and_then(|ext| ext.to_str())
        .map(|ext| match ext.to_ascii_lowercase().as_str() {
            "mp4" | "m4v" => "video/mp4",
            "webm" => "video/webm",
            "mkv" => "video/x-matroska",
            _ => "application/octet-stream",
        })
        .unwrap_or("application/octet-stream")
        .to_string()
}
