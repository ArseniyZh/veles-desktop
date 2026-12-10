use std::{
    fs::{self, OpenOptions},
    io::{BufRead, BufReader, Read, Write},
    net::{TcpListener, TcpStream},
    path::{Path, PathBuf},
    thread,
    time::Duration,
};
fn event(path: &Path, message: &str) {
    let mut file = OpenOptions::new()
        .create(true)
        .append(true)
        .open(path.with_extension("events"))
        .unwrap();
    writeln!(file, "{message}").unwrap();
}
fn respond(mut stream: TcpStream, status: u16, body: &[u8]) {
    let header = format!(
        "HTTP/1.1 {status} Status\r\nContent-Type: application/json\r\nContent-Length: {}\r\nConnection: close\r\n\r\n",
        body.len()
    );
    if stream.write_all(header.as_bytes()).is_ok() {
        let _closed = stream.write_all(body);
    }
}
fn main() {
    let args: Vec<String> = std::env::args().collect();
    let value = |key: &str| {
        args.windows(2)
            .find(|p| p[0] == key)
            .map(|p| p[1].clone())
            .unwrap()
    };
    let path = PathBuf::from(value("--model"));
    let port = value("--port").parse::<u16>().unwrap();
    let mode = fs::read_to_string(&path).unwrap();
    #[cfg(unix)]
    if mode == "ignore-term" {
        unsafe extern "C" {
            fn signal(number: i32, handler: usize) -> usize;
        }
        unsafe {
            signal(15, 1);
        }
    }
    if mode == "stderr" {
        std::io::stderr().write_all(&vec![b'x'; 20000]).unwrap();
    }
    event(&path, &format!("start:{}", std::process::id()));
    let listener = TcpListener::bind(("127.0.0.1", port)).unwrap();
    for incoming in listener.incoming() {
        let Ok(stream) = incoming else {
            break;
        };
        let mut reader = BufReader::new(stream);
        let mut first = String::new();
        if reader.read_line(&mut first).is_err() {
            continue;
        }
        let mut length = 0usize;
        loop {
            let mut line = String::new();
            if reader.read_line(&mut line).unwrap_or(0) == 0 || line == "\r\n" {
                break;
            }
            if let Some((key, value)) = line.split_once(':') {
                if key.eq_ignore_ascii_case("content-length") {
                    length = value.trim().parse().unwrap();
                }
            }
        }
        let mut body = vec![0; length];
        if reader.read_exact(&mut body).is_err() {
            continue;
        }
        let stream = reader.into_inner();
        if first.starts_with("GET /health") {
            respond(stream, if mode == "loading" { 503 } else { 200 }, b"{}");
            continue;
        }
        let body = String::from_utf8_lossy(&body);
        let language = body
            .split("name=\"language\"\r\n\r\n")
            .nth(1)
            .and_then(|s| s.split("\r\n").next())
            .unwrap_or("unknown");
        event(&path, &format!("request:{language}"));
        if mode == "block" || mode == "ignore-term" {
            thread::sleep(Duration::from_secs(60));
        }
        if mode == "crash" {
            std::process::exit(7);
        }
        let (status, reply) = match mode.as_str() {
            "bad-json" => (200, b"not json".to_vec()),
            "bad-schema" => (200, br#"{"text":42}"#.to_vec()),
            "bad-segments" => (200, br#"{"text":"text","segments":[{"start":2,"end":1,"text":"text"}]}"#.to_vec()),
            "http-error" => (500, b"{}".to_vec()),
            "huge" => (200, vec![b'x'; 1024 * 1024 + 100]),
            "timestamps" => (200, r#"{"text":"Распознанный текст","segments":[{"start":0,"end":0.1,"text":"Распознанный текст"}]}"#.as_bytes().to_vec()),
            _ => (200, r#"{"text":"Распознанный текст"}"#.as_bytes().to_vec()),
        };
        respond(stream, status, &reply);
    }
}
