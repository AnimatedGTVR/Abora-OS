//! Same-machine, read-only report viewer. The browser cannot initiate scans.
use crate::{broker::Broker, json, scan, Finding};
use std::{
    io::{self, IsTerminal, Read, Write},
    net::{TcpListener, TcpStream},
    sync::{
        atomic::{AtomicBool, Ordering},
        Arc, Mutex,
    },
    thread::{self, JoinHandle},
    time::{Duration, Instant},
};

const LIFETIME: Duration = Duration::from_secs(300);
const MAX_HEADERS: usize = 8192;
const STYLE: &str = r#"
:root{color-scheme:light dark;font:16px system-ui,sans-serif}
body{max-width:900px;margin:3rem auto;padding:0 1rem;line-height:1.5}
h1,h2{line-height:1.2}.code{font:700 2.3rem monospace;letter-spacing:.12em}
small,.muted{opacity:.78}.counts{display:flex;gap:1rem;flex-wrap:wrap}
table{width:100%;border-collapse:collapse;text-align:left}td,th{padding:.7rem;border-bottom:1px solid #8885;vertical-align:top}
.state{font-weight:700;white-space:nowrap}.warning{color:#b66b00}.pass{color:#24844c}
@media(prefers-color-scheme:dark){.warning{color:#ffb454}.pass{color:#78d49b}}
pre{white-space:pre-wrap;overflow-wrap:anywhere}details{margin-top:2rem}
"#;

fn escape(input: &str) -> String {
    input.replace('&', "&amp;").replace('<', "&lt;").replace('>', "&gt;")
        .replace('"', "&quot;").replace('\'', "&#39;")
}

fn page(title: &str, body: &str, refresh: bool) -> String {
    let refresh_tag = if refresh { r#"<meta http-equiv="refresh" content="2">"# } else { "" };
    format!(r#"<!doctype html><html lang="en"><head><meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1">{refresh_tag}
<title>{title} | Pairo</title><style>{STYLE}</style></head>
<body><header><small>Abora Testing · Pairo</small><h1>{title}</h1></header>
<main>{body}</main><footer><p class="muted">Local session only. No remote commands or automatic repairs.</p></footer></body></html>"#)
}

fn waiting(code: &str) -> String {
    page("Pair this computer", &format!(
        "<p>Enter this code in the Pairo terminal you just opened.</p><p class=\"code\">{}</p><p>Review the findings in the terminal and approve sharing. This page refreshes automatically. The session expires after five minutes.</p>",
        escape(code)), true)
}

fn report_page(mode: &str, findings: &[Finding]) -> String {
    let mut rows = String::new();
    let mut counts = String::new();
    for status in ["pass", "warning", "unknown", "skipped"] {
        let count = findings.iter().filter(|f| f.status == status).count();
        counts.push_str(&format!("<span><strong>{count}</strong> {status}</span>"));
    }
    for f in findings {
        rows.push_str(&format!(
            "<tr><td>{}</td><td class=\"state {}\">{}</td><td>{}</td></tr>",
            escape(f.component), escape(f.status), escape(f.status), escape(f.description)));
    }
    page("Diagnostic report", &format!(
        "<p>Scan mode: {}. A pass applies only to its individual check; unknown and skipped checks do not establish system health.</p><div class=\"counts\">{counts}</div><h2>Findings</h2><table><thead><tr><th>Component</th><th>Status</th><th>Details</th></tr></thead><tbody>{rows}</tbody></table><details><summary>Report JSON</summary><pre>{}</pre></details><p>Press Enter in the terminal to end this session.</p>",
        escape(mode), escape(&json(mode, findings))), false)
}

// Only one capability URL is accepted. The exact Host prevents DNS rebinding.
// There are no state-changing HTTP endpoints, cookies or CORS permissions.
fn authorized_request(headers: &str, authority: &str, path: &str) -> bool {
    let mut lines = headers.split("\r\n");
    let Some(line) = lines.next() else { return false; };
    if line != format!("GET {path} HTTP/1.1") {
        return false;
    }
    let mut host = None;
    for line in lines {
        if line.is_empty() { break; }
        let Some((name, value)) = line.split_once(':') else { return false; };
        let value = value.trim();
        if name.eq_ignore_ascii_case("host") {
            if host.replace(value).is_some() { return false; }
        } else if name.eq_ignore_ascii_case("origin") {
            if value != format!("http://{authority}") { return false; }
        } else if name.eq_ignore_ascii_case("sec-fetch-site") {
            if !matches!(value, "none" | "same-origin") { return false; }
        } else if name.eq_ignore_ascii_case("transfer-encoding")
            || (name.eq_ignore_ascii_case("content-length") && value != "0") {
            return false;
        }
    }
    host == Some(authority)
}

fn read_headers(stream: &mut TcpStream) -> io::Result<String> {
    stream.set_read_timeout(Some(Duration::from_millis(500)))?;
    let start = Instant::now();
    let mut bytes = Vec::with_capacity(1024);
    let mut buf = [0; 1024];
    loop {
        if start.elapsed() >= Duration::from_secs(2) {
            return Err(io::Error::new(io::ErrorKind::TimedOut, "Request timed out"));
        }
        let n = stream.read(&mut buf)?;
        if n == 0 { return Err(io::Error::new(io::ErrorKind::UnexpectedEof, "Incomplete request")); }
        if bytes.len() + n > MAX_HEADERS { return Err(io::Error::new(io::ErrorKind::InvalidData, "Request too large")); }
        bytes.extend_from_slice(&buf[..n]);
        if let Some(end) = bytes.windows(4).position(|w| w == b"\r\n\r\n") {
            if end + 4 != bytes.len() {
                return Err(io::Error::new(io::ErrorKind::InvalidData, "Unexpected request body"));
            }
            return String::from_utf8(bytes).map_err(|_| io::Error::new(io::ErrorKind::InvalidData, "Invalid headers"));
        }
    }
}

fn respond(stream: &mut TcpStream, status: &str, body: &str) -> io::Result<()> {
    stream.set_write_timeout(Some(Duration::from_secs(1)))?;
    write!(stream, "HTTP/1.1 {status}\r\nContent-Type: text/html; charset=utf-8\r\nContent-Length: {}\r\nConnection: close\r\nCache-Control: no-store\r\nReferrer-Policy: no-referrer\r\nX-Content-Type-Options: nosniff\r\nX-Frame-Options: DENY\r\nContent-Security-Policy: default-src 'none'; style-src 'unsafe-inline'; frame-ancestors 'none'; base-uri 'none'; form-action 'none'\r\n\r\n{body}", body.len())?;
    stream.flush()
}

struct Viewer {
    broker: Arc<Mutex<Broker>>,
    stop: Arc<AtomicBool>,
    worker: Option<JoinHandle<()>>,
    code: String,
    browser: String,
    url: String,
    deadline: Instant,
}

impl Viewer {
    fn start() -> io::Result<Self> {
        let listener = TcpListener::bind(("127.0.0.1", 0))?;
        listener.set_nonblocking(true)?;
        let authority = listener.local_addr()?.to_string();
        let now = Instant::now();
        let deadline = now + LIFETIME;
        let mut broker = Broker::new(now);
        let (code, browser) = broker.create(now)?;
        let path = format!("/{browser}");
        let url = format!("http://{authority}{path}");
        let broker = Arc::new(Mutex::new(broker));
        let stop = Arc::new(AtomicBool::new(false));
        let shared = Arc::clone(&broker);
        let stopping = Arc::clone(&stop);
        let browser_token = browser.clone();
        let pairing_code = code.clone();
        let worker = thread::spawn(move || {
            while !stopping.load(Ordering::Relaxed) && Instant::now() < deadline {
                match listener.accept() {
                    Ok((mut stream, _)) => {
                        let headers = read_headers(&mut stream);
                        if !headers.is_ok_and(|h| authorized_request(&h, &authority, &path))
                            || Instant::now() >= deadline || stopping.load(Ordering::Relaxed) {
                            let _ = respond(&mut stream, "404 Not Found", "<h1>Not found</h1>");
                            continue;
                        }
                        let content = shared.lock().ok().and_then(|mut b| b.report(&pairing_code, &browser_token, Instant::now()));
                        let body = content.unwrap_or_else(|| waiting(&pairing_code));
                        let _ = respond(&mut stream, "200 OK", &body);
                    }
                    Err(e) if e.kind() == io::ErrorKind::WouldBlock => thread::sleep(Duration::from_millis(30)),
                    Err(_) => break,
                }
            }
            if let Ok(mut b) = shared.lock() { b.close(&pairing_code, &browser_token); }
        });
        Ok(Self { broker, stop, worker: Some(worker), code, browser, url, deadline })
    }

    fn claim(&self, code: &str) -> Option<String> {
        // Only the terminal calls claim; no HTTP route can claim a session.
        self.broker.lock().ok()?.claim(code, Instant::now())
    }

    fn publish(&self, client: &str, report: String) -> bool {
        self.broker.lock().is_ok_and(|mut b| b.submit(&self.code, client, report, Instant::now()))
    }
}

impl Drop for Viewer {
    fn drop(&mut self) {
        self.stop.store(true, Ordering::Relaxed);
        if let Some(worker) = self.worker.take() { let _ = worker.join(); }
        if let Ok(mut b) = self.broker.lock() { b.close(&self.code, &self.browser); }
    }
}

fn prompt(message: &str) -> io::Result<String> {
    print!("{message}");
    io::stdout().flush()?;
    let mut input = String::new();
    io::stdin().read_line(&mut input)?;
    Ok(input.trim().to_owned())
}

pub fn run(mode: &str) -> io::Result<()> {
    if !io::stdin().is_terminal() || !io::stdout().is_terminal() {
        return Err(io::Error::other("Local pairing requires an interactive terminal"));
    }
    let viewer = Viewer::start()?;
    println!("Open this link on this computer only:\n{}\nThis private link expires after five minutes. Do not share it.", viewer.url);
    let mut client = None;
    for _ in 0..3 {
        let entered = prompt("Enter the browser pairing code (or Enter to cancel): ")?;
        if entered.is_empty() || Instant::now() >= viewer.deadline { return Ok(()); }
        client = viewer.claim(&entered);
        if client.is_some() { break; }
        println!("Code not accepted.");
    }
    let Some(client) = client else { return Err(io::Error::other("Pairing failed")); };
    println!("Running read-only {mode} diagnostics locally…");
    let findings = scan(mode);
    for finding in &findings {
        println!("{} | {} | {}", finding.status, finding.component, finding.description);
    }
    if prompt("Show these findings in the local browser? Type SHARE to approve: ")? != "SHARE" {
        println!("Cancelled. No report was sent.");
        return Ok(());
    }
    if !viewer.publish(&client, report_page(mode, &findings)) {
        return Err(io::Error::other("Session expired or report could not be published; start a new session"));
    }
    println!("Report ready. Refresh the browser if needed. Press Enter to close, or it will expire automatically.");
    let _ = prompt("");
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn request_requires_exact_host_method_and_path() {
        let valid = "GET /secret HTTP/1.1\r\nHost: 127.0.0.1:1234\r\n\r\n";
        assert!(authorized_request(valid, "127.0.0.1:1234", "/secret"));
        for invalid in [
            valid.replace("127.0.0.1:1234", "evil.example"),
            valid.replace("/secret", "/wrong"),
            valid.replace("GET", "POST"),
            valid.replace("\r\n\r\n", "\r\nHost: 127.0.0.1:1234\r\n\r\n"),
            valid.replace("\r\n\r\n", "\r\nOrigin: https://evil.example\r\n\r\n"),
            valid.replace("\r\n\r\n", "\r\nSec-Fetch-Site: cross-site\r\n\r\n"),
            valid.replace("\r\n\r\n", "\r\nContent-Length: 1\r\n\r\n"),
        ] {
            assert!(!authorized_request(&invalid, "127.0.0.1:1234", "/secret"));
        }
    }

    fn get(viewer: &Viewer, path: &str) -> String {
        let authority = viewer.url.strip_prefix("http://").unwrap().split('/').next().unwrap();
        let mut stream = TcpStream::connect(authority).unwrap();
        stream.set_read_timeout(Some(Duration::from_secs(3))).unwrap();
        write!(stream, "GET {path} HTTP/1.1\r\nHost: {authority}\r\n\r\n").unwrap();
        let mut response = String::new();
        stream.read_to_string(&mut response).unwrap();
        response
    }

    #[test]
    fn local_browser_pairing_round_trip() {
        let viewer = Viewer::start().unwrap();
        assert!(get(&viewer, "/incorrect").starts_with("HTTP/1.1 404"));
        let path = format!("/{}", viewer.browser);
        let waiting_page = get(&viewer, &path);
        assert!(waiting_page.starts_with("HTTP/1.1 200"));
        assert!(waiting_page.contains(&viewer.code));
        assert!(!waiting_page.contains("Diagnostic report"));
        let client = viewer.claim(&viewer.code).unwrap();
        assert!(!viewer.publish("incorrect", "private".into()));
        let findings = [Finding { component: "test <script>", status: "pass", description: "ok" }];
        assert!(viewer.publish(&client, report_page("quick", &findings)));
        assert!(!viewer.publish(&client, "replay".into()));
        let report = get(&viewer, &path);
        assert!(report.contains("Diagnostic report"));
        assert!(report.contains("test &lt;script&gt;"));
        assert!(!report.contains("test <script>"));
        assert!(report.contains("Cache-Control: no-store"));
    }
}
