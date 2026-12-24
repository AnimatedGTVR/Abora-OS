use crate::{pairing::Session, token};
use std::{collections::HashMap, io, time::{Duration, Instant}};

struct Entry {
    session: Session,
    expires: Instant,
    browser: String,
    client: Option<String>,
    report: Option<String>,
}

pub struct Broker {
    entries: HashMap<String, Entry>,
    attempts: u32,
    window: Instant,
}

impl Broker {
    pub fn new(now: Instant) -> Self {
        Self { entries: HashMap::new(), attempts: 0, window: now }
    }

    fn cleanup(&mut self, now: Instant) {
        self.entries.retain(|_, e| now < e.expires);
    }

    pub fn create(&mut self, now: Instant) -> io::Result<(String, String)> {
        self.cleanup(now);
        if self.entries.len() >= 128 {
            return Err(io::Error::other("Session capacity reached"));
        }
        let code = loop {
            let c = token::code()?;
            if !self.entries.contains_key(&c) { break c; }
        };
        let browser = token::token()?;
        self.entries.insert(code.clone(), Entry {
            session: Session::new(now), expires: now + Duration::from_secs(300),
            browser: browser.clone(), client: None, report: None,
        });
        Ok((code, browser))
    }

    pub fn claim(&mut self, code: &str, now: Instant) -> Option<String> {
        self.cleanup(now);
        if now.duration_since(self.window) >= Duration::from_secs(60) {
            self.window = now;
            self.attempts = 0;
        }
        if self.attempts >= 10 { return None; }
        self.attempts += 1;
        let e = self.entries.get_mut(code)?;
        let client = token::token().ok()?;
        if !e.session.claim(now) { return None; }
        e.client = Some(client.clone());
        Some(client)
    }

    pub fn submit(&mut self, code: &str, client: &str, report: String, now: Instant) -> bool {
        self.cleanup(now);
        if report.len() > 65536 { return false; }
        let Some(e) = self.entries.get_mut(code) else { return false; };
        if e.client.as_deref() != Some(client) { return false; }
        if !e.session.approve(now) || !e.session.consume(now) { return false; }
        e.report = Some(report);
        true
    }

    pub fn report(&mut self, code: &str, browser: &str, now: Instant) -> Option<String> {
        self.cleanup(now);
        let e = self.entries.get(code)?;
        if e.browser != browser { return None; }
        e.report.clone()
    }

    pub fn close(&mut self, code: &str, browser: &str) -> bool {
        if !self.entries.get(code).is_some_and(|e| e.browser == browser) { return false; }
        self.entries.remove(code);
        true
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn complete_exchange() {
        let now = Instant::now();
        let mut b = Broker::new(now);
        let (code, browser) = b.create(now).unwrap();
        let client = b.claim(&code, now).unwrap();
        assert!(b.claim(&code, now).is_none());
        assert!(!b.submit(&code, &browser, "{}".into(), now));
        assert!(b.submit(&code, &client, "{}".into(), now));
        assert!(!b.submit(&code, &client, "{}".into(), now));
        assert!(b.report(&code, &client, now).is_none());
        assert_eq!(b.report(&code, &browser, now).as_deref(), Some("{}"));
        assert!(b.close(&code, &browser));
        assert!(b.report(&code, &browser, now).is_none());
    }
    #[test]
    fn limits_and_expiration() {
        let now = Instant::now();
        let mut b = Broker::new(now);
        let (code, _) = b.create(now).unwrap();
        for _ in 0..10 { assert!(b.claim("invalid", now).is_none()); }
        assert!(b.claim(&code, now).is_none());
        assert!(b.claim(&code, now + Duration::from_secs(300)).is_none());
    }
}
