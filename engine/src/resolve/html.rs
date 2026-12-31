use std::collections::HashSet;
use std::sync::OnceLock;

use regex::Regex;
use url::Url;

use crate::types::{Episode, EpisodeList};

pub(crate) fn parse_episode_index(text: &str, href: &str) -> Option<u32> {
    if let Some(caps) = ep_text_re().captures(text) {
        if let Some(index) = caps.get(1) {
            if let Ok(n) = index.as_str().parse::<u32>() {
                return Some(n);
            }
        }
    }

    for re in href_index_res() {
        if let Some(caps) = re.captures(href) {
            if let Some(index) = caps.get(1) {
                if let Ok(n) = index.as_str().parse::<u32>() {
                    return Some(n);
                }
            }
        }
    }

    None
}

pub(crate) fn extract_episode_list(
    html: &str,
    base_url: &str,
    default_title: &str,
) -> Option<EpisodeList> {
    let base = Url::parse(base_url).ok()?;
    let mut seen_urls = HashSet::new();
    let mut seen_indices = HashSet::new();
    let mut episodes = Vec::new();

    for caps in link_re().captures_iter(html) {
        let href = caps.get(1)?.as_str();
        let text = caps.get(2).map(|m| m.as_str()).unwrap_or_default().trim();

        if is_blacklisted_href(href) {
            continue;
        }

        let index = match parse_episode_index(text, href) {
            Some(index) => index,
            None => continue,
        };
        if !seen_indices.insert(index) {
            continue;
        }

        let Some(resolved) = resolve_href(href, &base) else {
            continue;
        };
        let Some(canonical) = canonical_url(&resolved) else {
            continue;
        };
        if !seen_urls.insert(canonical) {
            continue;
        }

        episodes.push(Episode {
            index,
            title: text.to_string(),
            url: resolved,
            quality_options: Vec::new(),
        });
    }

    if episodes.len() < 2 {
        return None;
    }

    static TITLE: OnceLock<Regex> = OnceLock::new();
    let title = TITLE
        .get_or_init(|| Regex::new(r"(?is)<title\b[^>]*>([^<]*)</title\s*>").unwrap())
        .captures(html)
        .and_then(|caps| caps.get(1))
        .and_then(|m| crate::lan::safe_title(m.as_str()))
        .unwrap_or(default_title);
    Some(EpisodeList {
        title: title.to_string(),
        season: None,
        episodes,
    })
}

pub(crate) fn scan_media_urls(html: &str, base_url: &str) -> Vec<String> {
    let base = match Url::parse(base_url) {
        Ok(url) => url,
        Err(_) => return Vec::new(),
    };

    let mut seen = HashSet::new();
    let mut urls = Vec::new();

    for caps in media_re().captures_iter(html) {
        let raw = caps.get(1).unwrap_or_else(|| caps.get(0).unwrap()).as_str();
        let Ok(joined) = base.join(&raw.replace("&amp;", "&")) else {
            continue;
        };
        let url = joined.to_string();
        if !super::source_is_web_page(&url) && seen.insert(url.clone()) {
            urls.push(url);
        }
    }

    urls
}

pub(crate) fn pick_preferred_media_url(urls: &[String]) -> Option<String> {
    urls.iter()
        .find(|url| super::is_hls_url(url))
        .or_else(|| urls.first())
        .cloned()
}

pub(crate) fn extract_poster_url(html: &str, base_url: &str) -> Option<String> {
    static META_RE: OnceLock<Regex> = OnceLock::new();
    let re = META_RE.get_or_init(|| {
        Regex::new(
            r#"(?is)<meta\s+[^>]*property\s*=\s*["']og:image["'][^>]*content\s*=\s*["']([^"']+)["'][^>]*>|<meta\s+[^>]*content\s*=\s*["']([^"']+)["'][^>]*property\s*=\s*["']og:image["'][^>]*>"#,
        )
        .unwrap()
    });
    let caps = re.captures(html)?;
    let raw = caps.get(1).or_else(|| caps.get(2))?.as_str().trim();
    if raw.is_empty() {
        return None;
    }
    if raw.starts_with("http://") || raw.starts_with("https://") {
        return Some(raw.to_string());
    }
    let base = Url::parse(base_url).ok()?;
    base.join(raw).ok().map(|u| u.to_string())
}

fn is_blacklisted_href(href: &str) -> bool {
    let trimmed = href.trim();
    if trimmed.is_empty() || trimmed == "#" || trimmed.starts_with('#') {
        return true;
    }
    if trimmed.starts_with("javascript:") {
        return true;
    }

    let path = if trimmed.starts_with("http://") || trimmed.starts_with("https://") {
        Url::parse(trimmed).ok().map(|url| url.path().to_string())
    } else {
        Some(trimmed.to_string())
    };

    matches!(path, Some(ref p) if p.starts_with("/login") || p.starts_with("/search"))
}

fn resolve_href(href: &str, base: &Url) -> Option<String> {
    if href.starts_with("http://") || href.starts_with("https://") {
        return Some(href.to_string());
    }
    base.join(href).ok().map(|url| url.to_string())
}

fn canonical_url(url: &str) -> Option<String> {
    let mut parsed = Url::parse(url).ok()?;
    parsed.set_fragment(None);
    Some(parsed.to_string())
}

fn link_re() -> &'static Regex {
    static RE: OnceLock<Regex> = OnceLock::new();
    RE.get_or_init(|| {
        Regex::new(r#"(?is)<a\s+[^>]*href\s*=\s*["']([^"']+)["'][^>]*>(.*?)</a>"#).unwrap()
    })
}

fn ep_text_re() -> &'static Regex {
    static RE: OnceLock<Regex> = OnceLock::new();
    RE.get_or_init(|| Regex::new(r"第(\d+)集").unwrap())
}

fn href_index_res() -> &'static [Regex] {
    static RES: OnceLock<Vec<Regex>> = OnceLock::new();
    RES.get_or_init(|| {
        [
            r"/ep/(\d+)",
            r"ep[=/](\d+)",
            r"episode[=/](\d+)",
            r"[?&]ep=(\d+)",
        ]
        .into_iter()
        .map(|pattern| Regex::new(pattern).unwrap())
        .collect()
    })
}

fn media_re() -> &'static Regex {
    static RE: OnceLock<Regex> = OnceLock::new();
    RE.get_or_init(|| {
        Regex::new(
            r#"(?i)["']([^\s"'<>]+\.(?:m3u8|mp4|webm)(?:[?#][^\s"'<>]*)?)["']|https?://[^\s"'<>]+"#,
        )
        .unwrap()
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn extract_episode_list_from_fixture_shape() {
        let html = include_str!("../../tests/fixtures/html/series_page.html");
        let list =
            extract_episode_list(html, "http://127.0.0.1/series", "测试剧").expect("episode list");
        assert_eq!(list.title, "测试剧");
        assert_eq!(list.season, None);
        assert_eq!(list.episodes.len(), 3);
        assert_eq!(list.episodes[0].index, 1);
        assert!(list.episodes[0].url.contains("/ep/1"));
        assert!(list.episodes[0].quality_options.is_empty());
    }

    #[test]
    fn signed_media_urls_preserve_queries_and_reject_page_lookalikes() {
        let urls = scan_media_urls(
            r#"<video src="https://cdn.test/A.MP4?sig=Ab%2Fc&amp;id=2"></video>
               <script>var u='../h/list.m3u8?v=HD&key=x+y';</script>
               <a href="/watch?next=a.mp4">page</a>
               <a href="https://cdn.test/v.mp4.html">page</a>"#,
            "https://page.test/series/play",
        );
        assert_eq!(
            urls,
            [
                "https://cdn.test/A.MP4?sig=Ab%2Fc&id=2",
                "https://page.test/h/list.m3u8?v=HD&key=x+y"
            ]
        );
    }

    #[test]
    fn scan_media_urls_finds_m3u8_in_script() {
        let html = include_str!("../../tests/fixtures/html/embedded_m3u8.html");
        let urls = scan_media_urls(html, "http://127.0.0.1/page");
        assert_eq!(urls.len(), 1);
        assert_eq!(urls[0], "http://127.0.0.1/master.m3u8");
    }

    #[test]
    fn parse_episode_index_from_text_and_href() {
        assert_eq!(parse_episode_index("第2集 发展", "/watch"), Some(2));
        assert_eq!(parse_episode_index("开端", "/ep/3"), Some(3));
        assert_eq!(parse_episode_index("unknown", "/login"), None);
    }

    #[test]
    fn extract_episode_list_skips_blacklisted_links() {
        let html = r#"
        <a href="/ep/1">第1集</a>
        <a href="/login">第2集</a>
        <a href="/ep/3">第3集</a>
        "#;
        let list = extract_episode_list(html, "http://example.com/", "剧").expect("episode list");
        assert_eq!(list.episodes.len(), 2);
        assert_eq!(list.episodes[0].index, 1);
        assert_eq!(list.episodes[1].index, 3);
    }

    #[test]
    fn extract_episode_list_skips_unresolvable_links() {
        let html = r#"
        <a href="/ep/1">第1集</a>
        <a href="/ep/2">第2集</a>
        <a href="http://[invalid">第4集</a>
        <a href="/ep/3">第3集</a>
        "#;
        let list = extract_episode_list(html, "http://example.com/", "剧").expect("episode list");
        assert_eq!(list.episodes.len(), 3);
        assert_eq!(list.episodes[0].index, 1);
        assert_eq!(list.episodes[1].index, 2);
        assert_eq!(list.episodes[2].index, 3);
    }

    #[test]
    fn extract_episode_list_requires_at_least_two_episodes() {
        let html = r#"<a href="/ep/1">第1集</a>"#;
        assert!(extract_episode_list(html, "http://example.com/", "剧").is_none());
    }

    #[test]
    fn extract_episode_list_skips_non_episode_links_between_episodes() {
        let html = r#"
        <a href="/promo">APP秒播</a>
        <a href="/ep/1">第1集</a>
        <a href="/ep/2">第2集</a>
        "#;
        let list = extract_episode_list(html, "http://example.com/", "剧").expect("episode list");
        assert_eq!(list.episodes.len(), 2);
    }

    #[test]
    fn extract_episode_list_from_maccms_playlist_fixture() {
        let html = include_str!("../../tests/fixtures/html/maccms_playlist.html");
        let list = extract_episode_list(
            html,
            "https://www.tjtmsb.com/tjtvod/181785.html",
            "花开锦绣",
        )
        .expect("episode list");
        assert!(list.episodes.len() >= 2);
        assert!(list.episodes.iter().any(|ep| ep.index == 1));
        assert!(list.episodes[0].url.contains("tjtplayer/181785"));
    }

    #[test]
    fn pick_preferred_media_url_prefers_m3u8() {
        let urls = vec![
            "https://cdn.example/a.mp4".into(),
            "https://cdn.example/b.m3u8".into(),
        ];
        assert_eq!(
            pick_preferred_media_url(&urls),
            Some("https://cdn.example/b.m3u8".into())
        );
    }

    #[test]
    fn scan_media_urls_deduplicates() {
        let html = r#"
        <script>var a="https://cdn.example.com/v.m3u8";</script>
        <script>var b="https://cdn.example.com/v.m3u8";</script>
        "#;
        let urls = scan_media_urls(html, "http://example.com/page");
        assert_eq!(urls.len(), 1);
    }

    #[test]
    fn extract_poster_url_absolute() {
        let html = include_str!("../../tests/fixtures/html/og_image_absolute.html");
        assert_eq!(
            extract_poster_url(html, "https://example.com/show/1"),
            Some("https://cdn.example.com/poster.jpg".to_string())
        );
    }

    #[test]
    fn extract_poster_url_relative() {
        let html = include_str!("../../tests/fixtures/html/og_image_relative.html");
        assert_eq!(
            extract_poster_url(html, "https://example.com/show/1"),
            Some("https://example.com/images/cover.png".to_string())
        );
    }

    #[test]
    fn extract_poster_url_missing_returns_none() {
        let html = include_str!("../../tests/fixtures/html/no_og_image.html");
        assert_eq!(extract_poster_url(html, "https://example.com/show/1"), None);
    }
}
