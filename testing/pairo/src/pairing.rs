//! Transport-independent pairing state. No network listener or remote commands.
use std::time::{Duration, Instant};

#[derive(Debug, PartialEq, Eq)]
pub enum State { Waiting, Claimed, Approved, Consumed, Closed }

pub struct Session {
    state: State,
    deadline: Instant,
}

impl Session {
    pub fn new(now: Instant) -> Self {
        Self { state: State::Waiting, deadline: now + Duration::from_secs(300) }
    }

    pub fn claim(&mut self, now: Instant) -> bool {
        self.transition(now, State::Waiting, State::Claimed)
    }

    pub fn approve(&mut self, now: Instant) -> bool {
        self.transition(now, State::Claimed, State::Approved)
    }

    pub fn consume(&mut self, now: Instant) -> bool {
        self.transition(now, State::Approved, State::Consumed)
    }

    pub fn close(&mut self) { self.state = State::Closed; }

    fn transition(&mut self, now: Instant, from: State, to: State) -> bool {
        if now >= self.deadline { self.close(); return false; }
        if self.state != from { return false; }
        self.state = to;
        true
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn approval_required_and_single_use() {
        let now = Instant::now();
        let mut s = Session::new(now);
        assert!(!s.consume(now));
        assert!(s.claim(now));
        assert!(!s.claim(now));
        assert!(!s.consume(now));
        assert!(s.approve(now));
        assert!(s.consume(now));
        assert!(!s.consume(now));
    }
    #[test]
    fn expired_session_rejected() {
        let now = Instant::now();
        let mut s = Session::new(now);
        assert!(!s.claim(now + Duration::from_secs(300)));
    }
    #[test]
    fn closed_session_rejected() {
        let now = Instant::now();
        let mut s = Session::new(now);
        assert!(s.claim(now));
        s.close();
        assert!(!s.approve(now));
    }
}
