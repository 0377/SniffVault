use crate::types::MediaKind;

pub(crate) fn classify_media_url(url: &str) -> Option<MediaKind> {
    let parsed = url::Url::parse(url).ok()?;
    if !matches!(parsed.scheme(), "http" | "https") {
        return None;
    }
    let (_, extension) = parsed.path().rsplit_once('.')?;
    match extension.to_ascii_lowercase().as_str() {
        "m3u8" => Some(MediaKind::Hls),
        "mp4" => Some(MediaKind::Mp4),
        "webm" => Some(MediaKind::Webm),
        _ => None,
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn classify_m3u8_and_mp4() {
        assert_eq!(
            classify_media_url("https://x/v/master.m3u8"),
            Some(MediaKind::Hls)
        );
        assert_eq!(
            classify_media_url("https://x/v/clip.mp4?token=1"),
            Some(MediaKind::Mp4)
        );
        assert_eq!(classify_media_url("https://x/page.html"), None);
    }
}
