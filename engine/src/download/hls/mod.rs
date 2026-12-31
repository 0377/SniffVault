pub(crate) mod merge;
pub(crate) mod playlist;
pub(crate) mod segments;

use crate::download::checkpoint::{
    hls_encryption_from_playlist, prepare_hls_snapshot, Checkpoint, CheckpointBody, HlsEncryption,
};
#[cfg(test)]
use crate::download::ffmpeg::{BundledFfmpegLocator, FfmpegLocator};
use crate::download::hls::merge::merge_segments_to_mp4;
use crate::download::hls::playlist::{parse_media_playlist, select_media_playlist_url};
use crate::download::hls::segments::{download_segments, SegmentDownloadContext};
use crate::download::http::HttpClient;
use crate::error::EngineError;
use std::path::{Path, PathBuf};
use std::sync::Arc;
use tokio::sync::Mutex;

#[derive(Clone, Default)]
pub(crate) struct HlsDownloadState {
    pub temp_dir: String,
    pub media_playlist_url: String,
    pub variant_url: Option<String>,
    pub segments_done: Vec<u32>,
    pub segment_paths: Vec<String>,
    pub encryption: Option<HlsEncryption>,
}

impl HlsDownloadState {
    pub(crate) fn to_checkpoint(&self) -> Option<Checkpoint> {
        if self.segments_done.is_empty() {
            return None;
        }
        Some(Checkpoint {
            version: 1,
            body: CheckpointBody::Hls {
                temp_dir: self.temp_dir.clone(),
                media_playlist_url: self.media_playlist_url.clone(),
                variant_url: self.variant_url.clone(),
                segments_done: self.segments_done.clone(),
                segment_paths: self.segment_paths.clone(),
                encryption: self.encryption.clone(),
            },
        })
    }
}

fn is_master_playlist(body: &str) -> bool {
    body.lines()
        .map(str::trim)
        .any(|line| line.starts_with("#EXT-X-STREAM-INF:"))
}

pub(crate) type SegmentProgressCallback = Arc<dyn Fn(u64, u64) + Send + Sync>;
pub(crate) type HlsStageLogCallback = Arc<dyn Fn(&str) + Send + Sync>;

pub(crate) struct HlsContext<'a> {
    pub(crate) http: &'a HttpClient,
    pub(crate) temp_dir: &'a Path,
    pub(crate) ffmpeg: &'a Path,
    pub(crate) on_segment_progress: Option<SegmentProgressCallback>,
    pub(crate) on_stage_log: Option<HlsStageLogCallback>,
}

pub(crate) async fn download_hls_to_mp4(
    ctx: &HlsContext<'_>,
    source_url: &str,
    output_mp4: &Path,
    quality_label: Option<&str>,
    checkpoint: Option<Checkpoint>,
    progress: Option<Arc<Mutex<HlsDownloadState>>>,
) -> Result<PathBuf, EngineError> {
    std::fs::create_dir_all(ctx.temp_dir)?;
    let (entry, mut variant_url, mut done) = match checkpoint.map(|cp| cp.body) {
        Some(CheckpointBody::Hls {
            temp_dir,
            media_playlist_url,
            variant_url,
            segments_done,
            ..
        }) if Path::new(&temp_dir) == ctx.temp_dir => {
            (media_playlist_url, variant_url, segments_done)
        }
        _ => (source_url.to_owned(), None, Vec::new()),
    };

    // Parse and persist the same response. Relative references belong to the
    // final URL of each playlist, including after CDN redirects.
    let (mut media_playlist_url, mut body) = ctx.http.get_playlist(&entry).await?;
    if is_master_playlist(&body) {
        let selected = select_media_playlist_url(&body, &media_playlist_url, quality_label)?;
        variant_url = Some(entry);
        (media_playlist_url, body) = ctx.http.get_playlist(&selected).await?;
    }
    let playlist = parse_media_playlist(&body, &media_playlist_url)?;
    let total_segments = playlist.segments.len() as u64;
    prepare_hls_snapshot(
        ctx.temp_dir,
        &media_playlist_url,
        &body,
        &playlist,
        &mut done,
    )?;

    // Recover only nonempty files in this task's directory. Never append
    // checkpoint paths directly to the concat list.
    done.sort_unstable();
    done.dedup();
    done.retain(|&i| {
        u64::from(i) < total_segments
            && ctx
                .temp_dir
                .join(format!("seg{i:04}.ts"))
                .symlink_metadata()
                .is_ok_and(|m| m.is_file() && m.len() > 0)
    });
    if let Some(state) = &progress {
        let mut s = state.lock().await;
        s.temp_dir = ctx.temp_dir.to_string_lossy().into_owned();
        s.media_playlist_url = media_playlist_url.clone();
        s.variant_url = variant_url;
        s.segment_paths = done
            .iter()
            .map(|i| {
                ctx.temp_dir
                    .join(format!("seg{i:04}.ts"))
                    .to_string_lossy()
                    .into_owned()
            })
            .collect();
        s.segments_done = done.clone();
        s.encryption = hls_encryption_from_playlist(&playlist);
    }
    if let Some(on_progress) = &ctx.on_segment_progress {
        on_progress(done.len() as u64, total_segments);
    }

    let segment_paths = download_segments(
        ctx.http,
        &playlist,
        &media_playlist_url,
        SegmentDownloadContext {
            temp_dir: ctx.temp_dir,
            skip_indices: &done,
            progress: progress.clone(),
            on_segment_progress: ctx.on_segment_progress.clone(),
            total_segments,
        },
    )
    .await?;

    if let Some(log) = &ctx.on_stage_log {
        log("HLS：合并为 MP4…");
    }
    merge_segments_to_mp4(ctx.ffmpeg, &segment_paths, ctx.temp_dir, output_mp4)?;

    Ok(output_mp4.to_path_buf())
}

#[cfg(test)]
pub(crate) async fn download_hls_to_mp4_with_bundled_ffmpeg(
    http: &HttpClient,
    temp_dir: &Path,
    source_url: &str,
    output_mp4: &Path,
    quality_label: Option<&str>,
    checkpoint: Option<Checkpoint>,
) -> Result<PathBuf, EngineError> {
    let ffmpeg = BundledFfmpegLocator::default().resolve()?;
    let ctx = HlsContext {
        http,
        temp_dir,
        ffmpeg: &ffmpeg,
        on_segment_progress: None,
        on_stage_log: None,
    };
    download_hls_to_mp4(
        &ctx,
        source_url,
        output_mp4,
        quality_label,
        checkpoint,
        None,
    )
    .await
}
