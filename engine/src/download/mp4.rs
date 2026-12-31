use crate::download::checkpoint::{Checkpoint, CheckpointBody};
use crate::download::http::HttpClient;
use crate::error::EngineError;
use reqwest::{header::CONTENT_RANGE, Response, StatusCode};
use std::path::{Path, PathBuf};
use tokio::fs::OpenOptions;
use tokio::io::AsyncWriteExt;

#[cfg_attr(not(test), allow(dead_code))]
pub struct Mp4Context<'a> {
    pub(crate) http: &'a HttpClient,
    pub temp_dir: &'a Path,
}

pub(crate) fn mp4_part_path(temp_dir: &Path, output_mp4: &Path) -> PathBuf {
    part_path(temp_dir, output_mp4)
}

fn part_path(temp_dir: &Path, output_mp4: &Path) -> PathBuf {
    let name = output_mp4
        .file_name()
        .map(|n| n.to_string_lossy().into_owned())
        .unwrap_or_else(|| "file.mp4".into());
    // The temp directory already isolates tasks. Keep pre-upgrade checkpoint paths.
    let legacy = temp_dir
        .file_name()
        .and_then(|id| id.to_str())
        .and_then(|id| name.strip_suffix(&format!("--{id}.mp4")))
        .map(|stem| format!("{stem}.mp4"))
        .unwrap_or(name);
    temp_dir.join(format!("{legacy}.part"))
}

#[cfg_attr(not(test), allow(dead_code))]
pub async fn download_mp4(
    ctx: &Mp4Context<'_>,
    url: &str,
    output_mp4: &Path,
    checkpoint: Option<Checkpoint>,
) -> Result<(PathBuf, u64), EngineError> {
    download_mp4_reporting(ctx, url, output_mp4, checkpoint, |_, _| {}).await
}

// Only a complete suffix starting at the requested byte can be appended.
fn resumed_total(response: &Response, start: u64) -> Option<u64> {
    let range = response.headers().get(CONTENT_RANGE)?.to_str().ok()?;
    let (unit, bytes) = range.split_once(' ')?;
    let (span, total) = bytes.split_once('/')?;
    let (first, last) = span.split_once('-')?;
    let total = total.parse::<u64>().ok()?;
    (unit.eq_ignore_ascii_case("bytes")
        && first.parse::<u64>().ok()? == start
        && start < total
        && last.parse::<u64>().ok()? == total - 1
        && response
            .content_length()
            .is_none_or(|len| len == total - start))
    .then_some(total)
}

pub(crate) async fn download_mp4_reporting(
    ctx: &Mp4Context<'_>,
    url: &str,
    output_mp4: &Path,
    checkpoint: Option<Checkpoint>,
    mut sample: impl FnMut(u64, Option<u64>),
) -> Result<(PathBuf, u64), EngineError> {
    std::fs::create_dir_all(ctx.temp_dir)?;
    if let Some(parent) = output_mp4.parent() {
        std::fs::create_dir_all(parent)?;
    }

    let part = part_path(ctx.temp_dir, output_mp4);
    let mut start = 0u64;
    if let Some(Checkpoint {
        body:
            CheckpointBody::Mp4 {
                bytes_done,
                part_path: checkpoint_part,
                ..
            },
        ..
    }) = checkpoint
    {
        if Path::new(&checkpoint_part) == part.as_path() {
            start = bytes_done;
        }
    }

    if start > 0 {
        let part_ok = tokio::fs::metadata(&part)
            .await
            .map(|meta| meta.len() == start)
            .unwrap_or(false);
        if !part_ok {
            start = 0;
        }
    }

    // Use the GET response itself. Some origins reject HEAD or ignore Range.
    let mut response = if start > 0 {
        match ctx.http.get_stream_range(url, start).await {
            Err(EngineError::Http(err))
                if err.status() == Some(StatusCode::RANGE_NOT_SATISFIABLE) =>
            {
                start = 0;
                ctx.http.get_stream(url).await?
            }
            result => result?,
        }
    } else {
        ctx.http.get_stream(url).await?
    };
    let total = match response.status() {
        StatusCode::OK => {
            start = 0;
            response.content_length()
        }
        StatusCode::PARTIAL_CONTENT => Some(
            resumed_total(&response, start)
                .ok_or_else(|| EngineError::Message("invalid Content-Range for download".into()))?,
        ),
        status => {
            return Err(EngineError::Message(format!(
                "unexpected media response: {status}"
            )))
        }
    };

    let mut file = OpenOptions::new()
        .create(true)
        .write(true)
        .append(start > 0)
        .truncate(start == 0)
        .open(&part)
        .await?;

    let mut bytes_done = start;
    let mut last = None::<std::time::Instant>;
    while let Some(chunk) = ctx.http.interruptible(response.chunk()).await? {
        if total.is_some_and(|len| chunk.len() as u64 > len - bytes_done) {
            return Err(EngineError::Message(
                "download exceeds expected length".into(),
            ));
        }
        file.write_all(&chunk).await?;
        bytes_done += chunk.len() as u64;
        if last.is_none_or(|time| time.elapsed().as_millis() >= 200) || Some(bytes_done) == total {
            sample(bytes_done, total);
            last = Some(std::time::Instant::now());
        }
    }
    file.flush().await?;
    drop(file);

    if let Some(total) = total {
        if bytes_done != total {
            return Err(EngineError::Message(format!(
                "incomplete download: got {bytes_done} of {total}"
            )));
        }
    }

    let final_path = output_mp4.to_path_buf();
    tokio::fs::rename(&part, &final_path).await?;
    Ok((final_path, bytes_done))
}
