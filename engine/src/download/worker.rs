use crate::download::checkpoint::{Checkpoint, CheckpointBody};
use crate::download::ffmpeg::FfmpegLocator;
use crate::download::hls::{download_hls_to_mp4, HlsContext, HlsDownloadState};
use crate::download::http::HttpClient;
use crate::download::mp4::{download_mp4_reporting, mp4_part_path, Mp4Context};
use crate::download::paths::{output_filename, output_filename_for};
use crate::download::scheduler::Scheduler;
use crate::error::EngineError;
use crate::ingest;
use crate::library::LibraryStore;
use crate::resolve::{is_hls_url, resolve_media_url};
use crate::tasks::TaskStore;
use crate::types::{
    DownloadLogEntry, DownloadTask, ResolveOptions, TaskEvent, TaskEventKind, TaskStatus,
};
use std::collections::{HashMap, HashSet};
use std::io;
use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicUsize, Ordering};
use std::sync::mpsc;
use std::sync::Arc;
use std::time::Duration;
use tokio_util::sync::CancellationToken;

const MIN_VALID_MP4_BYTES: u64 = 64 * 1024;

type HlsStateCell = Arc<tokio::sync::Mutex<HlsDownloadState>>;
type HlsStatesMap = Arc<tokio::sync::Mutex<HashMap<String, HlsStateCell>>>;
type TaskCancelsMap = Arc<tokio::sync::Mutex<HashMap<String, CancellationToken>>>;
type PendingResumes = Arc<tokio::sync::Mutex<HashSet<String>>>;
type InFlightTasks = Arc<tokio::sync::Mutex<HashSet<String>>>;

struct WorkerHandles {
    task_cancels: TaskCancelsMap,
    pending_resumes: PendingResumes,
    in_flight: InFlightTasks,
    hls_states: HlsStatesMap,
}

#[derive(Clone)]
pub struct WorkerConfig {
    pub data_dir: PathBuf,
    pub media_dir: PathBuf,
    pub max_concurrency: u32,
    pub user_agent: Option<String>,
    pub default_quality_label: Option<String>,
    pub ffmpeg: Arc<dyn FfmpegLocator>,
    pub task_event_tx: Option<mpsc::Sender<TaskEvent>>,
}

fn now_ms() -> i64 {
    std::time::SystemTime::now()
        .duration_since(std::time::UNIX_EPOCH)
        .map(|d| d.as_millis() as i64)
        .unwrap_or(0)
}

fn emit_task_event(config: &WorkerConfig, kind: TaskEventKind, task: Option<DownloadTask>) {
    if let Some(tx) = &config.task_event_tx {
        let _ = tx.send(TaskEvent {
            kind,
            task,
            log: None,
        });
    }
}

fn sanitize_url_for_log(url: &str) -> String {
    url::Url::parse(url)
        .map(|parsed| {
            let host = parsed.host_str().unwrap_or("");
            format!("{}://{}{}", parsed.scheme(), host, parsed.path())
        })
        .unwrap_or_else(|_| url.split('?').next().unwrap_or(url).to_string())
}

fn should_emit_segment_milestone(done: u64, total: u64) -> bool {
    done == 1 || done == total || done.is_multiple_of(10)
}

fn emit_download_log(config: &WorkerConfig, task_id: &str, message: impl Into<String>) {
    if let Some(tx) = &config.task_event_tx {
        let _ = tx.send(TaskEvent {
            kind: TaskEventKind::Log,
            task: None,
            log: Some(DownloadLogEntry {
                task_id: task_id.to_string(),
                message: message.into(),
                at_ms: now_ms(),
            }),
        });
    }
}

fn emit_task_updated(config: &WorkerConfig, store: &TaskStore, id: &str) {
    if config.task_event_tx.is_some() {
        if let Ok(task) = store.get(id) {
            emit_task_event(config, TaskEventKind::TaskUpdated, Some(task));
        }
    }
}

fn worker_set_task_status(
    store: &TaskStore,
    config: &WorkerConfig,
    id: &str,
    status: TaskStatus,
    error_message: Option<&str>,
) -> Result<(), EngineError> {
    store.set_task_status(id, status, error_message)?;
    emit_task_updated(config, store, id);
    Ok(())
}

fn worker_update_progress(
    store: &TaskStore,
    config: &WorkerConfig,
    id: &str,
    progress_bytes: u64,
    total_bytes: Option<u64>,
    status: TaskStatus,
) -> Result<(), EngineError> {
    store.update_progress(id, progress_bytes, total_bytes, status)?;
    emit_task_updated(config, store, id);
    Ok(())
}

pub enum DownloadCommand {
    Configure {
        media_dir: PathBuf,
        max_concurrency: u32,
        user_agent: Option<String>,
        default_quality_label: Option<String>,
        ack: mpsc::Sender<()>,
    },
    Pause {
        task_id: String,
    },
    Resume {
        task_id: String,
    },
    Cancel {
        task_id: String,
    },
    Stop {
        ack: mpsc::Sender<()>,
    },
}

enum TaskRunOutcome {
    Success,
    Cancelled,
    Failed(EngineError),
    DiskFull,
}

pub async fn run_worker(config: WorkerConfig, cmd_rx: mpsc::Receiver<DownloadCommand>) {
    let mut config = Arc::new(config);
    let scheduler = Arc::new(tokio::sync::Mutex::new(Scheduler::new(
        config.max_concurrency,
    )));
    let active = Arc::new(AtomicUsize::new(0));
    let task_cancels: TaskCancelsMap = Arc::new(tokio::sync::Mutex::new(HashMap::new()));
    let pending_resumes: PendingResumes = Arc::new(tokio::sync::Mutex::new(HashSet::new()));
    let in_flight: InFlightTasks = Arc::new(tokio::sync::Mutex::new(HashSet::new()));
    let hls_states: HlsStatesMap = Arc::new(tokio::sync::Mutex::new(HashMap::new()));
    let mut shutdown_ack: Option<mpsc::Sender<()>> = None;
    let mut stopping = false;

    loop {
        while let Ok(cmd) = cmd_rx.try_recv() {
            match cmd {
                DownloadCommand::Configure {
                    media_dir,
                    max_concurrency,
                    user_agent,
                    default_quality_label,
                    ack,
                } => {
                    // Running tasks retain their own snapshot until they finish.
                    let next = Arc::make_mut(&mut config);
                    next.media_dir = media_dir;
                    next.user_agent = user_agent;
                    next.default_quality_label = default_quality_label;
                    next.max_concurrency = max_concurrency;
                    scheduler.lock().await.set_max_concurrency(max_concurrency);
                    let _ = ack.send(());
                }
                DownloadCommand::Pause { task_id } => {
                    let tasks_path = config.data_dir.join("tasks.db");
                    if let Ok(store) = TaskStore::open(&tasks_path) {
                        if let Ok(task) = store.get(&task_id) {
                            if task.status == TaskStatus::Running {
                                let _ = worker_set_task_status(
                                    &store,
                                    &config,
                                    &task_id,
                                    TaskStatus::Paused,
                                    None,
                                );
                                if let Some(token) = task_cancels.lock().await.get(&task_id) {
                                    token.cancel();
                                }
                            }
                        }
                    }
                }
                DownloadCommand::Resume { task_id } => {
                    if in_flight.lock().await.contains(&task_id) {
                        pending_resumes.lock().await.insert(task_id);
                    } else {
                        let tasks_path = config.data_dir.join("tasks.db");
                        if let Ok(store) = TaskStore::open(&tasks_path) {
                            let _ = worker_set_task_status(
                                &store,
                                &config,
                                &task_id,
                                TaskStatus::Queued,
                                None,
                            );
                        }
                    }
                }
                DownloadCommand::Cancel { task_id } => {
                    pending_resumes.lock().await.remove(&task_id);
                    if let Some(token) = task_cancels.lock().await.remove(&task_id) {
                        token.cancel();
                    }
                    let tasks_path = config.data_dir.join("tasks.db");
                    if let Ok(store) = TaskStore::open(&tasks_path) {
                        let _ = worker_set_task_status(
                            &store,
                            &config,
                            &task_id,
                            TaskStatus::Cancelled,
                            None,
                        );
                        if let Ok(task) = store.get(&task_id) {
                            cleanup_temp_dir(&config.media_dir, &task.id);
                        }
                    }
                }
                DownloadCommand::Stop { ack } => {
                    stopping = true;
                    pending_resumes.lock().await.clear();
                    shutdown_ack = Some(ack);
                    let tasks_path = config.data_dir.join("tasks.db");
                    if let Ok(store) = TaskStore::open(&tasks_path) {
                        if let Ok(all) = store.list_all() {
                            for task in all {
                                if task.status == TaskStatus::Running {
                                    let _ = worker_set_task_status(
                                        &store,
                                        &config,
                                        &task.id,
                                        TaskStatus::Paused,
                                        None,
                                    );
                                }
                            }
                        }
                    }
                    let tokens: Vec<CancellationToken> =
                        task_cancels.lock().await.drain().map(|(_, t)| t).collect();
                    for token in tokens {
                        token.cancel();
                    }
                }
            }
        }

        if stopping {
            if active.load(Ordering::SeqCst) != 0 {
                tokio::time::sleep(Duration::from_millis(50)).await;
                continue;
            }
            if let Some(ack) = shutdown_ack.take() {
                let _ = ack.send(());
            }
            emit_task_event(&config, TaskEventKind::WorkerStopped, None);
            break;
        }

        let tasks_path = config.data_dir.join("tasks.db");
        let slots = if let Ok(store) = TaskStore::open(&tasks_path) {
            let running = store.count_running_downloads().unwrap_or(0);
            let sched = scheduler.lock().await;
            sched.available_slots(running)
        } else {
            0
        };

        if slots > 0 {
            if let Ok(store) = TaskStore::open(&tasks_path) {
                let running = store.count_running_downloads().unwrap_or(0);
                let sched = scheduler.lock().await;
                if let Ok(runnable) = sched.pick_next(&store, running, slots) {
                    for task in runnable {
                        if in_flight.lock().await.contains(&task.id) {
                            continue;
                        }
                        in_flight.lock().await.insert(task.id.clone());
                        let token = CancellationToken::new();
                        task_cancels
                            .lock()
                            .await
                            .insert(task.id.clone(), token.clone());

                        if let Err(e) = worker_set_task_status(
                            &store,
                            &config,
                            &task.id,
                            TaskStatus::Running,
                            None,
                        ) {
                            emit_download_log(&config, &task.id, format!("标记运行中失败: {e}"));
                            task_cancels.lock().await.remove(&task.id);
                            in_flight.lock().await.remove(&task.id);
                            continue;
                        }
                        if let Some(parent_id) = &task.parent_id {
                            let _ = store.sync_parent_status(parent_id);
                        }

                        active.fetch_add(1, Ordering::SeqCst);
                        let cfg = config.clone();
                        let scheduler_ref = scheduler.clone();
                        let active_ref = active.clone();
                        let handles = WorkerHandles {
                            task_cancels: task_cancels.clone(),
                            pending_resumes: pending_resumes.clone(),
                            in_flight: in_flight.clone(),
                            hls_states: hls_states.clone(),
                        };

                        let cfg_for_task = Arc::clone(&cfg);
                        tokio::spawn(async move {
                            let outcome = run_one_task(
                                cfg_for_task,
                                &task,
                                token,
                                handles.hls_states.clone(),
                            )
                            .await;
                            handle_outcome(&cfg, &task, outcome, scheduler_ref, handles).await;
                            active_ref.fetch_sub(1, Ordering::SeqCst);
                        });
                    }
                }
            }
        }

        tokio::time::sleep(Duration::from_millis(50)).await;
    }
}

async fn handle_outcome(
    config: &WorkerConfig,
    task: &DownloadTask,
    outcome: TaskRunOutcome,
    scheduler: Arc<tokio::sync::Mutex<Scheduler>>,
    handles: WorkerHandles,
) {
    let tasks_path = config.data_dir.join("tasks.db");
    let mut save_checkpoint = false;

    if let Ok(store) = TaskStore::open(&tasks_path) {
        match outcome {
            TaskRunOutcome::Success => {}
            TaskRunOutcome::Cancelled => {
                if let Ok(current) = store.get(&task.id) {
                    match current.status {
                        TaskStatus::Cancelled => {
                            cleanup_temp_dir(&config.media_dir, &task.id);
                        }
                        TaskStatus::Paused | TaskStatus::Queued | TaskStatus::Running => {
                            // Running：Pause/Cancel 命令可能尚未把状态写入 DB（与 handle_outcome 竞态）。
                            save_checkpoint = true;
                        }
                        TaskStatus::Completed => {
                            // Success 路径已收尾；避免把 Completed 误标为 Cancelled 并二次清理。
                        }
                        _ => {
                            let _ = worker_set_task_status(
                                &store,
                                config,
                                &task.id,
                                TaskStatus::Cancelled,
                                None,
                            );
                            cleanup_temp_dir(&config.media_dir, &task.id);
                        }
                    }
                }
            }
            TaskRunOutcome::DiskFull => {
                scheduler.lock().await.pause_globally();
                let _ = worker_set_task_status(&store, config, &task.id, TaskStatus::Paused, None);
            }
            TaskRunOutcome::Failed(err) => {
                let msg = err.to_string();
                emit_download_log(config, &task.id, format!("失败：{}", msg));
                let _ = save_failure_checkpoint(config, task, &handles.hls_states).await;
                let _ = store.mark_failed(&task.id, &msg);
            }
        }

        if let Some(parent_id) = &task.parent_id {
            let _ = store.sync_parent_status(parent_id);
        }
        // complete_download and mark_failed update SQLite directly. Publish
        // after parent synchronization so both lists see the final state.
        if let Ok(current) = store.get(&task.id) {
            if matches!(current.status, TaskStatus::Completed | TaskStatus::Failed) {
                emit_task_event(config, TaskEventKind::TaskUpdated, Some(current));
            }
        }
    }

    if save_checkpoint {
        let _ = save_interrupt_checkpoint(config, task, &handles.hls_states).await;
    }

    finish_task_handles(config, &task.id, &handles).await;
}

async fn finish_task_handles(config: &WorkerConfig, task_id: &str, handles: &WorkerHandles) {
    handles.task_cancels.lock().await.remove(task_id);
    handles.in_flight.lock().await.remove(task_id);
    handles.hls_states.lock().await.remove(task_id);
    if handles.pending_resumes.lock().await.remove(task_id) {
        let tasks_path = config.data_dir.join("tasks.db");
        if let Ok(store) = TaskStore::open(&tasks_path) {
            let _ = worker_set_task_status(&store, config, task_id, TaskStatus::Queued, None);
        }
    }
}

async fn run_one_task(
    config: Arc<WorkerConfig>,
    task: &DownloadTask,
    cancel: CancellationToken,
    hls_states: HlsStatesMap,
) -> TaskRunOutcome {
    if cancel.is_cancelled() {
        return TaskRunOutcome::Cancelled;
    }

    let tasks_path = config.data_dir.join("tasks.db");
    let library_path = config.data_dir.join("library.db");
    let mut tasks = match TaskStore::open(&tasks_path) {
        Ok(s) => s,
        Err(e) => return TaskRunOutcome::Failed(e),
    };
    let library = match LibraryStore::open(&library_path) {
        Ok(s) => s,
        Err(e) => return TaskRunOutcome::Failed(e),
    };

    let checkpoint = match tasks.load_checkpoint(&task.id) {
        Ok(cp) => cp,
        Err(e) => return TaskRunOutcome::Failed(e),
    };

    let temp_dir = config.media_dir.join(".dl").join(&task.id);
    if let Err(e) = std::fs::create_dir_all(&temp_dir) {
        return TaskRunOutcome::Failed(EngineError::from(e));
    }

    let download_referer = task
        .referer
        .clone()
        .or_else(|| Some(task.source_url.clone()));

    let http = match HttpClient::new(config.user_agent.as_deref()) {
        Ok(c) => c
            .with_cancellation(cancel.clone())
            .with_auth(task.cookie_header.clone(), download_referer.clone()),
        Err(e) => return TaskRunOutcome::Failed(e),
    };

    let quality = task
        .quality_label
        .as_deref()
        .or(config.default_quality_label.as_deref());

    let resolve_opts = ResolveOptions {
        cookies: task.cookie_header.clone(),
        referer: download_referer.clone(),
        page_url: task.referer.clone(),
    };
    let media_url = if let Some(url) = task.resolved_media_url.clone() {
        url
    } else {
        match resolve_media_url(&http, &task.source_url, &resolve_opts).await {
            Ok(url) => {
                if crate::resolve::source_is_web_page(&task.source_url) {
                    if let Err(e) = tasks.set_resolved_media_url(&task.id, &url) {
                        return TaskRunOutcome::Failed(e);
                    }
                }
                url
            }
            Err(_) if cancel.is_cancelled() => return TaskRunOutcome::Cancelled,
            Err(_) => {
                if let Err(e) = worker_set_task_status(
                    &tasks,
                    config.as_ref(),
                    &task.id,
                    TaskStatus::NeedsSniff,
                    Some("needs_sniff"),
                ) {
                    return TaskRunOutcome::Failed(e);
                }
                if let Some(parent_id) = &task.parent_id {
                    let _ = tasks.sync_parent_status(parent_id);
                }
                cleanup_temp_dir(&config.media_dir, &task.id);
                return TaskRunOutcome::Success;
            }
        }
    };

    emit_download_log(
        config.as_ref(),
        &task.id,
        format!("开始下载：{}", task.title),
    );
    emit_download_log(
        config.as_ref(),
        &task.id,
        format!("媒体地址：{}", sanitize_url_for_log(&media_url)),
    );

    let output_path = config.media_dir.join(output_filename_for(task, &media_url));
    let download_result = if is_hls_url(&media_url) {
        let ffmpeg = match config.ffmpeg.resolve() {
            Ok(p) => p,
            Err(e) => return TaskRunOutcome::Failed(e),
        };
        emit_download_log(config.as_ref(), &task.id, "HLS：获取播放列表…");
        let hls_state = Arc::new(tokio::sync::Mutex::new(HlsDownloadState::default()));
        hls_states
            .lock()
            .await
            .insert(task.id.clone(), hls_state.clone());
        let tasks_path = config.data_dir.join("tasks.db");
        let config_ref = Arc::clone(&config);
        let task_id = task.id.clone();
        let on_stage_log: crate::download::hls::HlsStageLogCallback = Arc::new({
            let config_ref = Arc::clone(&config_ref);
            let task_id = task_id.clone();
            move |message| emit_download_log(config_ref.as_ref(), &task_id, message)
        });
        let on_segment_progress: crate::download::hls::SegmentProgressCallback =
            Arc::new(move |done, total| {
                if !should_emit_segment_milestone(done, total) {
                    return;
                }
                if let Ok(store) = TaskStore::open(&tasks_path) {
                    let _ = worker_update_progress(
                        &store,
                        config_ref.as_ref(),
                        &task_id,
                        done,
                        Some(total),
                        TaskStatus::Running,
                    );
                }
                emit_download_log(
                    config_ref.as_ref(),
                    &task_id,
                    format!("HLS：分片 {}/{}", done, total),
                );
            });
        let ctx = HlsContext {
            http: &http,
            temp_dir: &temp_dir,
            ffmpeg: &ffmpeg,
            on_segment_progress: Some(on_segment_progress),
            on_stage_log: Some(on_stage_log),
        };
        download_hls_to_mp4(
            &ctx,
            &media_url,
            &output_path,
            quality,
            checkpoint,
            Some(hls_state),
        )
        .await
        .map(|p| (p, 0u64))
    } else {
        emit_download_log(config.as_ref(), &task.id, "直链：开始下载…");
        let ctx = Mp4Context {
            http: &http,
            temp_dir: &temp_dir,
        };
        download_mp4_reporting(&ctx, &media_url, &output_path, checkpoint, |done, total| {
            if !cancel.is_cancelled() {
                let mut sample = task.clone();
                sample.status = TaskStatus::Running;
                sample.progress_bytes = done;
                sample.total_bytes = total;
                sample.updated_at_ms = now_ms();
                emit_task_event(config.as_ref(), TaskEventKind::TaskUpdated, Some(sample));
            }
        })
        .await
    };

    if cancel.is_cancelled() {
        let _ = save_interrupt_checkpoint_if_paused(config.as_ref(), task, &hls_states).await;
        return TaskRunOutcome::Cancelled;
    }

    match download_result {
        Ok((final_path, _bytes)) => {
            if let Err(err) = validate_download_output(&final_path, is_hls_url(&media_url)) {
                let _ = tasks.mark_failed(&task.id, err.to_string().as_str());
                let _ = std::fs::remove_file(&final_path);
                cleanup_temp_dir(&config.media_dir, &task.id);
                return TaskRunOutcome::Success;
            }

            let current = match tasks.get(&task.id) {
                Ok(t) => t,
                Err(e) => return TaskRunOutcome::Failed(e),
            };
            if current.status == TaskStatus::Paused {
                let _ = save_interrupt_checkpoint(config.as_ref(), task, &hls_states).await;
                return TaskRunOutcome::Cancelled;
            }
            if current.status != TaskStatus::Running {
                return TaskRunOutcome::Cancelled;
            }

            let path_str = final_path.to_string_lossy().into_owned();
            let library_item_id = if let Some(id) = current.library_item_id.clone() {
                id
            } else {
                let poster_url = resolve_poster_url_for_ingest(task, &tasks);
                let user_agent = config.user_agent.as_deref();
                let ingest_result = if let Some(parent_id) = &task.parent_id {
                    let parent = match tasks.get(parent_id) {
                        Ok(p) => p,
                        Err(e) => return TaskRunOutcome::Failed(e),
                    };
                    let episode_index = task.episode_index.unwrap_or(1);
                    ingest::register_completed_episode_with_poster(
                        &library,
                        &config.media_dir,
                        &parent.title,
                        task.season,
                        episode_index,
                        &task.title,
                        final_path.to_str().unwrap_or_default(),
                        Some(&task.source_url),
                        poster_url.as_deref(),
                        user_agent,
                    )
                } else {
                    ingest::register_completed_single_with_poster(
                        &library,
                        &config.media_dir,
                        &task.title,
                        final_path.to_str().unwrap_or_default(),
                        Some(&task.source_url),
                        poster_url.as_deref(),
                        user_agent,
                    )
                };

                match ingest_result {
                    Ok((item, _episode)) => {
                        if let Err(e) = tasks.set_library_item_id(&task.id, &item.id) {
                            return TaskRunOutcome::Failed(e);
                        }
                        item.id
                    }
                    Err(e) => return TaskRunOutcome::Failed(e),
                }
            };

            let current = match tasks.get(&task.id) {
                Ok(t) => t,
                Err(e) => return TaskRunOutcome::Failed(e),
            };
            if current.status == TaskStatus::Paused {
                let _ = save_interrupt_checkpoint(config.as_ref(), task, &hls_states).await;
                return TaskRunOutcome::Cancelled;
            }
            if current.status != TaskStatus::Running {
                return TaskRunOutcome::Cancelled;
            }
            if cancel.is_cancelled() {
                let _ =
                    save_interrupt_checkpoint_if_paused(config.as_ref(), task, &hls_states).await;
                return TaskRunOutcome::Cancelled;
            }
            let current = match tasks.get(&task.id) {
                Ok(t) => t,
                Err(e) => return TaskRunOutcome::Failed(e),
            };
            if current.status == TaskStatus::Paused || cancel.is_cancelled() {
                let _ = save_interrupt_checkpoint(config.as_ref(), task, &hls_states).await;
                return TaskRunOutcome::Cancelled;
            }
            if current.status != TaskStatus::Running {
                return TaskRunOutcome::Cancelled;
            }
            if let Err(e) = tasks.complete_download(&task.id, &path_str, &library_item_id) {
                return TaskRunOutcome::Failed(e);
            }
            cleanup_download_temp_if_terminal(config.as_ref(), &task.id);
            emit_download_log(config.as_ref(), &task.id, "下载完成");
            TaskRunOutcome::Success
        }
        Err(e) => {
            if cancel.is_cancelled() {
                let _ =
                    save_interrupt_checkpoint_if_paused(config.as_ref(), task, &hls_states).await;
                TaskRunOutcome::Cancelled
            } else {
                classify_error(e)
            }
        }
    }
}

async fn save_interrupt_checkpoint_if_paused(
    config: &WorkerConfig,
    task: &DownloadTask,
    hls_states: &HlsStatesMap,
) -> Result<(), EngineError> {
    let tasks_path = config.data_dir.join("tasks.db");
    let should_save = TaskStore::open(&tasks_path)?
        .get(&task.id)
        .map(|t| matches!(t.status, TaskStatus::Paused | TaskStatus::Queued))
        .unwrap_or(false);
    if should_save {
        save_interrupt_checkpoint(config, task, hls_states).await?;
    }
    Ok(())
}

async fn save_failure_checkpoint(
    config: &WorkerConfig,
    task: &DownloadTask,
    hls_states: &HlsStatesMap,
) -> Result<(), EngineError> {
    persist_download_checkpoint(config, task, hls_states, None).await
}

async fn save_interrupt_checkpoint(
    config: &WorkerConfig,
    task: &DownloadTask,
    hls_states: &HlsStatesMap,
) -> Result<(), EngineError> {
    persist_download_checkpoint(config, task, hls_states, Some(TaskStatus::Paused)).await
}

async fn persist_download_checkpoint(
    config: &WorkerConfig,
    task: &DownloadTask,
    hls_states: &HlsStatesMap,
    interrupt_status: Option<TaskStatus>,
) -> Result<(), EngineError> {
    let mut store = TaskStore::open(&config.data_dir.join("tasks.db"))?;

    let state = hls_states.lock().await.get(&task.id).cloned();
    if let Some(state) = state {
        let snapshot = state.lock().await;
        if let Some(checkpoint) = snapshot.to_checkpoint() {
            let progress = snapshot.segments_done.len() as u64;
            store.save_checkpoint(&task.id, &checkpoint)?;
            if let Some(status) = interrupt_status {
                let total_bytes = store.get(&task.id)?.total_bytes;
                worker_update_progress(&store, config, &task.id, progress, total_bytes, status)?;
            }
        }
        return Ok(());
    }

    // Static page resolution can change the container after the task was scheduled.
    let current = store.get(&task.id)?;
    if !is_hls_url(
        current
            .resolved_media_url
            .as_deref()
            .unwrap_or(&current.source_url),
    ) {
        let temp_dir = config.media_dir.join(".dl").join(&task.id);
        let output_path = config.media_dir.join(output_filename(&current));
        let part = mp4_part_path(&temp_dir, &output_path);
        let (checkpoint_part, bytes_done) = if part.is_file() {
            (part.clone(), std::fs::metadata(&part)?.len())
        } else if output_path.is_file() {
            (output_path.clone(), std::fs::metadata(&output_path)?.len())
        } else {
            return Ok(());
        };

        if bytes_done == 0 {
            return Ok(());
        }

        let checkpoint = Checkpoint {
            version: 1,
            body: CheckpointBody::Mp4 {
                temp_dir: temp_dir.to_string_lossy().into_owned(),
                part_path: checkpoint_part.to_string_lossy().into_owned(),
                bytes_done,
            },
        };
        store.save_checkpoint(&task.id, &checkpoint)?;
        if let Some(status) = interrupt_status {
            let total_bytes = store.get(&task.id)?.total_bytes;
            worker_update_progress(&store, config, &task.id, bytes_done, total_bytes, status)?;
        }
    }

    Ok(())
}

fn resolve_poster_url_for_ingest(task: &DownloadTask, tasks: &TaskStore) -> Option<String> {
    task.poster_url.clone().or_else(|| {
        task.parent_id
            .as_ref()
            .and_then(|parent_id| tasks.get(parent_id).ok().and_then(|p| p.poster_url.clone()))
    })
}

fn classify_error(err: EngineError) -> TaskRunOutcome {
    if is_disk_full(&err) {
        TaskRunOutcome::DiskFull
    } else if err.to_string().contains("cancelled") {
        TaskRunOutcome::Cancelled
    } else {
        TaskRunOutcome::Failed(err)
    }
}

fn is_disk_full(err: &EngineError) -> bool {
    match err {
        EngineError::Io(e) => e.kind() == io::ErrorKind::StorageFull,
        _ => false,
    }
}

fn looks_like_html(bytes: &[u8]) -> bool {
    bytes
        .iter()
        .find(|b| !b.is_ascii_whitespace())
        .is_some_and(|b| *b == b'<')
}

fn output_contains_ftyp(bytes: &[u8]) -> bool {
    bytes.windows(4).any(|window| window == b"ftyp")
}

fn validate_download_output(path: &Path, is_hls: bool) -> Result<(), EngineError> {
    use std::io::Read;

    let file_len = std::fs::metadata(path)?.len();
    const HEAD_READ_MAX: u64 = 64 * 1024;
    let read_len = file_len.min(HEAD_READ_MAX) as usize;
    let mut head = vec![0u8; read_len];
    let mut file = std::fs::File::open(path)?;
    file.read_exact(&mut head)?;

    if looks_like_html(&head) {
        return Err(EngineError::Message("invalid_media".into()));
    }
    if path.extension().is_some_and(|ext| ext == "webm") {
        // EBML signature, WebM DocType and a Segment, in that order.
        let valid = head.starts_with(b"\x1a\x45\xdf\xa3")
            && head
                .windows(7)
                .position(|w| w == b"\x42\x82\x84webm")
                .is_some_and(|i| head[i + 7..].windows(4).any(|w| w == b"\x18\x53\x80\x67"));
        return if valid {
            Ok(())
        } else {
            Err(EngineError::Message("invalid_media".into()))
        };
    }
    if is_hls {
        if !output_contains_ftyp(&head) {
            return Err(EngineError::Message("invalid_media".into()));
        }
        return Ok(());
    }
    if file_len < MIN_VALID_MP4_BYTES {
        return Err(EngineError::Message("invalid_media".into()));
    }
    if !output_contains_ftyp(&head) {
        return Err(EngineError::Message("invalid_media".into()));
    }
    Ok(())
}

fn cleanup_temp_dir(media_dir: &Path, task_id: &str) {
    let temp = media_dir.join(".dl").join(task_id);
    if temp.exists() {
        if let Err(e) = std::fs::remove_dir_all(&temp) {
            eprintln!("failed to remove download temp dir {}: {e}", temp.display());
        }
    }
}

fn cleanup_download_temp_if_terminal(config: &WorkerConfig, task_id: &str) {
    let tasks_path = config.data_dir.join("tasks.db");
    if let Ok(store) = TaskStore::open(&tasks_path) {
        if let Ok(task) = store.get(task_id) {
            if matches!(task.status, TaskStatus::Paused | TaskStatus::Queued) {
                return;
            }
        }
    }
    cleanup_temp_dir(&config.media_dir, task_id);
}

pub(crate) fn cleanup_download_temp(media_dir: &Path, task_id: &str) {
    cleanup_temp_dir(media_dir, task_id);
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::download::paths::{output_filename, sanitize_filename};
    use crate::tasks::TaskStore;

    #[test]
    fn sanitize_url_for_log_strips_query() {
        let sanitized =
            sanitize_url_for_log("https://cdn.example.com/path/master.m3u8?token=secret&expires=1");
        assert_eq!(sanitized, "https://cdn.example.com/path/master.m3u8");
    }

    #[test]
    fn should_emit_segment_milestone_on_first_last_and_every_tenth() {
        assert!(should_emit_segment_milestone(1, 120));
        assert!(should_emit_segment_milestone(10, 120));
        assert!(should_emit_segment_milestone(120, 120));
        assert!(!should_emit_segment_milestone(5, 120));
    }

    #[test]
    fn sanitize_filename_truncates_and_replaces() {
        assert_eq!(sanitize_filename("Hello World!"), "Hello_World_");
        let long = "a".repeat(200);
        assert_eq!(sanitize_filename(&long).len(), 120);
    }

    #[test]
    fn classify_error_maps_storage_full_and_cancelled() {
        let disk_full = EngineError::Io(io::Error::new(io::ErrorKind::StorageFull, "full"));
        assert!(matches!(
            classify_error(disk_full),
            TaskRunOutcome::DiskFull
        ));

        let cancelled = EngineError::Message("download cancelled".into());
        assert!(matches!(
            classify_error(cancelled),
            TaskRunOutcome::Cancelled
        ));
    }

    #[test]
    fn signed_media_webm_requires_webm_header() {
        let dir = tempfile::tempdir().unwrap();
        let path = dir.path().join("clip.webm");
        let mut data = b"\x1a\x45\xdf\xa3\x87\x42\x82\x84webm\x18\x53\x80\x67".to_vec();
        data.resize(65536, 0);
        std::fs::write(&path, &data).unwrap();
        validate_download_output(&path, false).unwrap();
        data[8..12].copy_from_slice(b"ftyp");
        std::fs::write(&path, &data).unwrap();
        assert!(validate_download_output(&path, false).is_err());
    }

    #[test]
    fn validate_download_output_rejects_html_and_tiny_mp4() {
        let dir = tempfile::tempdir().unwrap();
        let html_path = dir.path().join("fake.mp4");
        std::fs::write(&html_path, b"<html><body>error</body></html>").unwrap();
        let err = validate_download_output(&html_path, false).unwrap_err();
        assert_eq!(err.to_string(), "invalid_media");

        let tiny_path = dir.path().join("tiny.mp4");
        std::fs::write(&tiny_path, b"ftyp").unwrap();
        let err = validate_download_output(&tiny_path, false).unwrap_err();
        assert_eq!(err.to_string(), "invalid_media");
    }

    #[test]
    fn resolve_poster_url_inherits_from_parent_task() {
        let dir = tempfile::tempdir().unwrap();
        let store = TaskStore::open(&dir.path().join("tasks.db")).unwrap();
        let parent_id = "parent-1".to_string();
        store
            .upsert(&DownloadTask {
                id: parent_id.clone(),
                parent_id: None,
                season: Some(1),
                title: "Series".into(),
                source_url: String::new(),
                quality_label: None,
                status: TaskStatus::Completed,
                progress_bytes: 0,
                total_bytes: None,
                error_message: None,
                output_path: None,
                library_item_id: None,
                episode_index: None,
                created_at_ms: 1,
                updated_at_ms: 1,
                cookie_header: None,
                referer: None,
                resolved_media_url: None,
                poster_url: Some("https://example.com/p.jpg".into()),
            })
            .unwrap();
        let child = DownloadTask {
            id: "child-1".into(),
            parent_id: Some(parent_id),
            season: Some(1),
            title: "Ep1".into(),
            source_url: "https://example.com/1.mp4".into(),
            quality_label: None,
            status: TaskStatus::Queued,
            progress_bytes: 0,
            total_bytes: None,
            error_message: None,
            output_path: None,
            library_item_id: None,
            episode_index: Some(1),
            created_at_ms: 2,
            updated_at_ms: 2,
            cookie_header: None,
            referer: None,
            resolved_media_url: None,
            poster_url: None,
        };
        assert_eq!(
            resolve_poster_url_for_ingest(&child, &store).as_deref(),
            Some("https://example.com/p.jpg")
        );
    }

    #[test]
    fn output_filename_for_series_episode() {
        let task = DownloadTask {
            id: "c1".into(),
            parent_id: Some("p".into()),
            season: Some(1),
            title: "第1集".into(),
            source_url: "https://ex/1.m3u8".into(),
            quality_label: None,
            status: TaskStatus::Queued,
            progress_bytes: 0,
            total_bytes: None,
            error_message: None,
            output_path: None,
            library_item_id: None,
            episode_index: Some(3),
            created_at_ms: 1,
            updated_at_ms: 1,
            cookie_header: None,
            referer: None,
            resolved_media_url: None,
            poster_url: None,
        };
        let name = output_filename(&task);
        let mut other = task.clone();
        other.id = "c2".into();
        assert_ne!(name, output_filename(&other));
        assert!(name.ends_with(".mp4"));
        assert!(sanitize_filename(&format!("X{}", "中".repeat(50))).len() <= 120);
    }
}
