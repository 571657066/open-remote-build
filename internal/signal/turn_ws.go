// SPDX-License-Identifier: GPL-3.0-only
// OpenRemote original portions only. Copyright (c) 2026 pepedd864.
// See LICENSE and NOTICE (GPLv3 section 7(b) attribution). No warranty.
// Third-party materials retain their own licenses. See THIRD_PARTY.md.

package signal

import (
	"context"
	"io"
	"net"
	"net/http"
	"sync"
	"time"

	"github.com/coder/websocket"
)

// turnWSMaxMessageRead is the maximum single WebSocket message accepted on
// websocket.NetConn. It must be set AFTER websocket.NetConn because NetConn
// calls SetReadLimit(-1) internally. 128 KiB leaves headroom above the largest
// TURN ChannelData (65535 data bytes + 4-byte header = 65539 B) and above the
// 32 KiB io.Copy read blocks sent from the backend, while still rejecting
// abnormal oversized messages.
const turnWSMaxMessageRead = 128 << 10

// turnWebSocket bridges an authenticated WebSocket to the local TURN TCP server
// so WebRTC media relay works through a single HTTPS reverse-proxy port (e.g. /or).
func (b *broker) turnWebSocket(w http.ResponseWriter, r *http.Request) {
	if b.config.TurnTunnelTarget == "" {
		http.NotFound(w, r)
		return
	}
	if _, ok := b.config.Accounts.authenticate(r.Header.Get("Authorization")); !ok {
		accountError(w, http.StatusUnauthorized, "请重新登录")
		return
	}
	select {
	case b.connections <- struct{}{}:
	default:
		accountError(w, http.StatusTooManyRequests, "设备连接过多")
		return
	}
	defer func() { <-b.connections }()

	// Permessage-deflate is pointless for DTLS-SRTP ciphertext and wastes CPU.
	ws, err := websocket.Accept(w, r, &websocket.AcceptOptions{CompressionMode: websocket.CompressionDisabled})
	if err != nil {
		return
	}

	backend, err := net.DialTimeout("tcp", b.config.TurnTunnelTarget, 5*time.Second)
	if err != nil {
		_ = ws.CloseNow()
		return
	}
	if tcp, ok := backend.(*net.TCPConn); ok {
		if err := tcp.SetNoDelay(true); err != nil {
			_ = backend.Close()
			_ = ws.CloseNow()
			return
		}
	}
	defer func() { _ = backend.Close() }()

	ctx, cancel := context.WithCancel(context.Background())
	defer cancel()

	nc := websocket.NetConn(ctx, ws, websocket.MessageBinary)
	ws.SetReadLimit(turnWSMaxMessageRead)
	var once sync.Once
	shutdown := func() {
		once.Do(func() {
			cancel()
			_ = ws.CloseNow()
			_ = backend.Close()
		})
	}
	defer shutdown()

	go func() {
		_, _ = io.Copy(backend, nc)
		shutdown()
	}()
	_, _ = io.Copy(nc, backend)
	shutdown()
}
