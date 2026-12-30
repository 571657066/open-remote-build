// SPDX-License-Identifier: GPL-3.0-only
// OpenRemote original portions only. Copyright (c) 2026 pepedd864.
// See LICENSE and NOTICE (GPLv3 section 7(b) attribution). No warranty.
// Third-party materials retain their own licenses. See THIRD_PARTY.md.

package rtc

import (
	"bytes"
	"context"
	"encoding/binary"
	"errors"
	"net"
	"net/http"
	"net/http/httptest"
	"sync"
	"testing"
	"time"

	"github.com/coder/websocket"
)

type wsTestServer struct {
	srv      *httptest.Server
	messages chan []byte
}

func newWSTestServer(t *testing.T) *wsTestServer {
	t.Helper()
	s := &wsTestServer{messages: make(chan []byte, 4096)}
	s.srv = httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		ws, err := websocket.Accept(w, r, nil)
		if err != nil {
			return
		}
		defer ws.CloseNow()
		ws.SetReadLimit(-1)
		ctx, cancel := context.WithCancel(r.Context())
		defer cancel()
		for {
			_, msg, err := ws.Read(ctx)
			if err != nil {
				return
			}
			s.messages <- append([]byte(nil), msg...)
		}
	}))
	t.Cleanup(s.srv.Close)
	return s
}

func (s *wsTestServer) endpoint() string {
	return "http://" + s.srv.Listener.Addr().String()
}

func dialWSTestConn(t *testing.T, s *wsTestServer) *turnWSTunnelConn {
	t.Helper()
	endpoint, err := turnWSEndpoint(s.endpoint())
	if err != nil {
		t.Fatalf("turnWSEndpoint: %v", err)
	}
	d := &turnWSDialer{endpoint: endpoint}
	conn, err := d.Dial("", "")
	if err != nil {
		t.Fatalf("Dial: %v", err)
	}
	t.Cleanup(func() { _ = conn.Close() })
	return conn.(*turnWSTunnelConn)
}

func firstDiff(a, b []byte) int {
	for i := 0; i < len(a) && i < len(b); i++ {
		if a[i] != b[i] {
			return i
		}
	}
	return min(len(a), len(b))
}

func collectWSBytes(t *testing.T, s *wsTestServer, wantBytes int, timeout time.Duration) ([]byte, int) {
	t.Helper()
	var all []byte
	msgs := 0
	deadline := time.NewTimer(timeout)
	defer deadline.Stop()
	for len(all) < wantBytes {
		select {
		case msg := <-s.messages:
			all = append(all, msg...)
			msgs++
		case <-deadline.C:
			t.Fatalf("received %d/%d bytes in %d messages", len(all), wantBytes, msgs)
		}
	}
	return all, msgs
}

// 10 senders x 100 packets each: no packet is lost and each sender's packets
// stay in order across coalesced WebSocket messages.
func TestTurnWSTunnelConnConcurrentWrites(t *testing.T) {
	const senders, perSender, pktLen = 10, 100, 32
	s := newWSTestServer(t)
	conn := dialWSTestConn(t, s)

	var wg sync.WaitGroup
	errCh := make(chan error, senders*perSender)
	start := make(chan struct{})
	for id := 0; id < senders; id++ {
		wg.Add(1)
		go func(id int) {
			defer wg.Done()
			<-start
			pkt := make([]byte, pktLen)
			binary.BigEndian.PutUint32(pkt, uint32(id))
			for seq := 0; seq < perSender; seq++ {
				binary.BigEndian.PutUint32(pkt[4:8], uint32(seq))
				if _, err := conn.Write(pkt); err != nil {
					errCh <- err
					return
				}
			}
		}(id)
	}
	close(start)
	wg.Wait()
	close(errCh)
	for err := range errCh {
		t.Fatalf("Write: %v", err)
	}

	all, _ := collectWSBytes(t, s, senders*perSender*pktLen, 5*time.Second)
	if len(all) != senders*perSender*pktLen {
		t.Fatalf("received %d bytes, want %d", len(all), senders*perSender*pktLen)
	}
	next := make([]int, senders)
	for off := 0; off < len(all); off += pktLen {
		id := binary.BigEndian.Uint32(all[off : off+4])
		seq := binary.BigEndian.Uint32(all[off+4 : off+8])
		if id >= senders {
			t.Fatalf("bad sender id %d at offset %d", id, off)
		}
		if int(seq) != next[id] {
			t.Fatalf("sender %d: seq %d out of order (want %d)", id, seq, next[id])
		}
		next[id]++
	}
	for id, got := range next {
		if got != perSender {
			t.Errorf("sender %d: got %d packets, want %d", id, got, perSender)
		}
	}
}

// A lone small write must flush immediately without waiting for a coalescing
// timer.
func TestTurnWSTunnelConnSingleWriteImmediate(t *testing.T) {
	s := newWSTestServer(t)
	conn := dialWSTestConn(t, s)
	payload := []byte("isolated-small-write")
	started := time.Now()
	if _, err := conn.Write(payload); err != nil {
		t.Fatalf("Write: %v", err)
	}
	select {
	case msg := <-s.messages:
		elapsed := time.Since(started)
		if !bytes.Equal(msg, payload) {
			t.Fatalf("message = %q, want %q", msg, payload)
		}
		if elapsed >= 20*time.Millisecond {
			t.Fatalf("isolated write took %v, want < 20ms", elapsed)
		}
	case <-time.After(2 * time.Second):
		t.Fatal("isolated write never reached the server")
	}
}

// blockingConn holds the first Write call until released so all queued packets
// are guaranteed to be available for the non-blocking drain.
type blockingConn struct {
	net.Conn
	started chan struct{}
	release chan struct{}
	wrote   chan struct{}
	mu      sync.Mutex
	batches [][]byte
}

func (b *blockingConn) Write(p []byte) (int, error) {
	select {
	case b.started <- struct{}{}:
	default:
	}
	<-b.release
	b.mu.Lock()
	b.batches = append(b.batches, append([]byte(nil), p...))
	b.mu.Unlock()
	select {
	case b.wrote <- struct{}{}:
	default:
	}
	return len(p), nil
}

func (b *blockingConn) Close() error { return nil }

func (b *blockingConn) batchesCopy() [][]byte {
	b.mu.Lock()
	defer b.mu.Unlock()
	out := make([][]byte, len(b.batches))
	copy(out, b.batches)
	return out
}

// Fifty already-queued writes are merged into one <=16KiB WebSocket message.
func TestTurnWSTunnelConnBurstCoalesces(t *testing.T) {
	const count, pktLen = 50, 100
	bc := &blockingConn{started: make(chan struct{}, 1), release: make(chan struct{}), wrote: make(chan struct{}, 8)}
	close(bc.release)
	conn := &turnWSTunnelConn{
		Conn:   bc,
		done:   make(chan struct{}),
		writes: make(chan writeReq, turnWSWriteQueue),
	}
	var want []byte
	for i := 0; i < count; i++ {
		p := bytes.Repeat([]byte{byte(i)}, pktLen)
		want = append(want, p...)
		conn.writes <- writeReq{p: p, done: make(chan error, 1)}
	}
	go conn.writePump()
	defer conn.Close()
	select {
	case <-bc.wrote:
	case <-time.After(2 * time.Second):
		t.Fatal("pump never wrote a batch")
	}
	batches := bc.batchesCopy()
	if len(batches) != 1 {
		t.Fatalf("WS writes = %d, want 1 coalesced batch", len(batches))
	}
	if len(batches[0]) != count*pktLen || len(batches[0]) > turnWSBatchMax {
		t.Fatalf("batch size = %d, want %d (<= %d)", len(batches[0]), count*pktLen, turnWSBatchMax)
	}
	if !bytes.Equal(batches[0], want) {
		t.Fatal("coalesced payload mismatch or reordering")
	}
}

// When the bounded queue is full, Write blocks rather than growing without
// limit, and unblocks once the peer drains.
func TestTurnWSTunnelConnBoundedBackpressure(t *testing.T) {
	bc := &blockingConn{started: make(chan struct{}, 1), release: make(chan struct{})}
	conn := newTurnWSTunnelConn(nil, bc, nil)
	defer conn.Close()

	const writers = turnWSWriteQueue * 2
	queued := make(chan error, writers)
	for i := 0; i < writers; i++ {
		go func() {
			_, err := conn.Write([]byte("q"))
			queued <- err
		}()
	}
	<-bc.started
	deadline := time.Now().Add(2 * time.Second)
	for len(conn.writes) < turnWSWriteQueue && time.Now().Before(deadline) {
		time.Sleep(time.Millisecond)
	}
	if len(conn.writes) != turnWSWriteQueue {
		t.Fatalf("queue length = %d, want %d", len(conn.writes), turnWSWriteQueue)
	}
	select {
	case err := <-queued:
		t.Fatalf("Write %v succeeded while queue was full", err)
	case <-time.After(20 * time.Millisecond):
	}
	close(bc.release)
	for i := 0; i < writers; i++ {
		if err := <-queued; err != nil {
			t.Fatalf("queued Write: %v", err)
		}
	}
}

// Oversized writes are chunked to <=16KiB per WebSocket message in order.
func TestTurnWSTunnelConnLargeWriteChunked(t *testing.T) {
	s := newWSTestServer(t)
	conn := dialWSTestConn(t, s)
	payload := bytes.Repeat([]byte{0xAB}, turnWSBatchMax*2+1234)
	if _, err := conn.Write(payload); err != nil {
		t.Fatalf("Write: %v", err)
	}
	all, msgs := collectWSBytes(t, s, len(payload), 5*time.Second)
	if !bytes.Equal(all, payload) {
		t.Fatalf("large payload mismatch: got %d bytes, want %d; first diff at %d", len(all), len(payload), firstDiff(all, payload))
	}
	if msgs != 3 {
		t.Errorf("WS messages = %d, want 3", msgs)
	}
}

// Close and deadlines must unblock pending writes without deadlocking.
func TestTurnWSTunnelConnDeadlineAndClose(t *testing.T) {
	s := newWSTestServer(t)
	conn := dialWSTestConn(t, s)
	if _, ok := conn.LocalAddr().(*net.TCPAddr); !ok {
		t.Errorf("LocalAddr = %T, want *net.TCPAddr", conn.LocalAddr())
	}
	if _, ok := conn.RemoteAddr().(*net.TCPAddr); !ok {
		t.Errorf("RemoteAddr = %T, want *net.TCPAddr", conn.RemoteAddr())
	}

	// A deadline in the past fails writes promptly.
	if err := conn.SetWriteDeadline(time.Now().Add(-time.Second)); err != nil {
		t.Fatalf("SetWriteDeadline: %v", err)
	}
	// websocket.NetConn arms its deadline timer asynchronously.
	time.Sleep(10 * time.Millisecond)
	done := make(chan error, 1)
	go func() {
		_, err := conn.Write([]byte("deadline-write"))
		done <- err
	}()
	select {
	case err := <-done:
		if err == nil {
			t.Fatal("Write with past deadline succeeded")
		}
	case <-time.After(2 * time.Second):
		t.Fatal("Write with past deadline deadlocked")
	}
	if err := conn.SetDeadline(time.Time{}); err != nil {
		t.Fatalf("SetDeadline: %v", err)
	}
	if err := conn.Close(); err != nil {
		t.Fatalf("Close: %v", err)
	}
	if _, err := conn.Write([]byte("after-close")); !errors.Is(err, net.ErrClosed) {
		t.Fatalf("Write after Close = %v, want net.ErrClosed", err)
	}
	if err := conn.Close(); err != nil {
		t.Fatalf("second Close: %v", err)
	}
}

// Closing while writes are queued must release all of them.
func TestTurnWSTunnelConnCloseUnblocksQueuedWrites(t *testing.T) {
	bc := &blockingConn{started: make(chan struct{}, 1), release: make(chan struct{})}
	conn := newTurnWSTunnelConn(nil, bc, nil)
	done := make(chan error, 32)
	for i := 0; i < 32; i++ {
		go func() {
			_, err := conn.Write([]byte("queued"))
			done <- err
		}()
	}
	<-bc.started
	_ = conn.Close()
	close(bc.release)
	for i := 0; i < 32; i++ {
		select {
		case err := <-done:
			if err == nil {
				t.Fatal("queued Write succeeded after Close")
			}
		case <-time.After(2 * time.Second):
			t.Fatal("queued Write deadlocked after Close")
		}
	}
}
