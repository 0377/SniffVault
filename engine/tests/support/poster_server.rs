use std::io::{Read, Write};
use std::net::{TcpListener, TcpStream};
use std::path::{Path, PathBuf};
use std::thread;
use std::time::{Duration, Instant};

pub fn spawn_file_server_for(
    timeout: Duration,
    root: PathBuf,
    max_requests: usize,
) -> (String, thread::JoinHandle<()>) {
    let listener = TcpListener::bind("127.0.0.1:0").unwrap();
    let port = listener.local_addr().unwrap().port();
    let handle = thread::spawn(move || {
        listener.set_nonblocking(true).ok();
        let deadline = Instant::now() + timeout;
        let mut served = 0usize;
        while Instant::now() < deadline && served < max_requests {
            match listener.accept() {
                Ok((mut stream, _)) => {
                    serve_one_request(&mut stream, &root);
                    served += 1;
                }
                Err(e) if e.kind() == std::io::ErrorKind::WouldBlock => {
                    thread::sleep(Duration::from_millis(5));
                }
                Err(_) => break,
            }
        }
    });
    (format!("127.0.0.1:{port}"), handle)
}

fn serve_one_request(stream: &mut TcpStream, root: &Path) {
    // Accepted sockets can inherit nonblocking mode on Windows.
    stream.set_nonblocking(false).unwrap();
    stream
        .set_read_timeout(Some(Duration::from_secs(3)))
        .unwrap();
    let mut header = Vec::new();
    let mut chunk = [0u8; 1024];
    while !header.windows(4).any(|w| w == b"\r\n\r\n") {
        if header.len() > 16384 {
            return;
        }
        match stream.read(&mut chunk) {
            Ok(0) | Err(_) => return,
            Ok(n) => header.extend_from_slice(&chunk[..n]),
        }
    }
    let req = String::from_utf8_lossy(&header);
    let path = req
        .lines()
        .next()
        .and_then(|line| line.split_whitespace().nth(1))
        .unwrap_or("/");
    let rel = path.trim_start_matches('/');
    let file_path = root.join(rel);
    if !file_path.is_file() {
        let _ = stream.write_all(b"HTTP/1.1 404 Not Found\r\nConnection: close\r\n\r\n");
        return;
    }
    let body = std::fs::read(&file_path).unwrap();
    let ct = if rel.ends_with(".png") {
        "image/png"
    } else if rel.ends_with(".webp") {
        "image/webp"
    } else {
        "image/jpeg"
    };
    let response = format!(
        "HTTP/1.1 200 OK\r\nContent-Type: {ct}\r\nContent-Length: {}\r\nConnection: close\r\n\r\n",
        body.len()
    );
    let _ = stream.write_all(response.as_bytes());
    let _ = stream.write_all(&body);
}
