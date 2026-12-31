use serde::{Deserialize, Serialize};

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum MediaKind {
    Mp4,
    Webm,
    Hls,
    Other,
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct Quality {
    pub label: String,
    pub width: Option<u32>,
    pub height: Option<u32>,
    pub bandwidth: Option<u64>,
}

#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct ResourceCandidate {
    pub id: String,
    pub url: String,
    pub title: Option<String>,
    pub kind: MediaKind,
    pub quality: Option<Quality>,
    pub page_url: Option<String>,
}

#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct Episode {
    pub index: u32,
    pub title: String,
    pub url: String,
    pub quality_options: Vec<Quality>,
}

#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct EpisodeList {
    pub title: String,
    pub season: Option<u32>,
    pub episodes: Vec<Episode>,
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum LibraryItemKind {
    Single,
    Series,
}

#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct LibraryItem {
    pub id: String,
    pub kind: LibraryItemKind,
    pub title: String,
    pub season: Option<u32>,
    pub poster_path: Option<String>,
    pub created_at_ms: i64,
}

#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct LibraryEpisode {
    pub id: String,
    pub item_id: String,
    pub index: u32,
    pub title: String,
    pub file_path: String,
    pub duration_ms: Option<i64>,
    pub position_ms: i64,
    pub source_url: Option<String>,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum TaskStatus {
    Queued,
    Running,
    Paused,
    NeedsSniff,
    Completed,
    Failed,
    Cancelled,
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum TaskEventKind {
    TaskUpdated,
    WorkerStopped,
    Log,
}

#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct DownloadLogEntry {
    pub task_id: String,
    pub message: String,
    pub at_ms: i64,
}

#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct TaskEvent {
    pub kind: TaskEventKind,
    pub task: Option<DownloadTask>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub log: Option<DownloadLogEntry>,
}

#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct DownloadTask {
    pub id: String,
    pub parent_id: Option<String>,
    /// 剧集标题侧的季号；父任务必填（若有季），子任务与父任务相同，供完成后入库合并。
    pub season: Option<u32>,
    pub title: String,
    pub source_url: String,
    pub quality_label: Option<String>,
    pub status: TaskStatus,
    pub progress_bytes: u64,
    pub total_bytes: Option<u64>,
    pub error_message: Option<String>,
    pub output_path: Option<String>,
    pub library_item_id: Option<String>,
    pub episode_index: Option<u32>,
    pub created_at_ms: i64,
    pub updated_at_ms: i64,
    /// 入队瞬间 Cookie 快照；仅本机 store/worker 使用。
    #[serde(default, skip_serializing)]
    pub cookie_header: Option<String>,
    #[serde(default, skip_serializing)]
    pub referer: Option<String>,
    /// L2/L3 解析出的媒体直链；Worker 下载时优先使用。
    #[serde(default)]
    pub resolved_media_url: Option<String>,
    /// 页面 og:image 封面 URL；仅本机 tasks.db 持久化。
    #[serde(default, skip_serializing)]
    pub poster_url: Option<String>,
}

#[derive(Debug, Clone, Default, PartialEq, Eq, Serialize, Deserialize)]
pub struct DownloadAuth {
    pub cookies: Option<String>,
    pub referer: Option<String>,
}

/// 设置。
/// `media_dir`：相对 `data_dir` 的子目录名，默认 `"media"`；`Engine::open` 必须按此创建目录。
/// `default_quality_label`：`"highest"` 表示选最高可用清晰度；具体如 `"1080p"` 则精确匹配 label。
/// `device_id`：本机 UUID v4，首次 `Engine::open` 生成并持久化。
/// `lan_enabled`：是否启用局域网投送；默认 `false`。
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct EngineSettings {
    #[serde(default)]
    pub device_id: String,
    pub media_dir: String,
    pub max_concurrency: u32,
    pub default_quality_label: Option<String>,
    pub user_agent: Option<String>,
    pub device_name: String,
    #[serde(default)]
    pub lan_enabled: bool,
}

impl Default for EngineSettings {
    fn default() -> Self {
        Self {
            device_id: String::new(),
            media_dir: "media".into(),
            max_concurrency: 2,
            default_quality_label: Some("highest".into()),
            user_agent: None,
            device_name: "VideoSniffing".into(),
            lan_enabled: false,
        }
    }
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum SniffInitiator {
    Navigation,
    SubResource,
    Media,
    Other,
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct SniffEvent {
    pub url: String,
    pub page_url: Option<String>,
    pub initiator: SniffInitiator,
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize, Default)]
pub struct ResolveOptions {
    pub cookies: Option<String>,
    pub referer: Option<String>,
    pub page_url: Option<String>,
}

#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum ResolveOutcome {
    Single(ResourceCandidate),
    Candidates(Vec<ResourceCandidate>),
    EpisodeList(EpisodeList),
    NeedsBrowser { reason: String },
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct ResolveUrlResult {
    pub outcome: ResolveOutcome,
    pub poster_url: Option<String>,
}

#[derive(Debug, Serialize)]
pub struct LibrarySnapshot {
    pub items: Vec<LibraryItem>,
    pub episodes: Vec<(LibraryEpisode, i64)>,
}
