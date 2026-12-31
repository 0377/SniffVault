use std::collections::HashMap;

use crate::types::{MediaKind, ResourceCandidate};

pub(crate) fn normalize_sniff_url(url: &str) -> Option<String> {
    let mut parsed = url::Url::parse(url).ok()?;
    parsed.set_fragment(None);
    Some(parsed.into())
}

pub(crate) fn dedup_candidates(candidates: Vec<ResourceCandidate>) -> Vec<ResourceCandidate> {
    let mut by_key: HashMap<String, usize> = HashMap::new();
    let mut ordered: Vec<ResourceCandidate> = Vec::new();
    for candidate in candidates {
        let Some(key) = normalize_sniff_url(&candidate.url) else {
            continue;
        };
        match by_key.get(&key) {
            None => {
                by_key.insert(key, ordered.len());
                ordered.push(candidate);
            }
            Some(&index) if prefer_kind(&candidate.kind, &ordered[index].kind) => {
                ordered[index] = candidate;
            }
            Some(_) => {}
        }
    }
    ordered
}

fn prefer_kind(new: &MediaKind, existing: &MediaKind) -> bool {
    matches!((new, existing), (MediaKind::Hls, MediaKind::Mp4))
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::types::ResourceCandidate;

    #[test]
    fn dedup_removes_fragment_and_prefers_hls() {
        let a = ResourceCandidate {
            id: "1".into(),
            url: "https://X/Stream.m3u8#t=1".into(),
            title: None,
            kind: MediaKind::Mp4,
            quality: None,
            page_url: None,
        };
        let b = ResourceCandidate {
            id: "2".into(),
            url: "https://x/Stream.m3u8".into(),
            title: None,
            kind: MediaKind::Hls,
            quality: None,
            page_url: None,
        };
        let out = dedup_candidates(vec![a, b]);
        assert_eq!(out.len(), 1);
        assert_eq!(out[0].kind, MediaKind::Hls);
    }
}
