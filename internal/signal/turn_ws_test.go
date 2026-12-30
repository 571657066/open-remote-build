// SPDX-License-Identifier: GPL-3.0-only
// OpenRemote original portions only. Copyright (c) 2026 pepedd864.
// See LICENSE and NOTICE (GPLv3 section 7(b) attribution). No warranty.
// Third-party materials retain their own licenses. See THIRD_PARTY.md.

package signal

import (
	"bytes"
	"context"
	"crypto/rand"
	"errors"
	"io"
	"net"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
	"time"

	"github.com/coder/websocket"
)

func startTurnWSEchoBackend(t *testing.T) string {
	t.Helper()
	ln, err := net.Listen("tcp4", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { _ = ln.Close() })
	go func() {
		for {
			conn, err := ln.Accept()
			if err != nil {
				return
			}
			go func(c net.Conn) {
				defer c.Close()
				_, _ = io.Copy(c, c)
			}(conn)
		}
	}()
	return ln.Addr().String()
}

func turnWSServerForTest(t *testing.T, target string) (*httptest.Server, string) {
	t.Helper()
	store := accountsForTest(t)
	if err := store.register(Credentials{User: "ws@example.com", Password: "Passw0rd123"}); err != nil {
		t.Fatal(err)
	}
	session, err := store.createSession("ws@example.com", nil, "")
	if err != nil {
		t.Fatal(err)
	}
	handler := NewServer(ServerConfig{Accounts: store, TurnTunnelTarget: target})
	srv := httptest.NewServer(handler)
	t.Cleanup(srv.Close)
	return srv, session.Token
}

func dialTurnWS(t *testing.T, wsURL, token string) *websocket.Conn {
	t.Helper()
	ctx, cancel := context.WithTimeout(context.Background(), 5*time.Second)
	defer cancel()
	header := make(http.Header)
	if token != "" {
		header.Set("Authorization", "Bearer "+token)
	}
	ws, _, err := websocket.Dial(ctx, wsURL, &websocket.DialOptions{HTTPHeader: header})
	if err != nil {
		t.Fatalf("dial turn-ws: %v", err)
	}
	t.Cleanup(func() { _ = ws.CloseNow() })
	return ws
}

func TestTurnWSReadLimitAndLargeStream(t *testing.T) {
	backend := startTurnWSEchoBackend(t)
	srv, token := turnWSServerForTest(t, backend)
	wsURL := "ws" + strings.TrimPrefix(srv.URL, "http") + "/api/turn-ws"

	// 401 without Bearer token remains enforced.
	ctx, cancel := context.WithTimeout(context.Background(), 5*time.Second)
	_, resp, err := websocket.Dial(ctx, wsURL, nil)
	cancel()
	if err == nil || resp == nil || resp.StatusCode != http.StatusUnauthorized {
		t.Fatalf("expected 401 without Bearer, got err=%v resp=%v", err, resp)
	}
	if resp != nil && resp.Body != nil {
		_ = resp.Body.Close()
	}

	ws := dialTurnWS(t, wsURL, token)
	oversized := make([]byte, (128<<10)+1)
	_, _ = rand.Read(oversized)
	writeCtx, writeCancel := context.WithTimeout(context.Background(), 5*time.Second)
	writeErr := ws.Write(writeCtx, websocket.MessageBinary, oversized)
	writeCancel()
	if writeErr != nil {
		t.Fatalf("write oversized message: %v", writeErr)
	}
	// The echo backend may return chunks that were read before the limit
	// tripped; keep reading until the server closes with 1009.
	readCtx, readCancel := context.WithTimeout(context.Background(), 5*time.Second)
	var readErr error
	for {
		_, _, readErr = ws.Read(readCtx)
		if readErr != nil {
			break
		}
	}
	readCancel()
	var closeErr websocket.CloseError
	if !errors.As(readErr, &closeErr) || closeErr.Code != websocket.StatusMessageTooBig {
		t.Fatalf("expected websocket 1009 message too big, got %v", readErr)
	}

	// 70 KiB exceeds the old nominal 64 KiB limit but must pass under 128 KiB.
	ws = dialTurnWS(t, wsURL, token)
	medium := make([]byte, 70<<10)
	_, _ = rand.Read(medium)
	readDone := make(chan error, 1)
	go func() {
		buf := make([]byte, len(medium))
		total := 0
		for total < len(buf) {
			c, cancel := context.WithTimeout(context.Background(), 5*time.Second)
			_, b, err := ws.Read(c)
			cancel()
			if err != nil {
				readDone <- err
				return
			}
			total += copy(buf[total:], b)
		}
		if !bytes.Equal(buf, medium) {
			readDone <- errors.New("70 KiB echo mismatch")
			return
		}
		readDone <- nil
	}()
	c, cancel := context.WithTimeout(context.Background(), 5*time.Second)
	err = ws.Write(c, websocket.MessageBinary, medium)
	cancel()
	if err != nil {
		t.Fatalf("write 70 KiB message: %v", err)
	}
	select {
	case err := <-readDone:
		if err != nil {
			t.Fatal(err)
		}
	case <-time.After(10 * time.Second):
		t.Fatal("timed out waiting for 70 KiB echo")
	}

	// Bidirectional byte stream >512 KiB, deliberately not a multiple of 32 KiB.
	payload := make([]byte, 512*1024+137)
	_, _ = rand.Read(payload)
	ws = dialTurnWS(t, wsURL, token)
	streamDone := make(chan error, 1)
	go func() {
		got := make([]byte, 0, len(payload))
		for len(got) < len(payload) {
			c, cancel := context.WithTimeout(context.Background(), 10*time.Second)
			_, b, err := ws.Read(c)
			cancel()
			if err != nil {
				streamDone <- err
				return
			}
			got = append(got, b...)
		}
		if !bytes.Equal(got, payload) {
			streamDone <- errors.New("512 KiB+ stream echo mismatch")
			return
		}
		streamDone <- nil
	}()
	for off := 0; off < len(payload); off += 24 << 10 {
		end := off + (24 << 10)
		if end > len(payload) {
			end = len(payload)
		}
		c, cancel := context.WithTimeout(context.Background(), 10*time.Second)
		err := ws.Write(c, websocket.MessageBinary, payload[off:end])
		cancel()
		if err != nil {
			t.Fatalf("write stream chunk at %d: %v", off, err)
		}
	}
	select {
	case err := <-streamDone:
		if err != nil {
			t.Fatal(err)
		}
	case <-time.After(20 * time.Second):
		t.Fatal("timed out waiting for 512 KiB+ stream echo")
	}
}

func TestTurnWSTunnelDisabledReturns404(t *testing.T) {
	backend := startTurnWSEchoBackend(t)
	srv, token := turnWSServerForTest(t, "")
	wsURL := "ws" + strings.TrimPrefix(srv.URL, "http") + "/api/turn-ws"
	ctx, cancel := context.WithTimeout(context.Background(), 5*time.Second)
	defer cancel()
	header := make(http.Header)
	header.Set("Authorization", "Bearer "+token)
	_, resp, err := websocket.Dial(ctx, wsURL, &websocket.DialOptions{HTTPHeader: header})
	if err == nil || resp == nil || resp.StatusCode != http.StatusNotFound {
		t.Fatalf("expected 404 when TurnTunnelTarget empty, got err=%v resp=%v", err, resp)
	}
	if resp != nil && resp.Body != nil {
		_ = resp.Body.Close()
	}
	_ = backend
}
