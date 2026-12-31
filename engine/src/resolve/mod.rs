mod html;
mod media;

mod fetch;

use reqwest::StatusCode;

use crate::download::hls::playlist::list_master_variants;
use crate::download::http::HttpClient;
use crate::error::EngineError;
use crate::types::{MediaKind, Quality, ResolveOptions, ResolveOutcome, ResolveUrlResult};

use crate::sniff::classify_media_url;
use html::{extract_episode_list, extract_poster_url, pick_preferred_media_url, scan_media_urls};
use media::{candidates_from_m3u8_body, make_candidate, ResolveMediaResult};

pub(crate) async fn resolve_url(
    http: &HttpClient,
    url: &str,
    opts: ResolveOptions,
) -> Result<ResolveUrlResult, EngineError> {
    let page_url = opts.page_url.clone().or_else(|| Some(url.to_string()));
    let page_url_ref = page_url.as_deref();
    let default_title = page_url_ref
        .and_then(crate::lan::safe_title)
        .unwrap_or_default();

    match classify_media_url(url) {
        Some(kind @ (MediaKind::Mp4 | MediaKind::Webm)) => {
            return Ok(resolve_result(
                ResolveOutcome::Single(make_candidate(url.to_string(), kind, None, page_url_ref)),
                None,
            ));
        }
        Some(MediaKind::Hls) => {
            let (status, body, final_url) = fetch::fetch_playlist_or_page(http, url, &opts).await?;
            if is_auth_required(status) {
                return Ok(resolve_result(
                    ResolveOutcome::NeedsBrowser {
                        reason: "auth_required".into(),
                    },
                    None,
                ));
            }
            ensure_fetch_success(status)?;
            let result = candidates_from_m3u8_body(&body, &final_url, url, page_url_ref)?;
            return Ok(resolve_result(map_media_result(result), None));
        }
        _ => {}
    }

    let (status, html, final_url) = fetch::fetch_playlist_or_page(http, url, &opts).await?;
    let poster_url = extract_poster_url(&html, &final_url);
    if is_auth_required(status) {
        return Ok(resolve_result(
            ResolveOutcome::NeedsBrowser {
                reason: "auth_required".into(),
            },
            poster_url,
        ));
    }
    ensure_fetch_success(status)?;

    if let Some(episode_list) = extract_episode_list(&html, &final_url, default_title) {
        return Ok(resolve_result(
            ResolveOutcome::EpisodeList(episode_list),
            poster_url,
        ));
    }

    let media_urls = scan_media_urls(&html, &final_url);
    if media_urls.is_empty() {
        return Ok(resolve_result(
            ResolveOutcome::NeedsBrowser {
                reason: "no_media_found".into(),
            },
            poster_url,
        ));
    }

    let candidates: Vec<_> = media_urls
        .into_iter()
        .filter_map(|media_url| {
            let kind = classify_media_url(&media_url)?;
            Some(make_candidate(media_url, kind, None, page_url_ref))
        })
        .collect();

    if candidates.len() == 1 {
        Ok(resolve_result(
            ResolveOutcome::Single(candidates[0].clone()),
            poster_url,
        ))
    } else {
        Ok(resolve_result(
            ResolveOutcome::Candidates(candidates),
            poster_url,
        ))
    }
}

pub(crate) fn source_is_web_page(url: &str) -> bool {
    classify_media_url(url).is_none()
}

pub(crate) async fn resolve_media_url(
    http: &HttpClient,
    url: &str,
    opts: &ResolveOptions,
) -> Result<String, EngineError> {
    if !source_is_web_page(url) {
        return Ok(url.to_string());
    }

    let (status, html, final_url) = fetch::fetch_playlist_or_page(http, url, opts).await?;
    if is_auth_required(status) {
        return Err(EngineError::Message("auth_required".into()));
    }
    ensure_fetch_success(status)?;

    let media_urls = scan_media_urls(&html, &final_url);
    pick_preferred_media_url(&media_urls)
        .ok_or_else(|| EngineError::Message("no media found in page".into()))
}

pub(crate) async fn resolve_qualities(
    http: &HttpClient,
    media_url: &str,
    opts: ResolveOptions,
) -> Result<Vec<Quality>, EngineError> {
    if !is_hls_url(media_url) {
        return Err(EngineError::InvalidArg("not an m3u8 URL".into()));
    }

    let (status, body, final_url) = fetch::fetch_playlist_or_page(http, media_url, &opts).await?;
    if is_auth_required(status) {
        return Err(EngineError::Message("auth_required".into()));
    }
    ensure_fetch_success(status)?;

    let variants = list_master_variants(&body, &final_url)?;
    Ok(variants.into_iter().map(|(_, quality)| quality).collect())
}

fn is_auth_required(status: StatusCode) -> bool {
    status == StatusCode::UNAUTHORIZED || status == StatusCode::FORBIDDEN
}

fn http_status_error(status: StatusCode) -> EngineError {
    EngineError::Message(format!("http error: status {}", status.as_u16()))
}

fn ensure_fetch_success(status: StatusCode) -> Result<(), EngineError> {
    if is_auth_required(status) || status.is_success() {
        Ok(())
    } else {
        Err(http_status_error(status))
    }
}

fn resolve_result(outcome: ResolveOutcome, poster_url: Option<String>) -> ResolveUrlResult {
    ResolveUrlResult {
        outcome,
        poster_url,
    }
}

pub(crate) fn extract_poster_url_from_page(html: &str, base_url: &str) -> Option<String> {
    extract_poster_url(html, base_url)
}

fn map_media_result(result: ResolveMediaResult) -> ResolveOutcome {
    match result {
        ResolveMediaResult::Single(candidate) => ResolveOutcome::Single(candidate),
        ResolveMediaResult::Candidates(candidates) => ResolveOutcome::Candidates(candidates),
    }
}

pub(crate) fn is_hls_url(url: &str) -> bool {
    classify_media_url(url) == Some(MediaKind::Hls)
}

#[cfg(test)]
mod pipeline_tests {
    use super::*;
    use crate::download::http::HttpClient;

    #[tokio::test]
    async fn direct_mp4_returns_single_without_network() {
        let http = HttpClient::new(None).unwrap();
        let result = resolve_url(
            &http,
            "https://cdn.example/clip.mp4",
            ResolveOptions::default(),
        )
        .await
        .unwrap();
        assert!(matches!(result.outcome, ResolveOutcome::Single(_)));
        assert!(result.poster_url.is_none());
    }

    #[tokio::test]
    async fn resolve_media_url_from_player_page_fixture() {
        use axum::{routing::get, Router};
        use tokio::net::TcpListener;

        async fn player_page() -> &'static str {
            include_str!("../../tests/fixtures/html/player_page.html")
        }

        let listener = TcpListener::bind("127.0.0.1:0").await.unwrap();
        let addr = listener.local_addr().unwrap();
        let handle = tokio::spawn(async move {
            axum::serve(listener, Router::new().route("/player", get(player_page)))
                .await
                .unwrap();
        });

        let http = HttpClient::new(None).unwrap();
        let page_url = format!("http://{addr}/player");
        let media_url = resolve_media_url(&http, &page_url, &ResolveOptions::default())
            .await
            .unwrap();
        assert!(media_url.ends_with("/sample.mp4"));
        handle.abort();
    }

    #[tokio::test]
    async fn resolve_media_url_returns_direct_url_unchanged() {
        let http = HttpClient::new(None).unwrap();
        let url = "https://cdn.example/clip.m3u8";
        let media_url = resolve_media_url(&http, url, &ResolveOptions::default())
            .await
            .unwrap();
        assert_eq!(media_url, url);
    }

    #[tokio::test]
    async fn empty_html_page_returns_needs_browser() {
        use axum::{routing::get, Router};
        use tokio::net::TcpListener;

        async fn empty_page() -> &'static str {
            "<html><body>no media</body></html>"
        }

        let listener = TcpListener::bind("127.0.0.1:0").await.unwrap();
        let addr = listener.local_addr().unwrap();
        let handle = tokio::spawn(async move {
            axum::serve(listener, Router::new().route("/empty", get(empty_page)))
                .await
                .unwrap();
        });

        let http = HttpClient::new(None).unwrap();
        let url = format!("http://{addr}/empty");
        let result = resolve_url(&http, &url, ResolveOptions::default())
            .await
            .unwrap();
        assert!(matches!(
            result.outcome,
            ResolveOutcome::NeedsBrowser { reason } if reason == "no_media_found"
        ));
        assert!(result.poster_url.is_none());
        handle.abort();
    }
}
