pub(crate) mod download;
pub mod engine;
pub mod error;
pub mod ingest;
pub mod lan;
mod library;
pub(crate) mod resolve;
mod resolve_facade;
pub(crate) mod settings;
pub(crate) mod sniff;
mod tasks;
pub mod types;

/// Public entry point for library and download changes.
/// ```compile_fail
/// use video_sniffing_engine::library::LibraryStore;
/// ```
/// ```compile_fail
/// use video_sniffing_engine::tasks::TaskStore;
/// ```
/// ```compile_fail
/// use video_sniffing_engine::test_api::TaskStore;
/// ```
pub use engine::Engine;
pub use error::EngineError;
pub use resolve_facade::{resolve_qualities_for_ffi, resolve_url_for_ffi};
pub use types::*;

#[cfg(test)]
extern crate self as video_sniffing_engine;
#[cfg(test)]
#[path = "../tests/internal/mod.rs"]
mod internal;

#[cfg(test)]
mod test_api {
    pub(crate) use crate::download::checkpoint::{Checkpoint, CheckpointBody};
    #[cfg(target_os = "macos")]
    pub(crate) use crate::download::ffmpeg::macos_bundle_ffmpeg_path_from_exe;
    pub(crate) use crate::download::ffmpeg::{
        data_dir_ffmpeg_path, ffmpeg_binary_name, vendor_ffmpeg_path, BundledFfmpegLocator,
        FfmpegLocator,
    };
    pub(crate) use crate::download::mp4::{download_mp4, Mp4Context};
    pub(crate) use crate::download::worker::{run_worker, DownloadCommand, WorkerConfig};
    pub(crate) use crate::library::LibraryStore;
    pub(crate) use crate::tasks::TaskStore;

    pub async fn download_mp4_with_new_client(
        url: &str,
        temp_dir: &std::path::Path,
        output_mp4: &std::path::Path,
        checkpoint: Option<Checkpoint>,
    ) -> Result<(std::path::PathBuf, u64), crate::EngineError> {
        let http = crate::download::http::HttpClient::new(None)?;
        let ctx = Mp4Context {
            http: &http,
            temp_dir,
        };
        download_mp4(&ctx, url, output_mp4, checkpoint).await
    }

    pub async fn download_hls_with_new_client(
        url: &str,
        temp_dir: &std::path::Path,
        output_mp4: &std::path::Path,
        quality_label: Option<&str>,
        checkpoint: Option<Checkpoint>,
    ) -> Result<std::path::PathBuf, crate::EngineError> {
        let http = crate::download::http::HttpClient::new(None)?;
        crate::download::hls::download_hls_to_mp4_with_bundled_ffmpeg(
            &http,
            temp_dir,
            url,
            output_mp4,
            quality_label,
            checkpoint,
        )
        .await
    }
}
