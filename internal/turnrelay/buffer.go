// SPDX-License-Identifier: GPL-3.0-only
// OpenRemote original portions only. Copyright (c) 2026 pepedd864.
// See LICENSE and NOTICE (GPLv3 section 7(b) attribution). No warranty.
// Third-party materials retain their own licenses. See THIRD_PARTY.md.

package turnrelay

import (
	"log"
	"net"
	"sync"
	"time"

	"github.com/pion/turn/v4"
)

// TURN relay sockets forward bursty RTP/IDR traffic between the TCP control
// connection and the local UDP peer. Request 4 MiB with graceful fallback for
// lower kernel caps, matching the client's sizeICEUDPConn approach.
var relayUDPBufferSizes = [...]int{4 << 20, 2 << 20, 1 << 20}

func sizeRelayUDPConn(c *net.UDPConn) {
	for _, size := range relayUDPBufferSizes {
		if c.SetReadBuffer(size) == nil {
			break
		}
	}
	for _, size := range relayUDPBufferSizes {
		if c.SetWriteBuffer(size) == nil {
			break
		}
	}
}

// sizedRelayAddressGenerator tunes the underlying UDP socket before returning
// it to Pion and logs allocation failures at a low rate. It is used for the
// non-local relay path; localRelayGenerator applies the same helpers before
// wrapping the socket in localRelayConn.
type sizedRelayAddressGenerator struct {
	turn.RelayAddressGenerator
	minPort, maxPort uint16
}

func (g *sizedRelayAddressGenerator) AllocatePacketConn(network string, requestedPort int) (net.PacketConn, net.Addr, error) {
	conn, addr, err := g.RelayAddressGenerator.AllocatePacketConn(network, requestedPort)
	if err != nil {
		logAllocationFailure(g.minPort, g.maxPort, err)
		return nil, nil, err
	}
	if u, ok := conn.(*net.UDPConn); ok {
		sizeRelayUDPConn(u)
	}
	return conn, addr, nil
}

var allocationFailureLog = struct {
	mu         sync.Mutex
	last       time.Time
	suppressed int
}{}

func resetAllocationFailureLog() {
	allocationFailureLog.mu.Lock()
	allocationFailureLog.last = time.Time{}
	allocationFailureLog.suppressed = 0
	allocationFailureLog.mu.Unlock()
}

// logAllocationFailure emits at most one line per minute. The error comes from
// ListenPacket (or Pion's max-retry error) and never contains TURN credentials;
// Pion's own logger stays disabled because it can include usernames.
func logAllocationFailure(minPort, maxPort uint16, err error) {
	const interval = time.Minute
	now := time.Now()
	allocationFailureLog.mu.Lock()
	if now.Sub(allocationFailureLog.last) < interval {
		allocationFailureLog.suppressed++
		allocationFailureLog.mu.Unlock()
		return
	}
	suppressed := allocationFailureLog.suppressed
	allocationFailureLog.last = now
	allocationFailureLog.suppressed = 0
	allocationFailureLog.mu.Unlock()
	if suppressed > 0 {
		log.Printf("TURN allocation failed (ports %d-%d): %v; %d similar failure(s) suppressed", minPort, maxPort, err, suppressed)
		return
	}
	log.Printf("TURN allocation failed (ports %d-%d): %v", minPort, maxPort, err)
}
