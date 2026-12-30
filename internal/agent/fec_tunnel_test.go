// SPDX-License-Identifier: GPL-3.0-only
// OpenRemote original portions only. Copyright (c) 2026 pepedd864.
// See LICENSE and NOTICE (GPLv3 section 7(b) attribution). No warranty.
// Third-party materials retain their own licenses. See THIRD_PARTY.md.

package agent

import (
	"testing"
	"time"

	"github.com/pepedd864/open-remote/internal/rtc"
	sigproto "github.com/pepedd864/open-remote/internal/signal/proto"
)

func tunnelFECFor(servers []sigproto.ICEServer) bool {
	return rtc.NeedsTurnWSTunnel(servers)
}

// Only the pure TCP/WS tunnel disables 1:1 small-frame parity. Every other
// groupSize branch, plus NACK/RTX and PLI fallbacks, stays byte-for-byte the
// same on direct and non-WS relay paths.
func TestTunnelFECGating(t *testing.T) {
	tunnelURL := []sigproto.ICEServer{{URLs: []string{"turn:127.0.0.1:3478?transport=tcp"}}}
	relayTCPURL := []sigproto.ICEServer{{URLs: []string{"turn:203.0.113.9:3478?transport=tcp"}}}
	relayUDPURL := []sigproto.ICEServer{{URLs: []string{"turn:203.0.113.9:3478?transport=udp"}}}

	for _, test := range []struct {
		name         string
		servers      []sigproto.ICEServer
		wantTunnel   bool
		wantSingle1x int
	}{
		{"pure tunnel", tunnelURL, true, 0},
		{"non-WS TCP relay", relayTCPURL, false, 1},
		{"UDP relay", relayUDPURL, false, 1},
		{"direct", nil, false, 1},
	} {
		t.Run(test.name, func(t *testing.T) {
			tunnel := tunnelFECFor(test.servers)
			if tunnel != test.wantTunnel {
				t.Fatalf("NeedsTurnWSTunnel = %v, want %v", tunnel, test.wantTunnel)
			}
			f := newFECSender(tunnel)
			f.lossPerm.Store(3)
			f.rttMs.Store(20)
			f.sentRate.Store(300_000)
			f.congested.Store(false)

			// Priority 1: single small frame 1:1 parity.
			if got := f.groupSize(false, 1, 600, true); got != test.wantSingle1x {
				t.Errorf("single small frame groupSize = %d, want %d", got, test.wantSingle1x)
			}
			// Priority 1: 2-4 packet small frames keep their parity.
			if got := f.groupSize(false, 3, 600, true); got != fecSmallFrameMaxPkts {
				t.Errorf("small frame groupSize = %d, want %d", got, fecSmallFrameMaxPkts)
			}
			// Priority 2: IDR keyframes keep full protection.
			if got := f.groupSize(true, 20, 1200, false); got != 8 {
				t.Errorf("clean IDR groupSize = %d, want 8", got)
			}
			f.lossPerm.Store(30)
			if got := f.groupSize(true, 20, 1200, false); got != 4 {
				t.Errorf("lossy IDR groupSize = %d, want 4", got)
			}
			// Priority 3: normal high-bitrate P-frames unchanged.
			if got := f.groupSize(false, 20, 1200, false); got != 8 {
				t.Errorf("high-bitrate P-frame groupSize = %d, want 8", got)
			}
		})
	}
}

func TestTunnelKeepsNACKRTXAndPLI(t *testing.T) {
	for _, tunnel := range []bool{false, true} {
		f := newFECSender(tunnel)
		f.lossPerm.Store(3)
		f.rttMs.Store(20)
		f.sentRate.Store(300_000)
		p := newMeasuredPacer(300_000)
		s := &hostSession{}
		now := time.Now()
		s.updateProtection(now, p, 30, 50*time.Millisecond, 60*time.Millisecond)
		if p.bounded.repairShare < senderRTXShare {
			t.Errorf("tunnel=%v: RTX repairShare = %v, want >= %v", tunnel, p.bounded.repairShare, senderRTXShare)
		}
		if p.bounded.repairFraction() != p.bounded.repairShare {
			t.Errorf("tunnel=%v: repairFraction = %v, want %v", tunnel, p.bounded.repairFraction(), p.bounded.repairShare)
		}
		if !p.bounded.allowKey(now) {
			t.Errorf("tunnel=%v: PLI/key request must remain enabled", tunnel)
		}
		// NACK/RTX and PLI parameters are identical across tunnel and non-tunnel.
		if tunnel && p.bounded.repairShare != 0.25 {
			t.Errorf("tunnel repairShare = %v, want 0.25 (loss 30)", p.bounded.repairShare)
		}
		_ = f.Close()
		_ = p.Close()
	}
}
