//! Bounded per-flow duplicate suppression.
//!
//! Copies of one logical packet carry the same flow and sequence number on every
//! path. The receiver must deliver the first valid copy and drop the rest without
//! unbounded memory. Sequences start at 1 and are compared inside a sliding
//! window; anything older than the window is stale and anything beyond it is
//! refused rather than stored.

use crate::SessionError;

pub const DEFAULT_WINDOW: u64 = 1024;
pub const MAX_WINDOW: u64 = 65_536;

/// What to do with an arriving sequence number.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Verdict {
    /// First copy inside the window: deliver it.
    New,
    /// Another copy of a packet already delivered: drop it.
    Duplicate,
    /// Older than the window: drop it.
    Stale,
    /// Too far ahead of the window: drop it and keep the window bounded.
    OutOfWindow,
}

/// Sliding duplicate window for one direction of one flow.
#[derive(Clone, Debug)]
pub struct DedupWindow {
    window: u64,
    next_expected: u64,
    delivered: u64,
    duplicates: u64,
    stale: u64,
    out_of_window: u64,
    bits: Vec<u64>,
}

impl DedupWindow {
    /// Creates a window; `window` is clamped to a sane, allocation-bounded range.
    pub fn new(window: u64) -> Result<Self, SessionError> {
        if window < 64 {
            return Err(SessionError::WindowTooSmall);
        }
        let window = window.min(MAX_WINDOW);
        let words = window.div_ceil(64) as usize;
        Ok(Self {
            window,
            next_expected: 1,
            delivered: 0,
            duplicates: 0,
            stale: 0,
            out_of_window: 0,
            bits: vec![0u64; words],
        })
    }

    pub fn with_default() -> Self {
        Self::new(DEFAULT_WINDOW).expect("default window is valid")
    }

    pub fn next_expected(&self) -> u64 {
        self.next_expected
    }

    pub fn delivered(&self) -> u64 {
        self.delivered
    }

    pub fn duplicates(&self) -> u64 {
        self.duplicates
    }

    pub fn stale(&self) -> u64 {
        self.stale
    }

    pub fn out_of_window(&self) -> u64 {
        self.out_of_window
    }

    /// Bytes of window state, for per-flow memory accounting.
    pub fn memory_bytes(&self) -> usize {
        self.bits.len() * std::mem::size_of::<u64>()
    }

    /// Classifies one arriving sequence number and records first copies.
    pub fn check(&mut self, sequence: u64) -> Verdict {
        if sequence == 0 {
            self.stale += 1;
            return Verdict::Stale;
        }
        if sequence < self.next_expected {
            self.stale += 1;
            return Verdict::Stale;
        }
        if sequence >= self.next_expected.saturating_add(self.window) {
            self.out_of_window += 1;
            return Verdict::OutOfWindow;
        }

        let index = (sequence % self.window) as usize;
        let word = index / 64;
        let bit = 1u64 << (index % 64);
        if self.bits[word] & bit != 0 {
            self.duplicates += 1;
            return Verdict::Duplicate;
        }

        self.bits[word] |= bit;
        self.delivered += 1;

        // Advance across every contiguously delivered sequence. Bits older than
        // the window were already cleared when the window passed them.
        loop {
            let next_index = (self.next_expected % self.window) as usize;
            let next_word = next_index / 64;
            let next_bit = 1u64 << (next_index % 64);
            if self.bits[next_word] & next_bit == 0 {
                break;
            }
            self.bits[next_word] &= !next_bit;
            self.next_expected += 1;
        }

        Verdict::New
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn ordered_packets_are_new_exactly_once() {
        let mut window = DedupWindow::with_default();
        for sequence in 1..=100 {
            assert_eq!(window.check(sequence), Verdict::New, "seq {sequence}");
        }
        assert_eq!(window.delivered(), 100);
        assert_eq!(window.next_expected(), 101);
        assert_eq!(window.check(50), Verdict::Stale);
    }

    #[test]
    fn duplicates_inside_the_window_are_dropped() {
        let mut window = DedupWindow::with_default();
        // A gap is open, so the same future sequence is a duplicate.
        assert_eq!(window.check(3), Verdict::New);
        assert_eq!(window.check(3), Verdict::Duplicate);
        assert_eq!(window.check(3), Verdict::Duplicate);
        assert_eq!(window.duplicates(), 2);

        // Filling the gap advances the window; copies of delivered packets are
        // now stale rather than duplicate, and both are dropped.
        assert_eq!(window.check(1), Verdict::New);
        assert_eq!(window.check(2), Verdict::New);
        assert_eq!(window.next_expected(), 4);
        assert_eq!(window.check(2), Verdict::Stale);
        assert_eq!(window.check(1), Verdict::Stale);
    }

    #[test]
    fn reordering_delivers_late_packets_once_and_advances() {
        let mut window = DedupWindow::with_default();
        assert_eq!(window.check(3), Verdict::New);
        assert_eq!(window.check(1), Verdict::New);
        assert_eq!(window.check(2), Verdict::New);
        // 1, 2, 3 delivered; the window advances past them.
        assert_eq!(window.next_expected(), 4);
        // Once the window advanced, older copies are stale, not duplicates.
        assert_eq!(window.check(2), Verdict::Stale);
        assert_eq!(window.check(3), Verdict::Stale);
    }

    #[test]
    fn far_ahead_sequences_are_refused_not_stored() {
        let mut window = DedupWindow::new(64).unwrap();
        let verdict = window.check(64 * 8);
        assert_eq!(verdict, Verdict::OutOfWindow);
        assert_eq!(window.delivered(), 0);
        assert_eq!(window.next_expected(), 1);
        assert_eq!(window.memory_bytes(), 64 / 8);
        assert!(matches!(
            DedupWindow::new(8),
            Err(SessionError::WindowTooSmall)
        ));
    }

    #[test]
    fn memory_is_bounded_by_the_window() {
        let window = DedupWindow::new(MAX_WINDOW).unwrap();
        assert!(window.memory_bytes() <= MAX_WINDOW as usize / 8);
    }

    #[test]
    fn stale_after_advancing() {
        let mut window = DedupWindow::new(64).unwrap();
        for sequence in 1..=70 {
            assert_eq!(window.check(sequence), Verdict::New);
        }
        assert_eq!(window.check(6), Verdict::Stale);
        assert_eq!(window.check(0), Verdict::Stale);
    }

    #[test]
    fn random_order_never_reports_one_sequence_new_twice() {
        let mut window = DedupWindow::new(256).unwrap();
        let mut accepted = std::collections::HashSet::new();
        for round in 0..5u64 {
            for step in 0..200u64 {
                let sequence = 1 + (round * 37 + step * 13) % 400;
                if window.check(sequence) == Verdict::New {
                    assert!(
                        accepted.insert(sequence),
                        "sequence {sequence} accepted twice"
                    );
                }
            }
        }
        assert!(window.delivered() > 0);
        assert!(window.memory_bytes() <= 256 / 8);
    }
}
