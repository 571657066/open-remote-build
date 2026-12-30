// SPDX-License-Identifier: GPL-3.0-only
// OpenRemote original portions only. Copyright (c) 2026 pepedd864.
// See LICENSE and NOTICE (GPLv3 section 7(b) attribution). No warranty.
// Third-party materials retain their own licenses. See THIRD_PARTY.md.

package rtc

import (
	"context"
	"errors"
	"fmt"
	"net"
	"net/http"
	"net/http/httptest"
	"strings"
	"sync"
	"testing"
	"time"

	"github.com/coder/websocket"
	sigproto "github.com/pepedd864/open-remote/internal/signal/proto"
	"github.com/pion/transport/v5"
	"github.com/pion/transport/v5/stdnet"
	"github.com/pion/webrtc/v4"
)

// multiIPv4Net presents three distinct local IPv4 addresses to Pion's ICE
// gatherer without touching the host's network interfaces.
type multiIPv4Net struct {
	transport.Net
	ifaces []*transport.Interface
}

func newMultiIPv4Net(t *testing.T) *multiIPv4Net {
	t.Helper()
	base, err := stdnet.NewNet()
	if err != nil {
		t.Fatalf("stdnet.NewNet: %v", err)
	}
	n := &multiIPv4Net{Net: base}
	for i, ip := range []string{"10.17.0.1", "10.17.0.2", "10.17.0.3"} {
		iface := transport.NewInterface(net.Interface{
			Index: i + 1,
			Name:  fmt.Sprintf("fake-eth%d", i),
			Flags: net.FlagUp | net.FlagRunning,
		})
		iface.AddAddress(&net.IPNet{IP: net.ParseIP(ip).To4(), Mask: net.CIDRMask(24, 32)})
		n.ifaces = append(n.ifaces, iface)
	}
	return n
}

func (n *multiIPv4Net) Interfaces() ([]*transport.Interface, error) { return n.ifaces, nil }

type countingDialer struct {
	mu    sync.Mutex
	dials int
}

func (d *countingDialer) Dial(_, _ string) (net.Conn, error) {
	d.mu.Lock()
	d.dials++
	d.mu.Unlock()
	return nil, errors.New("test dialer stopped")
}

func (d *countingDialer) count() int {
	d.mu.Lock()
	defer d.mu.Unlock()
	return d.dials
}

func stubRoutedInterfaces(t *testing.T) {
	t.Helper()
	prev := routedInterfaceFilter
	routedInterfaceFilter = func() func(string) bool {
		return func(string) bool { return true }
	}
	t.Cleanup(func() { routedInterfaceFilter = prev })
}

// pure tunnel message uses the loopback TCP TURN URL advertised by the server
// and tunneled through /api/turn-ws.
func turnWSMessage(relayOnly bool) sigproto.Message {
	return sigproto.Message{
		RelayOnly:  relayOnly,
		Trickle:    true,
		Account:    true,
		ICEServers: []sigproto.ICEServer{{URLs: []string{"turn:127.0.0.1:3478?transport=tcp"}, Username: "u", Credential: "p"}},
	}
}

// A pure TCP/WS tunnel session must open one TURN TCP proxy dial per peer
// connection, not one per local IPv4 address. Non-tunnel paths keep the
// original per-address filtering.
func TestTurnWSTunnelConvergesSingleLocalIPv4(t *testing.T) {
	stubRoutedInterfaces(t)
	otherTURN := sigproto.ICEServer{URLs: []string{"turn:203.0.113.9:3478?transport=tcp"}, Username: "u", Credential: "p"}
	for _, test := range []struct {
		name  string
		msg   sigproto.Message
		setup func(*webrtc.SettingEngine, sigproto.Message)
		want  int
	}{
		{
			name:  "nomination pure tunnel",
			msg:   turnWSMessage(true),
			setup: func(se *webrtc.SettingEngine, msg sigproto.Message) { ConfigureNomination(se, msg, true) },
			want:  1,
		},
		{
			name:  "handoff pure tunnel",
			msg:   turnWSMessage(true),
			setup: func(se *webrtc.SettingEngine, msg sigproto.Message) { ConfigureHandoff(se, msg.RelayOnly, msg.ICEServers) },
			want:  1,
		},
		{
			name:  "LimitPaths pure tunnel",
			msg:   turnWSMessage(true),
			setup: func(se *webrtc.SettingEngine, msg sigproto.Message) { LimitPaths(se, msg.ICEServers...) },
			want:  1,
		},
		{
			name:  "nomination relay only non-WS TURN keeps filtering",
			msg:   sigproto.Message{RelayOnly: true, Trickle: true, ICEServers: []sigproto.ICEServer{otherTURN}},
			setup: func(se *webrtc.SettingEngine, msg sigproto.Message) { ConfigureNomination(se, msg, true) },
			want:  3,
		},
		{
			name:  "nomination non-relay-only keeps filtering",
			msg:   turnWSMessage(false),
			setup: func(se *webrtc.SettingEngine, msg sigproto.Message) { ConfigureNomination(se, msg, true) },
			want:  3,
		},
		{
			name:  "handoff non-WS TURN keeps filtering",
			msg:   sigproto.Message{RelayOnly: true, Trickle: true, ICEServers: []sigproto.ICEServer{otherTURN}},
			setup: func(se *webrtc.SettingEngine, msg sigproto.Message) { ConfigureHandoff(se, msg.RelayOnly, msg.ICEServers) },
			want:  3,
		},
		{
			name:  "LimitPaths without servers keeps filtering",
			msg:   turnWSMessage(true),
			setup: func(se *webrtc.SettingEngine, _ sigproto.Message) { LimitPaths(se) },
			want:  3,
		},
	} {
		t.Run(test.name, func(t *testing.T) {
			var se webrtc.SettingEngine
			test.setup(&se, test.msg)
			se.SetNet(newMultiIPv4Net(t))
			dialer := &countingDialer{}
			se.SetICEProxyDialer(dialer)
			pc, err := webrtc.NewAPI(webrtc.WithSettingEngine(se)).NewPeerConnection(PeerConfig(test.msg))
			if err != nil {
				t.Fatalf("NewPeerConnection: %v", err)
			}
			defer pc.Close()
			if _, err := pc.CreateDataChannel("probe", nil); err != nil {
				t.Fatalf("CreateDataChannel: %v", err)
			}
			offer, err := pc.CreateOffer(nil)
			if err != nil {
				t.Fatalf("CreateOffer: %v", err)
			}
			ctx, cancel := context.WithTimeout(context.Background(), 5*time.Second)
			defer cancel()
			if err := Gather(ctx, pc, offer, 3*time.Second); err != nil {
				t.Fatalf("Gather: %v", err)
			}
			if got := dialer.count(); got != test.want {
				t.Errorf("TURN proxy dials = %d, want %d", got, test.want)
			}
		})
	}
}

func TestNeedsTurnWSTunnelGate(t *testing.T) {
	for _, test := range []struct {
		name string
		urls []string
		want bool
	}{
		{"loopback tcp", []string{"turn:127.0.0.1:3478?transport=tcp"}, true},
		{"localhost tcp", []string{"turn:LOCALHOST:3478?transport=tcp"}, true},
		{"public tcp", []string{"turn:203.0.113.9:3478?transport=tcp"}, false},
		{"loopback udp", []string{"turn:127.0.0.1:3478?transport=udp"}, false},
		{"stun", []string{"stun:127.0.0.1:3478"}, false},
	} {
		got := NeedsTurnWSTunnel([]sigproto.ICEServer{{URLs: test.urls}})
		if got != test.want {
			t.Errorf("%s: NeedsTurnWSTunnel = %v, want %v", test.name, got, test.want)
		}
	}
}

// websocket.NetConn resets the read limit to -1, so the TURN WS read limit
// must be installed after NetConn is constructed.
func TestTurnWSDialerReadLimitAfterNetConn(t *testing.T) {
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		ws, err := websocket.Accept(w, r, nil)
		if err != nil {
			return
		}
		defer ws.CloseNow()
		_ = ws.Write(r.Context(), websocket.MessageBinary, make([]byte, turnWSMaxFrame+4096))
	}))
	defer srv.Close()

	endpoint, err := turnWSEndpoint("http://" + strings.TrimPrefix(srv.URL, "http://"))
	if err != nil {
		t.Fatalf("turnWSEndpoint: %v", err)
	}
	d := &turnWSDialer{endpoint: endpoint}
	conn, err := d.Dial("", "")
	if err != nil {
		t.Fatalf("Dial: %v", err)
	}
	defer conn.Close()
	_ = conn.SetReadDeadline(time.Now().Add(3 * time.Second))
	buf := make([]byte, 4096)
	var readErr error
	for {
		if _, readErr = conn.Read(buf); readErr != nil {
			break
		}
	}
	if !errors.Is(readErr, websocket.ErrMessageTooBig) {
		t.Fatalf("Read error = %v, want websocket.ErrMessageTooBig", readErr)
	}
}
