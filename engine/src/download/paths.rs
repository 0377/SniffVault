use crate::types::DownloadTask;

pub fn sanitize_filename(title: &str) -> String {
    let mut out: String = title
        .chars()
        .map(|c| {
            if c.is_alphanumeric() || c == '_' || c == '-' {
                c
            } else {
                '_'
            }
        })
        .collect();
    if out.len() > 120 {
        out.truncate(out.floor_char_boundary(120));
    }
    if out.is_empty() {
        "download".into()
    } else {
        out
    }
}

pub fn output_filename(task: &DownloadTask) -> String {
    output_filename_for(
        task,
        task.resolved_media_url
            .as_deref()
            .unwrap_or(&task.source_url),
    )
}

pub(crate) fn output_filename_for(task: &DownloadTask, media_url: &str) -> String {
    let extension = match crate::sniff::classify_media_url(media_url) {
        Some(crate::types::MediaKind::Webm) => "webm",
        _ => "mp4",
    };
    let base = sanitize_filename(&task.title);
    let id = sanitize_filename(&task.id);
    if task.parent_id.is_some() {
        if let Some(index) = task.episode_index {
            if let Some(season) = task.season {
                return format!("{base}_S{season}E{index}--{id}.{extension}");
            }
            return format!("{base}_E{index}--{id}.{extension}");
        }
    }
    format!("{base}--{id}.{extension}")
}
