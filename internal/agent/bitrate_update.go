// SPDX-License-Identifier: GPL-3.0-only
// OpenRemote original portions only. Copyright (c) 2026 pepedd864.
// See LICENSE and NOTICE (GPLv3 section 7(b) attribution). No warranty.
// Third-party materials retain their own licenses. See THIRD_PARTY.md.

package agent

import (
	"time"

	"github.com/pepedd864/open-remote/internal/hostio"
)

// Share of the paced wire rate the video payload may claim. The rest is
// headroom for RTP headers and retransmissions; lossy links reclaim more
// via the repairFraction clamp in senderPathVideoBudget. 90% measured clean
// on the field relay path (0% loss, NACK 0 for whole sessions) while 85%
// left usable bitrate on the table.
const videoBandwidthPercent = 90

func bandwidthForVideo(bitrate int) int {
	return int((int64(bitrate)*100 + videoBandwidthPercent - 1) / videoBandwidthPercent)
}

func videoBitrate(estimate, ceiling int) int {
	return max(hostio.MinVideoBitrate, min(ceiling, int(int64(estimate)*videoBandwidthPercent/100)))
}

// lockedTargetFrom gates a budget-constrained target behind anti-flap
// hysteresis. Manual lock keeps resolution and frame rate steady (updateSender
// returns before adaptSender), but the encoder bitrate must still track the
// link budget or it outruns the pacer: queued frames age past
// senderVideoDeadline, cutGOP fires and a PLI/IDR storm follows. budgetTarget
// is the already-computed max(MinVideoBitrate, min(ceiling, videoBitrate(...),
// senderPathVideoBudget())).
func lockedTargetFrom(budgetTarget, baseline, rejection, ceiling int, queued int64) (target int, step bool) {
	target = max(hostio.MinVideoBitrate, budgetTarget)
	if rejection > 0 {
		target = min(target, rejection)
	}
	falling := target < baseline && (target*100 < baseline*97 || queued*8000 > int64(target)*100)
	rising := target > baseline && (target*100 > baseline*105 || target == ceiling)
	return target, falling || rising
}

const (
	rttMinWindowSeconds = 60
	rttBaselineWarmup   = 2 * time.Second
)

// rttWindow tracks a 60-second sliding-window minimum RTT as the propagation
// baseline so sustained bottleneck queuing (>10 s) stays visible without losing
// the baseline, while still adapting if the path genuinely changes mid-session.
type rttWindow struct {
	firstSeen time.Time
	sec       [rttMinWindowSeconds]int64
	vals      [rttMinWindowSeconds]time.Duration
}

func (w *rttWindow) observe(now time.Time, rtt time.Duration) time.Duration {
	if rtt > 0 {
		if w.firstSeen.IsZero() {
			w.firstSeen = now
		}
		s := now.Unix()
		idx := int(((s % rttMinWindowSeconds) + rttMinWindowSeconds) % rttMinWindowSeconds)
		if w.sec[idx] != s || w.vals[idx] == 0 || rtt < w.vals[idx] {
			w.sec[idx] = s
			w.vals[idx] = rtt
		}
	}
	return w.min(now)
}

func (w *rttWindow) baselineReady(now time.Time) bool {
	return !w.firstSeen.IsZero() && now.Sub(w.firstSeen) >= rttBaselineWarmup
}

func (w *rttWindow) min(now time.Time) time.Duration {
	s := now.Unix()
	var best time.Duration
	for i := range w.vals {
		if w.vals[i] > 0 && s-w.sec[i] >= 0 && s-w.sec[i] < rttMinWindowSeconds {
			if best == 0 || w.vals[i] < best {
				best = w.vals[i]
			}
		}
	}
	return best
}

func qualityTarget(ceiling, encoded, initial int, estimateReceived bool) int {
	if !estimateReceived {
		// Do not carry the previous peer's rate into an unmeasured path.
		ceiling = min(ceiling, initial)
	}
	return max(hostio.MinVideoBitrate, min(ceiling, encoded))
}
