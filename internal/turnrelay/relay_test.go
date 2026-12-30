// SPDX-License-Identifier: GPL-3.0-only
// OpenRemote original portions only. Copyright (c) 2026 pepedd864.
// See LICENSE and NOTICE (GPLv3 section 7(b) attribution). No warranty.
// Third-party materials retain their own licenses. See THIRD_PARTY.md.

package turnrelay

import (
	"bytes"
	"errors"
	"fmt"
	"log"
	"net"
	"strings"
	"sync"
	"syscall"
	"testing"
	"time"

	"github.com/pion/turn/v4"
)

func freeAllocationPortBase(t *testing.T, count int) uint16 {
	t.Helper()
	for base := 25000; base < 60000-count; base += 4 {
		conns := make([]net.PacketConn, 0, count)
		ok := true
		for p := base; p < base+count; p++ {
			c, err := net.ListenPacket("udp4", fmt.Sprintf("127.0.0.1:%d", p))
			if err != nil {
				ok = false
				break
			}
			conns = append(conns, c)
		}
		for _, c := range conns {
			_ = c.Close()
		}
		if ok {
			return uint16(base)
		}
	}
	t.Fatal("no free UDP port range")
	return 0
}

func TestSizeRelayUDPConnSocketBuffers(t *testing.T) {
	pc, err := net.ListenPacket("udp4", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	udp := pc.(*net.UDPConn)
	defer udp.Close()
	sizeRelayUDPConn(udp)
	rcv, err := socketOptionInt(udp, syscall.SO_RCVBUF)
	if err != nil {
		t.Fatalf("read SO_RCVBUF: %v", err)
	}
	snd, err := socketOptionInt(udp, syscall.SO_SNDBUF)
	if err != nil {
		t.Fatalf("read SO_SNDBUF: %v", err)
	}
	// Linux doubles/clamps requested values; do not hardcode 4 MiB.
	if rcv <= 0 || snd <= 0 {
		t.Fatalf("invalid socket buffers: rcv=%d snd=%d", rcv, snd)
	}
	t.Logf("allocation UDP socket SO_RCVBUF=%d SO_SNDBUF=%d (requested 4/2/1 MiB graceful fallback)", rcv, snd)
}

type failingGenerator struct {
	err error
}

func (f failingGenerator) Validate() error { return nil }

func (f failingGenerator) AllocatePacketConn(string, int) (net.PacketConn, net.Addr, error) {
	return nil, nil, f.err
}

func (f failingGenerator) AllocateConn(string, int) (net.Conn, net.Addr, error) {
	return nil, nil, f.err
}

func TestSizedRelayAddressGeneratorBuffersAndLogsSafely(t *testing.T) {
	base := freeAllocationPortBase(t, 8)
	portRange := &turn.RelayAddressGeneratorPortRange{
		RelayAddress: net.ParseIP("8.8.8.8").To4(),
		Address:      "0.0.0.0",
		MinPort:      base,
		MaxPort:      base + 7,
	}
	if err := portRange.Validate(); err != nil {
		t.Fatal(err)
	}
	g := &sizedRelayAddressGenerator{RelayAddressGenerator: portRange, minPort: base, maxPort: base + 7}
	conn, addr, err := g.AllocatePacketConn("udp4", 0)
	if err != nil {
		t.Fatal(err)
	}
	udp := conn.(*net.UDPConn)
	defer udp.Close()
	rcv, err := socketOptionInt(udp, syscall.SO_RCVBUF)
	if err != nil || rcv <= 0 {
		t.Fatalf("non-local path SO_RCVBUF=%d err=%v", rcv, err)
	}
	if got := addr.(*net.UDPAddr).Port; got < int(base) || got > int(base+7) {
		t.Fatalf("unexpected allocation port %d", got)
	}

	var buf bytes.Buffer
	old := log.Writer()
	log.SetOutput(&buf)
	defer log.SetOutput(old)
	resetAllocationFailureLog()
	secretLike := "OPENREMOTE_SUPER_SECRET_VALUE_1234567890"
	failing := &sizedRelayAddressGenerator{
		RelayAddressGenerator: failingGenerator{err: fmt.Errorf("bind %w", errors.New("address already in use"))},
		minPort:               49160,
		maxPort:               49259,
	}
	for i := 0; i < 3; i++ {
		if _, _, err := failing.AllocatePacketConn("udp4", 0); err == nil {
			t.Fatal("expected allocation failure")
		}
	}
	out := buf.String()
	if !strings.Contains(out, "49160-49259") || !strings.Contains(out, "address already in use") {
		t.Fatalf("allocation failure log missing port range or bind error: %q", out)
	}
	if strings.Count(out, "TURN allocation failed") != 1 {
		t.Fatalf("failure log must be rate-limited, got: %q", out)
	}
	if strings.Contains(out, secretLike) {
		t.Fatal("allocation failure log leaked credential")
	}
}

func TestLocalRelayGeneratorConcurrentAllocations(t *testing.T) {
	base := freeAllocationPortBase(t, 40)
	portRange := &turn.RelayAddressGeneratorPortRange{
		RelayAddress: net.ParseIP("8.8.8.8").To4(),
		Address:      "127.0.0.1",
		MinPort:      base,
		MaxPort:      base + 39,
	}
	if err := portRange.Validate(); err != nil {
		t.Fatal(err)
	}
	g := &localRelayGenerator{
		RelayAddressGeneratorPortRange: portRange,
		localIP:                        net.IPv4(127, 0, 0, 1).To4(),
		allocations:                    make(map[int]*localRelayConn),
	}

	const n = 20
	conns := make([]net.PacketConn, 0, n)
	ports := make([]int, 0, n)
	for i := 0; i < n; i++ {
		conn, addr, err := g.AllocatePacketConn("udp4", 0)
		if err != nil {
			t.Fatalf("allocation %d: %v", i, err)
		}
		conns = append(conns, conn)
		ports = append(ports, addr.(*net.UDPAddr).Port)
		udp := conn.(*localRelayConn).PacketConn.(*net.UDPConn)
		rcv, err := socketOptionInt(udp, syscall.SO_RCVBUF)
		if err != nil || rcv <= 0 {
			t.Fatalf("allocation %d SO_RCVBUF=%d err=%v", i, rcv, err)
		}
	}
	if len(g.allocations) != n {
		t.Fatalf("expected %d tracked allocations, got %d", n, len(g.allocations))
	}

	// Hairpin exchange: send to PublicIP:peerPort, receive with source restored
	// to PublicIP:senderPort (ICE pair matching depends on this rewrite).
	var wg sync.WaitGroup
	errs := make(chan error, n)
	for i := 0; i < n; i++ {
		wg.Add(1)
		go func(i int) {
			defer wg.Done()
			peerPort := ports[(i+1)%n]
			payload := []byte(fmt.Sprintf("datagram-from-%d", i))
			peer := &net.UDPAddr{IP: net.ParseIP("8.8.8.8"), Port: peerPort}
			receiver := conns[(i+1)%n]
			_ = receiver.SetReadDeadline(time.Now().Add(3 * time.Second))
			if _, err := conns[i].WriteTo(payload, peer); err != nil {
				errs <- fmt.Errorf("write %d: %w", i, err)
				return
			}
			buf := make([]byte, 256)
			gotN, from, err := receiver.ReadFrom(buf)
			if err != nil {
				errs <- fmt.Errorf("read %d: %w", i, err)
				return
			}
			if !bytes.Equal(buf[:gotN], payload) {
				errs <- fmt.Errorf("payload mismatch for %d: %q", i, buf[:gotN])
				return
			}
			wantFrom := &net.UDPAddr{IP: net.ParseIP("8.8.8.8"), Port: ports[i]}
			if from.String() != wantFrom.String() {
				errs <- fmt.Errorf("source address not restored for %d: got %s want %s", i, from, wantFrom)
			}
		}(i)
	}
	wg.Wait()
	close(errs)
	for err := range errs {
		t.Error(err)
	}

	for _, conn := range conns {
		if err := conn.Close(); err != nil {
			t.Fatalf("close allocation: %v", err)
		}
	}
	if len(g.allocations) != 0 {
		t.Fatalf("allocations map not cleaned on Close: %d remaining", len(g.allocations))
	}
}
