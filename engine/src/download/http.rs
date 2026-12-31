use reqwest::{Client, Response, StatusCode};
use std::time::Duration;
use tokio_util::sync::CancellationToken;

use crate::error::EngineError;

#[cfg_attr(not(test), allow(dead_code))]
const MAX_ATTEMPTS: u32 = 4;
#[cfg_attr(not(test), allow(dead_code))]
const RETRY_DELAY: Duration = Duration::from_millis(50);

pub(crate) const MAX_PAGE_BYTES: usize = 8 * 1024 * 1024;

pub(crate) struct PageFetchOptions {
    pub cookies: Option<String>,
    pub referer: Option<String>,
}

#[derive(Clone)]
#[cfg_attr(not(test), allow(dead_code))]
pub(crate) struct HttpClient {
    client: Client,
    cancel: CancellationToken,
    cookies: Option<String>,
    referer: Option<String>,
}

#[cfg_attr(not(test), allow(dead_code))]
impl HttpClient {
    pub fn new(user_agent: Option<&str>) -> Result<Self, EngineError> {
        let mut builder = Client::builder()
            .connect_timeout(Duration::from_secs(30))
            .read_timeout(Duration::from_secs(30))
            .redirect(reqwest::redirect::Policy::none());
        if let Some(ua) = user_agent {
            builder = builder.user_agent(ua);
        }
        let client = builder.build()?;
        Ok(Self {
            client,
            cancel: CancellationToken::new(),
            cookies: None,
            referer: None,
        })
    }

    pub fn with_cancellation(mut self, token: CancellationToken) -> Self {
        self.cancel = token;
        self
    }

    pub fn with_auth(mut self, cookies: Option<String>, referer: Option<String>) -> Self {
        self.cookies = cookies;
        self.referer = referer;
        self
    }

    pub(crate) async fn interruptible<T>(
        &self,
        operation: impl std::future::Future<Output = reqwest::Result<T>>,
    ) -> Result<T, EngineError> {
        tokio::select! {
            biased;
            _ = self.cancel.cancelled() => Err(EngineError::Message("download cancelled".into())),
            result = operation => Ok(result?),
        }
    }

    // All requests here are GET/HEAD. Rebuild each hop so credentials cannot
    // survive a change of scheme, host or effective port.
    async fn send_scoped(
        &self,
        builder: reqwest::RequestBuilder,
        cookies: Option<&str>,
        referer: Option<&str>,
    ) -> Result<Response, EngineError> {
        let template = builder.build()?;
        let mut target = template.url().clone();
        let origin = match referer {
            Some(page) => url::Url::parse(page).ok().map(|url| url.origin()),
            None => Some(target.origin()),
        };
        let mut allowed = true;
        let mut headers = template.headers().clone();
        for _ in 0..=10 {
            if self.cancel.is_cancelled() {
                return Err(EngineError::Message("download cancelled".into()));
            }
            allowed &= origin.as_ref() == Some(&target.origin());
            // reqwest converts explicit URL userinfo to an Authorization header.
            // Keep range requests intact but never copy credentials to another origin.
            if target.origin() != template.url().origin() {
                headers.remove(reqwest::header::AUTHORIZATION);
            }
            let mut request = self
                .client
                .request(template.method().clone(), target.clone())
                .headers(headers.clone());
            if allowed {
                if let Some(value) = cookies {
                    request = request.header(reqwest::header::COOKIE, value);
                }
                if let Some(value) = referer {
                    request = request.header(reqwest::header::REFERER, value);
                }
            }
            let response = self.interruptible(request.send()).await?;
            if !matches!(response.status().as_u16(), 301 | 302 | 303 | 307 | 308) {
                return Ok(response);
            }
            target = response
                .headers()
                .get(reqwest::header::LOCATION)
                .and_then(|h| h.to_str().ok())
                .and_then(|s| target.join(s).ok())
                .filter(|url| {
                    matches!(url.scheme(), "http" | "https")
                        && url.username().is_empty()
                        && url.password().is_none()
                })
                .ok_or_else(|| EngineError::Message("invalid redirect".into()))?;
        }
        Err(EngineError::Message("too many redirects".into()))
    }

    async fn send_media(&self, request: reqwest::RequestBuilder) -> Result<Response, EngineError> {
        self.send_scoped(request, self.cookies.as_deref(), self.referer.as_deref())
            .await
    }

    async fn read_document(&self, mut response: Response) -> Result<String, EngineError> {
        let mut body = Vec::new();
        while let Some(chunk) = self.interruptible(response.chunk()).await? {
            if chunk.len() > MAX_PAGE_BYTES - body.len() {
                return Err(EngineError::InvalidArg(
                    "page body exceeds 8MB limit".into(),
                ));
            }
            body.extend_from_slice(&chunk);
        }
        String::from_utf8(body)
            .map_err(|_| EngineError::InvalidArg("page body is not valid utf-8".into()))
    }

    pub(crate) async fn get_playlist(&self, url: &str) -> Result<(String, String), EngineError> {
        let response = self
            .execute_with_retry(|| self.send_media(self.client.get(url)))
            .await?;
        Ok((
            response.url().to_string(),
            self.read_document(response).await?,
        ))
    }

    #[cfg(test)]
    async fn get_text(&self, url: &str) -> Result<String, EngineError> {
        Ok(self.get_playlist(url).await?.1)
    }

    pub async fn get_page_text(
        &self,
        url: &str,
        opts: &PageFetchOptions,
    ) -> Result<(StatusCode, String, String), EngineError> {
        let mut attempts = 0u32;
        loop {
            if self.cancel.is_cancelled() {
                return Err(EngineError::Message("download cancelled".into()));
            }

            match self
                .send_scoped(
                    self.client.get(url),
                    opts.cookies.as_deref(),
                    opts.referer.as_deref(),
                )
                .await
            {
                Ok(response) => {
                    let status = response.status();
                    if status.is_server_error() {
                        attempts += 1;
                        if attempts >= MAX_ATTEMPTS {
                            return Err(response.error_for_status().unwrap_err().into());
                        }
                        tokio::time::sleep(RETRY_DELAY).await;
                        continue;
                    }
                    let final_url = response.url().to_string();
                    return Ok((status, self.read_document(response).await?, final_url));
                }
                Err(engine_err) => {
                    if is_retryable(&engine_err) {
                        attempts += 1;
                        if attempts >= MAX_ATTEMPTS {
                            return Err(engine_err);
                        }
                        tokio::time::sleep(RETRY_DELAY).await;
                        continue;
                    }
                    return Err(engine_err);
                }
            }
        }
    }

    pub async fn get_bytes(&self, url: &str) -> Result<Vec<u8>, EngineError> {
        let response = self
            .execute_with_retry(|| self.send_media(self.client.get(url)))
            .await?;
        Ok(self.interruptible(response.bytes()).await?.to_vec())
    }

    pub async fn get_range(
        &self,
        url: &str,
        start: u64,
        end: Option<u64>,
    ) -> Result<Vec<u8>, EngineError> {
        let range_value = match end {
            Some(end) => format!("bytes={start}-{end}"),
            None => format!("bytes={start}-"),
        };
        let response = self
            .execute_with_retry(|| {
                self.send_media(
                    self.client
                        .get(url)
                        .header(reqwest::header::RANGE, range_value.clone()),
                )
            })
            .await?;
        Ok(response.bytes().await?.to_vec())
    }

    #[cfg(test)]
    pub async fn head_size_and_ranges(
        &self,
        url: &str,
    ) -> Result<(Option<u64>, bool), EngineError> {
        let response = self
            .execute_with_retry(|| self.send_media(self.client.head(url)))
            .await?;
        let size = response
            .headers()
            .get(reqwest::header::CONTENT_LENGTH)
            .and_then(|value| value.to_str().ok())
            .and_then(|value| value.parse().ok());
        let supports_ranges = response
            .headers()
            .get(reqwest::header::ACCEPT_RANGES)
            .and_then(|value| value.to_str().ok())
            .is_some_and(|value| value.eq_ignore_ascii_case("bytes"));
        Ok((size, supports_ranges))
    }

    pub(crate) async fn get_stream(&self, url: &str) -> Result<Response, EngineError> {
        self.execute_with_retry(|| {
            self.send_media(
                self.client
                    .get(url)
                    .header(reqwest::header::ACCEPT_ENCODING, "identity"),
            )
        })
        .await
    }

    pub(crate) async fn get_stream_range(
        &self,
        url: &str,
        start: u64,
    ) -> Result<Response, EngineError> {
        let range_value = format!("bytes={start}-");
        self.execute_with_retry(|| {
            self.send_media(
                self.client
                    .get(url)
                    .header(reqwest::header::ACCEPT_ENCODING, "identity")
                    .header(reqwest::header::RANGE, range_value.clone()),
            )
        })
        .await
    }

    async fn execute_with_retry<F, Fut>(&self, mut send: F) -> Result<Response, EngineError>
    where
        F: FnMut() -> Fut,
        Fut: std::future::Future<Output = Result<Response, EngineError>>,
    {
        let mut attempts = 0u32;
        loop {
            if self.cancel.is_cancelled() {
                return Err(EngineError::Message("download cancelled".into()));
            }

            match send().await {
                Ok(response) => {
                    let status = response.status();
                    if status.is_client_error() {
                        return Err(response.error_for_status().unwrap_err().into());
                    }
                    if status.is_server_error() {
                        attempts += 1;
                        if attempts >= MAX_ATTEMPTS {
                            return Err(response.error_for_status().unwrap_err().into());
                        }
                        tokio::time::sleep(RETRY_DELAY).await;
                        continue;
                    }
                    return Ok(response);
                }
                Err(engine_err) => {
                    if is_retryable(&engine_err) {
                        attempts += 1;
                        if attempts >= MAX_ATTEMPTS {
                            return Err(engine_err);
                        }
                        tokio::time::sleep(RETRY_DELAY).await;
                        continue;
                    }
                    return Err(engine_err);
                }
            }
        }
    }
}

#[cfg_attr(not(test), allow(dead_code))]
fn is_retryable(err: &EngineError) -> bool {
    match err {
        EngineError::Http(err) => {
            if err.is_timeout() || err.is_connect() || err.is_request() {
                return true;
            }
            err.status().is_some_and(|status| status.is_server_error())
        }
        _ => false,
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use axum::{
        extract::State,
        http::{HeaderMap, StatusCode},
        response::IntoResponse,
        routing::{get, head},
        Router,
    };
    use std::sync::{
        atomic::{AtomicUsize, Ordering},
        Arc,
    };
    use tokio::net::TcpListener;

    struct ServerGuard(tokio::task::JoinHandle<()>);

    impl Drop for ServerGuard {
        fn drop(&mut self) {
            self.0.abort();
        }
    }

    #[derive(Clone)]
    struct HitCounter(Arc<AtomicUsize>);

    async fn spawn_server(router: Router) -> (String, ServerGuard) {
        let listener = TcpListener::bind("127.0.0.1:0").await.unwrap();
        let addr = listener.local_addr().unwrap();
        let base_url = format!("http://{addr}");
        let handle = tokio::spawn(async move {
            axum::serve(listener, router).await.unwrap();
        });
        (base_url, ServerGuard(handle))
    }

    async fn text_handler() -> &'static str {
        "hello-http"
    }

    async fn bytes_handler() -> &'static [u8] {
        b"byte-payload"
    }

    async fn range_handler(headers: HeaderMap) -> impl IntoResponse {
        let body = b"0123456789";
        if let Some(range) = headers.get("range").and_then(|value| value.to_str().ok()) {
            if range == "bytes=2-5" {
                return (StatusCode::PARTIAL_CONTENT, &body[2..=5]);
            }
        }
        (StatusCode::OK, body.as_slice())
    }

    async fn head_handler() -> impl IntoResponse {
        (
            StatusCode::OK,
            [
                (reqwest::header::CONTENT_LENGTH, "42"),
                (reqwest::header::ACCEPT_RANGES, "bytes"),
            ],
        )
    }

    async fn not_found_handler(State(counter): State<HitCounter>) -> StatusCode {
        counter.0.fetch_add(1, Ordering::SeqCst);
        StatusCode::NOT_FOUND
    }

    async fn flaky_handler(State(counter): State<HitCounter>) -> impl IntoResponse {
        let attempt = counter.0.fetch_add(1, Ordering::SeqCst);
        if attempt < 2 {
            return (StatusCode::SERVICE_UNAVAILABLE, "retry me");
        }
        (StatusCode::OK, "recovered")
    }

    #[tokio::test]
    async fn get_text_returns_body() {
        let (base_url, _guard) =
            spawn_server(Router::new().route("/text", get(text_handler))).await;
        let client = HttpClient::new(None).unwrap();

        let text = client.get_text(&format!("{base_url}/text")).await.unwrap();

        assert_eq!(text, "hello-http");
    }

    #[tokio::test]
    async fn get_bytes_returns_payload() {
        let (base_url, _guard) =
            spawn_server(Router::new().route("/bytes", get(bytes_handler))).await;
        let client = HttpClient::new(None).unwrap();

        let bytes = client
            .get_bytes(&format!("{base_url}/bytes"))
            .await
            .unwrap();

        assert_eq!(bytes, b"byte-payload");
    }

    #[tokio::test]
    async fn get_range_returns_partial_content() {
        let (base_url, _guard) =
            spawn_server(Router::new().route("/range", get(range_handler))).await;
        let client = HttpClient::new(None).unwrap();

        let bytes = client
            .get_range(&format!("{base_url}/range"), 2, Some(5))
            .await
            .unwrap();

        assert_eq!(bytes, b"2345");
    }

    #[tokio::test]
    async fn head_size_and_ranges_reads_headers() {
        let (base_url, _guard) =
            spawn_server(Router::new().route("/head", head(head_handler))).await;
        let client = HttpClient::new(None).unwrap();

        let (size, supports_ranges) = client
            .head_size_and_ranges(&format!("{base_url}/head"))
            .await
            .unwrap();

        assert_eq!(size, Some(42));
        assert!(supports_ranges);
    }

    #[tokio::test]
    async fn client_error_is_not_retried() {
        let counter = HitCounter(Arc::new(AtomicUsize::new(0)));
        let (base_url, _guard) = spawn_server(
            Router::new()
                .route("/missing", get(not_found_handler))
                .with_state(counter.clone()),
        )
        .await;
        let client = HttpClient::new(None).unwrap();

        let err = client
            .get_text(&format!("{base_url}/missing"))
            .await
            .unwrap_err();

        assert!(matches!(err, EngineError::Http(_)));
        assert_eq!(counter.0.load(Ordering::SeqCst), 1);
    }

    #[tokio::test]
    async fn server_error_is_retried() {
        let counter = HitCounter(Arc::new(AtomicUsize::new(0)));
        let (base_url, _guard) = spawn_server(
            Router::new()
                .route("/flaky", get(flaky_handler))
                .with_state(counter.clone()),
        )
        .await;
        let client = HttpClient::new(None).unwrap();

        let text = client.get_text(&format!("{base_url}/flaky")).await.unwrap();

        assert_eq!(text, "recovered");
        assert_eq!(counter.0.load(Ordering::SeqCst), 3);
    }

    #[tokio::test]
    async fn get_stream_returns_successful_response() {
        let (base_url, _guard) =
            spawn_server(Router::new().route("/text", get(text_handler))).await;
        let client = HttpClient::new(None).unwrap();

        let response = client
            .get_stream(&format!("{base_url}/text"))
            .await
            .unwrap();

        assert_eq!(response.status(), StatusCode::OK);
        assert_eq!(response.text().await.unwrap(), "hello-http");
    }

    #[tokio::test]
    async fn cancellation_stops_retry_loop() {
        let counter = HitCounter(Arc::new(AtomicUsize::new(0)));
        let (base_url, _guard) = spawn_server(
            Router::new()
                .route("/flaky", get(flaky_handler))
                .with_state(counter.clone()),
        )
        .await;
        let token = CancellationToken::new();
        let client = HttpClient::new(None)
            .unwrap()
            .with_cancellation(token.clone());
        token.cancel();

        let err = client
            .get_text(&format!("{base_url}/flaky"))
            .await
            .unwrap_err();

        assert!(matches!(err, EngineError::Message(_)));
        assert_eq!(counter.0.load(Ordering::SeqCst), 0);
    }

    async fn auth_handler(headers: HeaderMap) -> impl IntoResponse {
        if headers
            .get("cookie")
            .and_then(|v| v.to_str().ok())
            .is_some_and(|v| v.contains("sid=ok"))
        {
            return (StatusCode::OK, "authenticated-body");
        }
        (StatusCode::FORBIDDEN, "forbidden")
    }

    async fn gzip_page_handler() -> impl IntoResponse {
        use flate2::write::GzEncoder;
        use flate2::Compression;
        use std::io::Write;

        let html = "<html><body>gzip-page</body></html>";
        let mut encoder = GzEncoder::new(Vec::new(), Compression::default());
        encoder.write_all(html.as_bytes()).unwrap();
        let body = encoder.finish().unwrap();
        (
            StatusCode::OK,
            [
                (reqwest::header::CONTENT_ENCODING, "gzip"),
                (reqwest::header::CONTENT_TYPE, "text/html; charset=utf-8"),
            ],
            body,
        )
    }

    #[tokio::test]
    async fn get_page_text_decodes_gzip_body() {
        let (base_url, _guard) =
            spawn_server(Router::new().route("/gzip", get(gzip_page_handler))).await;
        let client = HttpClient::new(None).unwrap();
        let (status, body, _) = client
            .get_page_text(
                &format!("{base_url}/gzip"),
                &PageFetchOptions {
                    cookies: None,
                    referer: None,
                },
            )
            .await
            .unwrap();
        assert_eq!(status, StatusCode::OK);
        assert_eq!(body, "<html><body>gzip-page</body></html>");
    }

    #[tokio::test]
    async fn get_page_text_sends_cookie_and_returns_status() {
        let (base_url, _guard) =
            spawn_server(Router::new().route("/auth", get(auth_handler))).await;
        let client = HttpClient::new(None).unwrap();
        let (status, body, _) = client
            .get_page_text(
                &format!("{base_url}/auth"),
                &PageFetchOptions {
                    cookies: Some("sid=ok".into()),
                    referer: None,
                },
            )
            .await
            .unwrap();
        assert_eq!(status, StatusCode::OK);
        assert_eq!(body, "authenticated-body");
    }

    #[tokio::test]
    async fn get_page_text_without_cookie_gets_forbidden() {
        let (base_url, _guard) =
            spawn_server(Router::new().route("/auth", get(auth_handler))).await;
        let client = HttpClient::new(None).unwrap();
        let (status, _, _) = client
            .get_page_text(
                &format!("{base_url}/auth"),
                &PageFetchOptions {
                    cookies: None,
                    referer: None,
                },
            )
            .await
            .unwrap();
        assert_eq!(status, StatusCode::FORBIDDEN);
    }

    async fn huge_body_handler() -> impl IntoResponse {
        (StatusCode::OK, vec![0u8; MAX_PAGE_BYTES + 1])
    }

    async fn referer_handler(headers: HeaderMap) -> impl IntoResponse {
        let referer = headers
            .get("referer")
            .and_then(|v| v.to_str().ok())
            .unwrap_or("none")
            .to_string();
        (StatusCode::OK, referer)
    }

    async fn page_flaky_handler(State(counter): State<HitCounter>) -> impl IntoResponse {
        let attempt = counter.0.fetch_add(1, Ordering::SeqCst);
        if attempt < 2 {
            return (StatusCode::SERVICE_UNAVAILABLE, "retry me");
        }
        (StatusCode::OK, "page-recovered")
    }

    async fn redirect_chain_handler(uri: axum::http::Uri) -> axum::response::Response {
        let depth = uri
            .query()
            .and_then(|q| q.strip_prefix("d="))
            .and_then(|s| s.parse::<u32>().ok())
            .unwrap_or(0);
        if depth >= 12 {
            return (StatusCode::OK, "done").into_response();
        }
        let next = depth + 1;
        (
            StatusCode::TEMPORARY_REDIRECT,
            [(reqwest::header::LOCATION, format!("/chain?d={next}"))],
        )
            .into_response()
    }

    #[tokio::test]
    async fn recovery_cancel_interrupts_active_page_request() {
        let ready = Arc::new(tokio::sync::Notify::new());
        let signal = ready.clone();
        let (base, _guard) = spawn_server(Router::new().route(
            "/slow",
            get(move || async move {
                signal.notify_one();
                std::future::pending::<String>().await
            }),
        ))
        .await;
        let token = CancellationToken::new();
        let client = HttpClient::new(None)
            .unwrap()
            .with_cancellation(token.clone());
        let request = tokio::spawn(async move {
            client
                .get_page_text(
                    &format!("{base}/slow"),
                    &PageFetchOptions {
                        cookies: None,
                        referer: None,
                    },
                )
                .await
        });
        tokio::time::timeout(Duration::from_secs(3), ready.notified())
            .await
            .unwrap();
        token.cancel();
        let result = tokio::time::timeout(Duration::from_secs(1), request)
            .await
            .expect("cancelled request still waiting")
            .unwrap();
        assert!(result.unwrap_err().to_string().contains("cancelled"));
    }

    #[tokio::test]
    async fn get_page_text_rejects_body_over_8mb() {
        let (base_url, _guard) =
            spawn_server(Router::new().route("/huge", get(huge_body_handler))).await;
        let client = HttpClient::new(None).unwrap();
        let err = client
            .get_page_text(
                &format!("{base_url}/huge"),
                &PageFetchOptions {
                    cookies: None,
                    referer: None,
                },
            )
            .await
            .unwrap_err();
        assert!(matches!(err, EngineError::InvalidArg(_)));
    }

    #[tokio::test]
    async fn get_page_text_sends_referer_header() {
        let (base_url, _guard) =
            spawn_server(Router::new().route("/referer", get(referer_handler))).await;
        let client = HttpClient::new(None).unwrap();
        let (status, body, _) = client
            .get_page_text(
                &format!("{base_url}/referer"),
                &PageFetchOptions {
                    cookies: None,
                    referer: Some(format!("{base_url}/page")),
                },
            )
            .await
            .unwrap();
        assert_eq!(status, StatusCode::OK);
        assert_eq!(body, format!("{base_url}/page"));
    }

    #[tokio::test]
    async fn get_page_text_retries_server_errors() {
        let counter = HitCounter(Arc::new(AtomicUsize::new(0)));
        let (base_url, _guard) = spawn_server(
            Router::new()
                .route("/page-flaky", get(page_flaky_handler))
                .with_state(counter.clone()),
        )
        .await;
        let client = HttpClient::new(None).unwrap();
        let (status, body, _) = client
            .get_page_text(
                &format!("{base_url}/page-flaky"),
                &PageFetchOptions {
                    cookies: None,
                    referer: None,
                },
            )
            .await
            .unwrap();
        assert_eq!(status, StatusCode::OK);
        assert_eq!(body, "page-recovered");
        assert_eq!(counter.0.load(Ordering::SeqCst), 3);
    }

    #[tokio::test]
    async fn get_page_text_rejects_redirect_chain_over_limit() {
        let (base_url, _guard) =
            spawn_server(Router::new().route("/chain", get(redirect_chain_handler))).await;
        let client = HttpClient::new(None).unwrap();
        let err = client
            .get_page_text(
                &format!("{base_url}/chain"),
                &PageFetchOptions {
                    cookies: None,
                    referer: None,
                },
            )
            .await
            .unwrap_err();
        assert_eq!(err.to_string(), "too many redirects");
    }

    #[tokio::test]
    async fn get_page_text_cancellation_stops_fetch() {
        let counter = HitCounter(Arc::new(AtomicUsize::new(0)));
        let (base_url, _guard) = spawn_server(
            Router::new()
                .route("/page-flaky", get(page_flaky_handler))
                .with_state(counter.clone()),
        )
        .await;
        let token = CancellationToken::new();
        let client = HttpClient::new(None)
            .unwrap()
            .with_cancellation(token.clone());
        token.cancel();
        let err = client
            .get_page_text(
                &format!("{base_url}/page-flaky"),
                &PageFetchOptions {
                    cookies: None,
                    referer: None,
                },
            )
            .await
            .unwrap_err();
        assert!(matches!(err, EngineError::Message(_)));
        assert_eq!(counter.0.load(Ordering::SeqCst), 0);
    }

    async fn cookie_handler(headers: HeaderMap) -> impl IntoResponse {
        let cookie = headers
            .get("cookie")
            .and_then(|v| v.to_str().ok())
            .unwrap_or("")
            .to_string();
        (StatusCode::OK, cookie)
    }

    #[tokio::test]
    async fn get_stream_sends_client_auth() {
        let (base_url, _guard) = spawn_server(Router::new().route("/v", get(cookie_handler))).await;
        let client = HttpClient::new(None)
            .unwrap()
            .with_auth(Some("sid=ok".into()), Some(format!("{base_url}/page")));
        let response = client.get_stream(&format!("{base_url}/v")).await.unwrap();
        let body = response.text().await.unwrap();
        assert_eq!(body, "sid=ok");
    }

    #[tokio::test]
    async fn credentials_follow_only_the_page_origin() {
        async fn echo(h: HeaderMap) -> String {
            if h.contains_key("authorization") {
                return "unexpected credentials".into();
            }
            format!("{}:{}", h.contains_key("cookie"), h.contains_key("referer"))
        }
        let (target, _target_guard) = spawn_server(Router::new().route("/v", get(echo))).await;
        let dest = format!("{target}/v");
        let redirect = dest.clone();
        let (page, _page_guard) = spawn_server(Router::new().route("/v", get(echo)).route(
            "/go",
            get(move || async move { axum::response::Redirect::temporary(&redirect) }),
        ))
        .await;
        let url = format!("{page}/go").replace("http://", "http://fixture:example@");
        let clean = HttpClient::new(None).unwrap();
        assert_eq!(clean.get_text(&url).await.unwrap(), "false:false");
        let cookies = Some("sid=test".to_string());
        let referer = Some(format!("{page}/index?token=test"));
        let client = HttpClient::new(None)
            .unwrap()
            .with_auth(cookies.clone(), referer.clone());
        assert_eq!(
            client.get_text(&format!("{page}/v")).await.unwrap(),
            "true:true"
        );
        assert_eq!(client.get_text(&dest).await.unwrap(), "false:false");
        assert_eq!(
            client.get_text(&format!("{page}/go")).await.unwrap(),
            "false:false"
        );
        assert_eq!(
            client
                .get_page_text(&dest, &PageFetchOptions { cookies, referer })
                .await
                .unwrap()
                .1,
            "false:false"
        );
    }

    #[tokio::test]
    async fn get_stream_without_auth_sends_no_cookie() {
        let (base_url, _guard) = spawn_server(Router::new().route("/v", get(cookie_handler))).await;
        let client = HttpClient::new(None).unwrap();
        let response = client.get_stream(&format!("{base_url}/v")).await.unwrap();
        let body = response.text().await.unwrap();
        assert_eq!(body, "");
    }
}
