//! Deterministic path eligibility, scoring and scheduling plans.
//!
//! The scheduler never performs I/O and never reads a wall clock. Every input
//! is an explicit observation, so the same trace always produces the same plan
//! and a missing observation is always distinguishable from a measured zero.
//!
//! Version 1 implements the decision layer: which paths may carry payload,
//! which may only probe, how packets are distributed in each mode and what the
//! round-robin and fastest-only baselines would do. Transport pacing, congestion
//! control and feedback loops are layered on top; this module never overrides
//! a transport's congestion window.

use std::time::Duration;

pub use doomvpn_session::{PathState, TunnelState};

/// What the user asked this physical link to do.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash)]
pub enum Role {
    /// Eligible for normal scheduling.
    Auto,
    /// Preferred link.
    Primary,
    /// Additional link used only in aggregate or resilient modes.
    Assist,
    /// No user payload while a better role is healthy; still probed if allowed.
    Backup,
    /// Emits zero packets, including probes.
    Never,
}

impl Role {
    pub fn as_str(self) -> &'static str {
        match self {
            Self::Auto => "auto",
            Self::Primary => "primary",
            Self::Assist => "assist",
            Self::Backup => "backup",
            Self::Never => "never",
        }
    }
}

/// Bandwidth budget carried by the client for one direction of one link.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Budget {
    pub limit_bytes: u64,
    pub used_bytes: u64,
}

impl Budget {
    pub fn remaining_bytes(self) -> u64 {
        self.limit_bytes.saturating_sub(self.used_bytes)
    }
}

/// One direction of one physical path, as last observed.
#[derive(Clone, Copy, Debug, PartialEq)]
pub struct PathSnapshot {
    pub path_id: u32,
    pub role: Role,
    pub state: PathState,
    /// The link charges for traffic (mobile data, metered hotspot).
    pub metered: bool,
    /// The user explicitly allowed metered traffic.
    pub metered_consent: bool,
    /// Smoothed RTT, or `None` when no authenticated sample exists.
    pub rtt: Option<Duration>,
    /// Smoothed jitter, `None` when unobserved.
    pub jitter: Option<Duration>,
    /// Conservative delivery rate estimate, `None` when unobserved.
    pub delivery_rate_bps: Option<u64>,
    /// Fraction in `[0, 1]`, `None` when unobserved.
    pub loss: Option<f64>,
    /// Bytes already queued for this path.
    pub queued_bytes: u64,
    /// Transport reports writable capacity.
    pub writable: bool,
    pub budget: Option<Budget>,
}

/// Why a path cannot carry payload right now.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Ineligibility {
    NeverRole,
    NotReady,
    NoMeteredConsent,
    BudgetExhausted,
    NotWritable,
    IncompleteMeasurements,
    BackupStandby,
}

impl Ineligibility {
    pub fn as_str(self) -> &'static str {
        match self {
            Self::NeverRole => "role is never",
            Self::NotReady => "path is not ready",
            Self::NoMeteredConsent => "metered use not allowed",
            Self::BudgetExhausted => "data budget exhausted",
            Self::NotWritable => "transport is not writable",
            Self::IncompleteMeasurements => "no usable measurements",
            Self::BackupStandby => "backup waiting for a better path",
        }
    }
}

/// What a path is allowed to do in this plan.
#[derive(Clone, Copy, Debug, PartialEq)]
pub enum Decision {
    /// User payload and probes allowed.
    Schedule,
    /// No user payload, but eligible as a failover target.
    Standby,
    /// No packets at all.
    Silent(Ineligibility),
    /// Not carrying payload; may still probe within consent.
    ProbingOnly(Ineligibility),
}

impl PathSnapshot {
    /// `Never` emits nothing; a metered link without consent must not probe.
    pub fn allows_probes(&self) -> bool {
        if self.role == Role::Never {
            return false;
        }
        if !self.metered {
            return true;
        }
        self.metered_consent
    }

    pub fn budget_remaining(&self) -> Option<u64> {
        self.budget.map(Budget::remaining_bytes)
    }

    /// The score is an expected delivery time in seconds; lower is better.
    ///
    /// Half the smoothed RTT approximates one-way delay, queued bytes divided
    /// by a conservative rate approximates local serialisation delay, and
    /// bounded jitter, loss and price penalties express the rest. The score is
    /// only an ordering key: transport congestion control still decides how
    /// fast each path may actually send.
    pub fn score(&self) -> Option<f64> {
        let rtt = self.rtt?;
        let rate = self.delivery_rate_bps.filter(|rate| *rate > 0)?;
        if !self.writable {
            return None;
        }
        if let Some(remaining) = self.budget_remaining() {
            if remaining == 0 {
                return None;
            }
        }

        let rtt = rtt.as_secs_f64();
        let serialisation = self.queued_bytes as f64 / rate as f64;
        let jitter = self.jitter.map(|j| j.as_secs_f64()).unwrap_or(0.0) * JITTER_WEIGHT;
        let loss = self.loss.unwrap_or(0.0).clamp(0.0, 1.0) * LOSS_PENALTY_WEIGHT;
        let price = if self.metered { METERED_WEIGHT } else { 0.0 };
        Some(rtt * 0.5 + serialisation + jitter + loss + price)
    }
}

/// Jitter contributes half its value to the predicted arrival time.
const JITTER_WEIGHT: f64 = 0.5;
/// Unreliable links are not trusted even when their RTT looks good.
const LOSS_PENALTY_WEIGHT: f64 = 0.5;
/// Metered links are used, but a slightly better free link wins ties.
const METERED_WEIGHT: f64 = 0.020;

/// User-selected distribution policy.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Mode {
    /// Split one flow across paths by predicted arrival time.
    Aggregate,
    /// Race identical copies and keep the first.
    Resilient,
    /// Normal traffic on the preferred path, transfer on failure.
    Standby,
    /// Low-latency scheduling with selective duplication.
    Live,
}

impl Mode {
    pub fn as_str(self) -> &'static str {
        match self {
            Self::Aggregate => "aggregate",
            Self::Resilient => "resilient",
            Self::Standby => "standby",
            Self::Live => "live",
        }
    }
}

/// Why the plan carries nothing.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum BlockReason {
    /// No path was eligible and no standby exists.
    NoUsablePath,
    /// Paths are healthy but lack authenticated measurements.
    WaitingForMeasurements,
}

/// One path's share in the plan. Weights of `Schedule` paths sum to 1.
#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Share {
    pub path_id: u32,
    pub weight: f64,
    pub decision: Decision,
}

/// Output of one scheduling decision.
#[derive(Clone, Debug, PartialEq)]
pub struct Plan {
    pub mode: Mode,
    pub shares: Vec<Share>,
    /// Number of identical copies of each logical packet (Resilient / Live).
    pub copies: u8,
    /// Protection is reduced because only one path can carry the flow.
    pub degraded_protection: bool,
    pub blocked: Option<BlockReason>,
}

impl Plan {
    pub fn scheduled(&self) -> impl Iterator<Item = &Share> {
        self.shares
            .iter()
            .filter(|share| matches!(share.decision, Decision::Schedule))
    }
}

/// Evaluates every path and produces a plan for the requested mode.
pub fn plan(mode: Mode, paths: &[PathSnapshot]) -> Plan {
    let has_better = paths.iter().any(|path| {
        matches!(path.role, Role::Auto | Role::Primary | Role::Assist)
            && matches!(path.state, PathState::Ready | PathState::Degraded)
    });

    let mut shares = Vec::with_capacity(paths.len());
    for path in paths {
        shares.push(Share {
            path_id: path.path_id,
            weight: 0.0,
            decision: decide(path, has_better),
        });
    }

    let mut scheduled: Vec<(usize, f64)> = shares
        .iter()
        .enumerate()
        .filter(|(_, share)| matches!(share.decision, Decision::Schedule))
        .filter_map(|(index, _)| paths[index].score().map(|score| (index, score)))
        .collect();

    // Paths that are eligible but unmeasured may still serve as a fallback in
    // Standby; other modes report that they are waiting for measurements.
    let mut degraded_protection = scheduled.len() < 2;
    let mut copies = 1u8;
    let mut blocked = None;

    if scheduled.is_empty() {
        let standby: Vec<usize> = shares
            .iter()
            .enumerate()
            .filter(|(_, share)| matches!(share.decision, Decision::Standby))
            .map(|(index, _)| index)
            .collect();
        if !standby.is_empty() && mode == Mode::Standby {
            shares[standby[0]].decision = Decision::Schedule;
            shares[standby[0]].weight = 1.0;
            degraded_protection = true;
        } else if shares
            .iter()
            .any(|share| matches!(share.decision, Decision::Schedule))
        {
            blocked = Some(BlockReason::WaitingForMeasurements);
        } else {
            blocked = Some(BlockReason::NoUsablePath);
        }
        return Plan {
            mode,
            shares,
            copies: 1,
            degraded_protection,
            blocked,
        };
    }

    match mode {
        Mode::Aggregate => {
            // Inverse score: a path that delivers sooner receives more.
            let inverse_total: f64 = scheduled
                .iter()
                .map(|(_, score)| 1.0 / score.max(MIN_SCORE))
                .sum();
            for (index, score) in &scheduled {
                shares[*index].weight = (1.0 / score.max(MIN_SCORE)) / inverse_total;
            }
        }
        Mode::Resilient => {
            scheduled.sort_by(|a, b| a.1.total_cmp(&b.1));
            scheduled.truncate(2);
            for (index, _) in &scheduled {
                shares[*index].weight = 1.0 / scheduled.len() as f64;
            }
            copies = scheduled.len() as u8;
            degraded_protection = scheduled.len() < 2;
        }
        Mode::Standby => {
            scheduled.sort_by(|a, b| a.1.total_cmp(&b.1));
            let best = scheduled[0].0;
            for (index, _) in &scheduled {
                shares[*index].weight = if *index == best { 1.0 } else { 0.0 };
                if *index != best {
                    shares[*index].decision = Decision::Standby;
                }
            }
            degraded_protection = true;
        }
        Mode::Live => {
            scheduled.sort_by(|a, b| a.1.total_cmp(&b.1));
            let best = scheduled[0].0;
            for (index, _) in &scheduled {
                shares[*index].weight = if *index == best { 1.0 } else { 0.0 };
                if *index != best {
                    shares[*index].decision = Decision::Standby;
                }
            }
            // Duplicate when the preferred path shows meaningful loss.
            let lossy = paths[best].loss.unwrap_or(0.0) >= LIVE_DUPLICATION_LOSS;
            if lossy {
                if let Some((second, _)) = scheduled.get(1) {
                    shares[*second].decision = Decision::Schedule;
                    shares[best].weight = 1.0;
                    shares[*second].weight = 1.0;
                    copies = 2;
                    degraded_protection = false;
                }
            }
        }
    }

    if copies == 1 && mode == Mode::Resilient {
        degraded_protection = true;
    }

    Plan {
        mode,
        shares,
        copies,
        degraded_protection,
        blocked,
    }
}

/// Minimum score used as a divisor so a near-zero measurement cannot produce
/// unbounded weights.
const MIN_SCORE: f64 = 0.001;

/// Above this loss fraction Live duplicates a bounded number of packets.
pub const LIVE_DUPLICATION_LOSS: f64 = 0.02;

fn decide(path: &PathSnapshot, has_better: bool) -> Decision {
    if path.role == Role::Never {
        return Decision::Silent(Ineligibility::NeverRole);
    }
    if !matches!(path.state, PathState::Ready | PathState::Degraded) {
        return Decision::ProbingOnly(Ineligibility::NotReady);
    }
    if path.metered && !path.metered_consent {
        return Decision::ProbingOnly(Ineligibility::NoMeteredConsent);
    }
    if path.budget_remaining() == Some(0) {
        return Decision::ProbingOnly(Ineligibility::BudgetExhausted);
    }
    if path.role == Role::Backup && has_better {
        return Decision::Standby;
    }
    if !path.writable {
        return Decision::ProbingOnly(Ineligibility::NotWritable);
    }
    if path.score().is_none() {
        return Decision::ProbingOnly(Ineligibility::IncompleteMeasurements);
    }
    Decision::Schedule
}

/// Baseline that ignores path quality. Used by benchmarks, never by users.
pub fn round_robin_weights(path_ids: &[u32]) -> Vec<(u32, f64)> {
    if path_ids.is_empty() {
        return Vec::new();
    }
    let weight = 1.0 / path_ids.len() as f64;
    path_ids.iter().map(|id| (*id, weight)).collect()
}

/// Baseline that sends everything on the lowest measured RTT.
pub fn fastest_only(paths: &[PathSnapshot]) -> Option<u32> {
    paths
        .iter()
        .filter(|path| path.state.carries_payload() && path.role != Role::Never)
        .filter_map(|path| path.rtt.map(|rtt| (path.path_id, rtt)))
        .min_by_key(|(_, rtt)| *rtt)
        .map(|(id, _)| id)
}

#[cfg(test)]
mod tests {
    use super::*;

    fn base(id: u32, rtt_ms: u64) -> PathSnapshot {
        PathSnapshot {
            path_id: id,
            role: Role::Auto,
            state: PathState::Ready,
            metered: false,
            metered_consent: true,
            rtt: Some(Duration::from_millis(rtt_ms)),
            jitter: Some(Duration::from_millis(2)),
            delivery_rate_bps: Some(20_000_000),
            loss: Some(0.0),
            queued_bytes: 0,
            writable: true,
            budget: None,
        }
    }

    #[test]
    fn score_prefers_low_latency_but_respects_queue_loss_and_cost() {
        let fast = base(1, 20);
        let slow = base(2, 100);
        assert!(fast.score().unwrap() < slow.score().unwrap());

        let mut queued = fast;
        queued.queued_bytes = 400_000; // 20 ms of serialisation at 20 Mb/s
        assert!(queued.score().unwrap() > fast.score().unwrap());

        let mut lossy = fast;
        lossy.loss = Some(0.10);
        assert!(lossy.score().unwrap() > fast.score().unwrap());

        let mut metered = fast;
        metered.metered = true;
        assert!(metered.score().unwrap() > fast.score().unwrap());
    }

    #[test]
    fn unobserved_measurements_are_not_zero() {
        let mut path = base(1, 10);
        path.rtt = None;
        assert!(path.score().is_none());
        let mut path = base(1, 10);
        path.delivery_rate_bps = None;
        assert!(path.score().is_none());
        let mut path = base(1, 10);
        path.delivery_rate_bps = Some(0);
        assert!(path.score().is_none());
    }

    #[test]
    fn never_role_emits_nothing_even_with_consent() {
        let mut path = base(1, 10);
        path.role = Role::Never;
        assert!(!path.allows_probes());
        let plan = plan(Mode::Aggregate, &[path]);
        assert_eq!(
            plan.shares[0].decision,
            Decision::Silent(Ineligibility::NeverRole)
        );
        assert_eq!(plan.blocked, Some(BlockReason::NoUsablePath));
    }

    #[test]
    fn metered_paths_require_consent_before_any_packet() {
        let mut path = base(1, 10);
        path.metered = true;
        path.metered_consent = false;
        assert!(!path.allows_probes());
        assert_eq!(
            plan(Mode::Aggregate, &[path]).blocked,
            Some(BlockReason::NoUsablePath)
        );

        path.metered_consent = true;
        assert!(path.allows_probes());
        assert_eq!(plan(Mode::Aggregate, &[path]).scheduled().count(), 1);
    }

    #[test]
    fn backup_waits_for_a_healthy_primary() {
        let primary = base(1, 20);
        let mut backup = base(2, 10);
        backup.role = Role::Backup;

        let decision = plan(Mode::Aggregate, &[primary, backup]);
        let backup_share = decision.shares.iter().find(|s| s.path_id == 2).unwrap();
        assert_eq!(backup_share.decision, Decision::Standby);

        // With no better path, the backup may carry traffic.
        let mut primary_down = primary;
        primary_down.state = PathState::Failed;
        let decision_down = plan(Mode::Aggregate, &[primary_down, backup]);
        assert_eq!(
            decision_down
                .shares
                .iter()
                .find(|s| s.path_id == 2)
                .unwrap()
                .decision,
            Decision::Schedule
        );
    }

    #[test]
    fn aggregate_prefers_the_better_path_and_sums_to_one() {
        let plan = plan(Mode::Aggregate, &[base(1, 20), base(2, 80)]);
        assert_eq!(plan.copies, 1);
        let total: f64 = plan.shares.iter().map(|s| s.weight).sum();
        assert!((total - 1.0).abs() < 1e-9, "weights sum to {total}");
        let fast = plan.shares.iter().find(|s| s.path_id == 1).unwrap();
        let slow = plan.shares.iter().find(|s| s.path_id == 2).unwrap();
        assert!(fast.weight > slow.weight);
        assert!(!plan.degraded_protection);
    }

    #[test]
    fn resilient_races_two_copies_and_reports_degraded_single_path() {
        let decision = plan(Mode::Resilient, &[base(1, 20), base(2, 60)]);
        assert_eq!(decision.copies, 2);
        assert!(!decision.degraded_protection);
        assert_eq!(decision.scheduled().count(), 2);

        let single = plan(Mode::Resilient, &[base(1, 20)]);
        assert_eq!(single.copies, 1);
        assert!(single.degraded_protection);
    }

    #[test]
    fn standby_uses_only_the_best_path() {
        let plan = plan(Mode::Standby, &[base(1, 50), base(2, 10)]);
        assert_eq!(plan.copies, 1);
        let scheduled: Vec<u32> = plan.scheduled().map(|s| s.path_id).collect();
        assert_eq!(scheduled, vec![2]);
        assert!(plan.degraded_protection);
    }

    #[test]
    fn live_duplicates_only_when_loss_is_meaningful() {
        let clean = plan(Mode::Live, &[base(1, 20), base(2, 40)]);
        assert_eq!(clean.copies, 1);
        assert_eq!(clean.scheduled().count(), 1);

        let mut lossy = base(1, 20);
        lossy.loss = Some(0.05);
        let duplicated = plan(Mode::Live, &[lossy, base(2, 100)]);
        assert_eq!(duplicated.copies, 2);
        assert_eq!(duplicated.scheduled().count(), 2);
    }

    #[test]
    fn budget_exhaustion_stops_scheduling() {
        let mut path = base(1, 10);
        path.budget = Some(Budget {
            limit_bytes: 1_000,
            used_bytes: 1_000,
        });
        let plan = plan(Mode::Aggregate, &[path]);
        assert_eq!(
            plan.shares[0].decision,
            Decision::ProbingOnly(Ineligibility::BudgetExhausted)
        );
        assert_eq!(plan.blocked, Some(BlockReason::NoUsablePath));
    }

    #[test]
    fn baselines_are_available_for_comparison() {
        let paths = vec![base(1, 30), base(2, 10)];
        assert_eq!(fastest_only(&paths), Some(2));
        let weights = round_robin_weights(&[1, 2]);
        assert_eq!(weights, vec![(1, 0.5), (2, 0.5)]);
        assert!(round_robin_weights(&[]).is_empty());
    }
}
