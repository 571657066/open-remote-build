// SPDX-License-Identifier: GPL-3.0-only
// OpenRemote original portions only. Copyright (c) 2026 pepedd864.
// See LICENSE and NOTICE (GPLv3 section 7(b) attribution). No warranty.
// Third-party materials retain their own licenses. See THIRD_PARTY.md.

package agent

import (
	"testing"

	"github.com/pepedd864/open-remote/internal/hostio"
)

// Manual quality lock pins resolution and frame rate, not an encoder target
// above the link budget: the locked target must follow the budget and only
// cross the anti-flap hysteresis threshold when it really moves.
func TestLockedTarget(t *testing.T) {
	cases := []struct {
		name      string
		budget    int
		baseline  int
		rejection int
		ceiling   int
		queued    int64
		want      int
		wantStep  bool
	}{
		{
			name:     "locked under congestion drops to the link budget",
			budget:   2040000,
			baseline: 3000000,
			ceiling:  3000000,
			queued:   50000,
			want:     2040000,
			wantStep: true,
		},
		{
			name:     "budget below ceiling wins over the manual ceiling",
			budget:   2550000,
			baseline: 3000000,
			ceiling:  3000000,
			want:     2550000,
			wantStep: true,
		},
		{
			name:     "small rise is held back by hysteresis",
			budget:   2100000,
			baseline: 2040000,
			ceiling:  3000000,
			want:     2100000,
			wantStep: false,
		},
		{
			name:     "rise of five percent or more steps",
			budget:   2160000,
			baseline: 2040000,
			ceiling:  3000000,
			want:     2160000,
			wantStep: true,
		},
		{
			name:     "deep queue forces a step down even for a small drop",
			budget:   2020000,
			baseline: 2040000,
			ceiling:  3000000,
			queued:   60000,
			want:     2020000,
			wantStep: true,
		},
		{
			name:      "learned encoder rejection caps the locked target",
			budget:    2550000,
			baseline:  3000000,
			rejection: 2000000,
			ceiling:   3000000,
			want:      2000000,
			wantStep:  true,
		},
		{
			name:     "target never falls below the minimum video bitrate",
			budget:   100000,
			baseline: 3000000,
			ceiling:  3000000,
			want:     hostio.MinVideoBitrate,
			wantStep: true,
		},
	}
	for _, tc := range cases {
		t.Run(tc.name, func(t *testing.T) {
			target, step := lockedTargetFrom(tc.budget, tc.baseline, tc.rejection, tc.ceiling, tc.queued)
			if target != tc.want || step != tc.wantStep {
				t.Fatalf("lockedTargetFrom(%d, %d, %d, %d, %d) = (%d, %v), want (%d, %v)",
					tc.budget, tc.baseline, tc.rejection, tc.ceiling, tc.queued, target, step, tc.want, tc.wantStep)
			}
		})
	}
}
