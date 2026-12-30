// SPDX-License-Identifier: GPL-3.0-only
// OpenRemote original portions only. Copyright (c) 2026 pepedd864.
// See LICENSE and NOTICE (GPLv3 section 7(b) attribution). No warranty.
// Third-party materials retain their own licenses. See THIRD_PARTY.md.

package main

import (
	"context"
	"crypto/rand"
	"encoding/json"
	"fmt"
	"io"
	"net"
	"net/http"
	"os"
	"path/filepath"
	"runtime"
	"strings"
	"sync"
	"sync/atomic"
	"testing"
	"time"

	"github.com/pepedd864/open-remote/internal/rtc"
	"github.com/pepedd864/open-remote/internal/signal"
	"github.com/pepedd864/open-remote/internal/turnrelay"
	"github.com/pion/webrtc/v4"
)

func TestParseSignalOptionsDefaultsAndValidation(t *testing.T) {
	opts, err := parseSignalOptions(nil)
	if err != nil {
		t.Fatalf("parse default signal options: %v", err)
	}
	if opts.RelayOnly {
		t.Fatal("signal -relay-only must default to false")
	}
	if opts.MaxSession != 4*time.Hour {
		t.Fatalf("signal -max-session default = %v, want 4h", opts.MaxSession)
	}
	if opts.StatusPage {
		t.Fatal("signal -status-page must default to false")
	}
	if opts.MailLogCodes {
		t.Fatal("signal -mail-log-codes must default to false")
	}
	if opts.UnixListen != "" {
		t.Fatalf("signal -unix-listen default = %q, want empty", opts.UnixListen)
	}
	if opts.TurnWSTarget != "127.0.0.1:3478" {
		t.Fatalf("signal -turn-ws-target default = %q", opts.TurnWSTarget)
	}
	if opts.Listen != "127.0.0.1:8080" {
		t.Fatalf("signal -listen default = %q", opts.Listen)
	}

	t.Setenv("OPENREMOTE_TURN_SECRET", turnrelay.NewSecret())
	custom, err := parseSignalOptions([]string{
		"-listen=127.0.0.1:18080", "-relay-only", "-status-page", "-mail-log-codes",
		"-unix-listen=/tmp/app.sock", "-max-session=24h", "-path-prefix=or,app/openremote",
		"-turn-tcp-url=turn:127.0.0.1:3478?transport=tcp",
	})
	if err != nil {
		t.Fatalf("parse custom signal options: %v", err)
	}
	if !custom.RelayOnly || !custom.StatusPage || !custom.MailLogCodes || custom.UnixListen != "/tmp/app.sock" || custom.MaxSession != 24*time.Hour {
		t.Fatalf("custom signal flags not preserved: %+v", custom)
	}
	if custom.PathPrefix != "or,app/openremote" || custom.TURNTCP != "turn:127.0.0.1:3478?transport=tcp" {
		t.Fatalf("custom signal path/turn flags not preserved: %+v", custom)
	}

	cases := []struct {
		name string
		args []string
	}{
		{"disable-relay and relay-only", []string{"-disable-relay", "-relay-only", "-turn-tcp-url=turn:127.0.0.1:3478?transport=tcp"}},
		{"relay-only without TURN", []string{"-relay-only"}},
		{"relay kbps too low", []string{"-relay-video-kbps=100"}},
		{"relay kbps too high", []string{"-relay-video-kbps=10001"}},
		{"max session too long", []string{"-max-session=25h"}},
		{"exposed broker without host key", []string{"-listen=0.0.0.0:18080"}},
		{"TURN without secret", []string{"-turn-tcp-url=turn:127.0.0.1:3478?transport=tcp"}},
		{"invalid trusted proxy", []string{"-trusted-proxy-ip=0.0.0.0"}},
		{"invalid max accounts", []string{"-max-accounts=0"}},
	}
	for _, tc := range cases {
		t.Run(tc.name, func(t *testing.T) {
			t.Setenv("OPENREMOTE_HOST_KEY", "")
			t.Setenv("OPENREMOTE_TURN_SECRET", "")
			if _, err := parseSignalOptions(tc.args); err == nil {
				t.Fatalf("expected error for args %v", tc.args)
			}
		})
	}
}

func emptyEnv(string) string { return "" }

func strictEnv(pairs map[string]string) func(string) string {
	return func(key string) string { return pairs[key] }
}

func TestParseNASArgsDefaultsAndEnv(t *testing.T) {
	opts, err := parseNASArgs(nil, emptyEnv)
	if err != nil {
		t.Fatalf("parse nas defaults: %v", err)
	}
	if opts.HTTPBind != "0.0.0.0" || opts.HTTPPort != 18080 || opts.TURNPort != 3478 || opts.DataDir != "/data" {
		t.Fatalf("unexpected nas HTTP/TURN/data defaults: %+v", opts)
	}
	if opts.PathPrefix != "or,app/openremote" || opts.GatewaySocket != "" {
		t.Fatalf("unexpected nas prefix/socket defaults: %+v", opts)
	}
	if opts.PublicIP == nil || opts.PublicIP.String() != "114.66.37.59" {
		t.Fatalf("unexpected nas public IP: %v", opts.PublicIP)
	}
	if opts.MinPort != 49160 || opts.MaxPort != 49259 {
		t.Fatalf("unexpected nas allocation port range: %d-%d", opts.MinPort, opts.MaxPort)
	}

	env := strictEnv(map[string]string{
		"HTTP_BIND": "127.0.0.1", "HTTP_PORT": "19080", "TURN_PORT": "13478",
		"DATA_DIR": t.TempDir(), "PATH_PREFIX": "custom,prefix",
		"GATEWAY_SOCKET": "/tmp/app.sock", "PUBLIC_IP": "8.8.8.8",
		"TURN_MIN_PORT": "40000", "TURN_MAX_PORT": "40010",
	})
	fromEnv, err := parseNASArgs(nil, env)
	if err != nil {
		t.Fatalf("parse nas env: %v", err)
	}
	if fromEnv.HTTPBind != "127.0.0.1" || fromEnv.HTTPPort != 19080 || fromEnv.TURNPort != 13478 ||
		fromEnv.PathPrefix != "custom,prefix" || fromEnv.GatewaySocket != "/tmp/app.sock" ||
		fromEnv.PublicIP.String() != "8.8.8.8" || fromEnv.MinPort != 40000 || fromEnv.MaxPort != 40010 {
		t.Fatalf("nas env overrides not applied: %+v", fromEnv)
	}
	flagsOverride, err := parseNASArgs([]string{"-http-port=19999", "-turn-min-port=39000"}, env)
	if err != nil {
		t.Fatalf("parse nas flags: %v", err)
	}
	if flagsOverride.HTTPPort != 19999 || flagsOverride.MinPort != 39000 || flagsOverride.MaxPort != 40010 {
		t.Fatalf("nas flags must override env: %+v", flagsOverride)
	}

	badEnvs := []map[string]string{
		{"PUBLIC_IP": "not-an-ip"},
		{"PUBLIC_IP": "127.0.0.1"},
		{"PUBLIC_IP": "192.168.1.1"},
		{"HTTP_PORT": "abc"},
		{"HTTP_PORT": "70000"},
		{"TURN_PORT": "0"},
		{"TURN_MIN_PORT": "70000"},
		{"TURN_MIN_PORT": "50000", "TURN_MAX_PORT": "40000"},
	}
	for _, bad := range badEnvs {
		if _, err := parseNASArgs(nil, strictEnv(bad)); err == nil {
			t.Fatalf("expected nas env error for %v", bad)
		}
	}
}

func TestBuildNASSignalConfig(t *testing.T) {
	opts, err := parseNASArgs(nil, strictEnv(map[string]string{"DATA_DIR": t.TempDir(), "GATEWAY_SOCKET": "/tmp/app.sock"}))
	if err != nil {
		t.Fatal(err)
	}
	sigOpts := buildNASSignalOptions(opts, "127.0.0.1:3478")
	cfg, handler := buildSignalServerConfig(sigOpts, nil, nil, nil, nil)
	if handler == nil {
		t.Fatal("expected root handler")
	}
	settingsPath := cfg.StatusSettingsPath
	if cfg.DisableEmailRegistration != true {
		t.Fatal("DisableEmailRegistration must be true")
	}
	if cfg.RelayOnly != true || cfg.RelayDisabled || cfg.RelayVideoBitrate != 0 {
		t.Fatalf("unexpected relay settings: %+v", cfg)
	}
	if cfg.MaxSession != 24*time.Hour || !cfg.StatusPage || cfg.TurnTunnelTarget != "127.0.0.1:3478" {
		t.Fatalf("unexpected session/status/tunnel settings: %+v", cfg)
	}
	if cfg.GatewaySocketPath != "/tmp/app.sock" {
		t.Fatalf("unexpected GatewaySocketPath %q", cfg.GatewaySocketPath)
	}
	wantSettings := filepath.Join(filepath.Join(opts.DataDir, "accounts"), "..", "server-settings.json")
	if filepath.Clean(settingsPath) != filepath.Clean(wantSettings) {
		t.Fatalf("settings path = %q, want %q", settingsPath, wantSettings)
	}
	if cfg.StatusSettingsPath != settingsPath {
		t.Fatalf("config StatusSettingsPath = %q, want %q", cfg.StatusSettingsPath, settingsPath)
	}
	if cfg.IssueICE == nil {
		t.Fatal("IssueICE missing")
	}
	servers := cfg.IssueICE(time.Now().Add(time.Hour))
	if len(servers) != 1 {
		t.Fatalf("expected exactly 1 ICE server, got %+v", servers)
	}
	if len(servers[0].URLs) != 1 || servers[0].URLs[0] != "turn:127.0.0.1:3478?transport=tcp" {
		t.Fatalf("unexpected ICE URLs: %+v", servers[0].URLs)
	}
	if servers[0].Username == "" || servers[0].Credential == "" {
		t.Fatal("IssueICE must return TURN credentials")
	}
	for _, u := range servers[0].URLs {
		if strings.Contains(strings.ToLower(u), "udp") || strings.HasPrefix(strings.ToLower(u), "stun:") {
			t.Fatalf("forbidden UDP/STUN URL: %q", u)
		}
	}
}

func TestLoadNASSecrets(t *testing.T) {
	secretA := turnrelay.NewSecret()
	secretB := turnrelay.NewSecret()

	t.Run("existing valid keys untouched", func(t *testing.T) {
		dir := t.TempDir()
		path := filepath.Join(dir, "secrets.txt")
		original := "OPENREMOTE_TURN_SECRET=" + secretA + "\r\n# comment\r\nOPENREMOTE_HOST_KEY=" + secretB + "\r\nEXTRA=value=with=equals\r\n"
		if err := os.WriteFile(path, []byte(original), 0o600); err != nil {
			t.Fatal(err)
		}
		before, err := os.Stat(path)
		if err != nil {
			t.Fatal(err)
		}
		time.Sleep(20 * time.Millisecond)
		hostKey, turnSecret, err := loadNASSecrets(dir, emptyEnv)
		if err != nil {
			t.Fatal(err)
		}
		if hostKey != secretB || turnSecret != secretA {
			t.Fatal("existing secret values changed")
		}
		after, err := os.Stat(path)
		if err != nil {
			t.Fatal(err)
		}
		got, err := os.ReadFile(path)
		if err != nil {
			t.Fatal(err)
		}
		if string(got) != original {
			t.Fatal("secrets.txt bytes were modified despite both valid keys existing")
		}
		if !after.ModTime().Equal(before.ModTime()) {
			t.Fatal("secrets.txt mtime changed despite both valid keys existing")
		}
	})

	t.Run("missing file created atomically", func(t *testing.T) {
		dir := t.TempDir()
		hostKey, turnSecret, err := loadNASSecrets(dir, emptyEnv)
		if err != nil {
			t.Fatal(err)
		}
		if len(hostKey) < 32 || len(turnSecret) < 32 || hostKey == turnSecret {
			t.Fatal("generated keys must be distinct and >=32 bytes")
		}
		path := filepath.Join(dir, "secrets.txt")
		data, err := os.ReadFile(path)
		if err != nil {
			t.Fatal(err)
		}
		content := string(data)
		if !strings.Contains(content, "OPENREMOTE_TURN_SECRET="+turnSecret+"\n") ||
			!strings.Contains(content, "OPENREMOTE_HOST_KEY="+hostKey+"\n") {
			t.Fatalf("unexpected secrets.txt format: %q", content)
		}
		if runtime.GOOS != "windows" {
			info, err := os.Stat(path)
			if err != nil {
				t.Fatal(err)
			}
			if info.Mode().Perm() != 0o600 {
				t.Fatalf("secrets.txt mode = %o, want 0600", info.Mode().Perm())
			}
		}
		// Old launcher-style parser compatibility.
		simple := make(map[string]string)
		for _, line := range strings.Split(strings.TrimSpace(content), "\n") {
			parts := strings.SplitN(line, "=", 2)
			if len(parts) == 2 {
				simple[parts[0]] = parts[1]
			}
		}
		if simple["OPENREMOTE_TURN_SECRET"] != turnSecret || simple["OPENREMOTE_HOST_KEY"] != hostKey {
			t.Fatal("old-style simple parser cannot read generated secrets.txt")
		}
		hostKey2, turnSecret2, err := loadNASSecrets(dir, emptyEnv)
		if err != nil || hostKey2 != hostKey || turnSecret2 != turnSecret {
			t.Fatal("second load must read back the same secrets")
		}
	})

	t.Run("one missing key preserves existing line", func(t *testing.T) {
		dir := t.TempDir()
		path := filepath.Join(dir, "secrets.txt")
		original := "OPENREMOTE_TURN_SECRET=" + secretA + "\n"
		if err := os.WriteFile(path, []byte(original), 0o600); err != nil {
			t.Fatal(err)
		}
		hostKey, turnSecret, err := loadNASSecrets(dir, emptyEnv)
		if err != nil {
			t.Fatal(err)
		}
		if turnSecret != secretA || len(hostKey) < 32 {
			t.Fatal("existing key lost or replacement key too short")
		}
		data, err := os.ReadFile(path)
		if err != nil {
			t.Fatal(err)
		}
		if !strings.HasPrefix(string(data), original) || !strings.Contains(string(data), "OPENREMOTE_HOST_KEY="+hostKey+"\n") {
			t.Fatalf("existing line not preserved: %q", string(data))
		}
	})

	t.Run("short existing key errors without overwriting", func(t *testing.T) {
		dir := t.TempDir()
		path := filepath.Join(dir, "secrets.txt")
		original := "OPENREMOTE_TURN_SECRET=too-short\nOPENREMOTE_HOST_KEY=" + secretB + "\n"
		if err := os.WriteFile(path, []byte(original), 0o600); err != nil {
			t.Fatal(err)
		}
		_, _, err := loadNASSecrets(dir, emptyEnv)
		if err == nil {
			t.Fatal("expected error for short TURN secret")
		}
		if strings.Contains(err.Error(), secretB) {
			t.Fatal("secret value leaked into error message")
		}
		data, err := os.ReadFile(path)
		if err != nil || string(data) != original {
			t.Fatal("short key file must not be overwritten")
		}
	})

	t.Run("explicit env takes precedence", func(t *testing.T) {
		dir := t.TempDir()
		hostKey, turnSecret, err := loadNASSecrets(dir, strictEnv(map[string]string{
			"OPENREMOTE_HOST_KEY": secretB, "OPENREMOTE_TURN_SECRET": secretA,
		}))
		if err != nil || hostKey != secretB || turnSecret != secretA {
			t.Fatalf("explicit env secrets not honored: %v", err)
		}
		if _, err := os.Stat(filepath.Join(dir, "secrets.txt")); !os.IsNotExist(err) {
			t.Fatal("explicit env should avoid creating secrets.txt")
		}
	})
}

// freeUDPPortRange finds count consecutive unbound UDP ports on 0.0.0.0.
func freeUDPPortRange(t *testing.T, count int) uint16 {
	t.Helper()
	for base := 24000; base < 60000-count; base += 4 {
		conns := make([]net.PacketConn, 0, count)
		ok := true
		for p := base; p < base+count; p++ {
			c, err := net.ListenPacket("udp4", fmt.Sprintf("0.0.0.0:%d", p))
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
	t.Fatal("no free UDP port range found")
	return 0
}

func freeTCPPort(t *testing.T) int {
	t.Helper()
	ln, err := net.Listen("tcp4", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	port := ln.Addr().(*net.TCPAddr).Port
	_ = ln.Close()
	return port
}

func waitForHealthz(t *testing.T, url string) {
	t.Helper()
	deadline := time.Now().Add(12 * time.Second)
	for time.Now().Before(deadline) {
		resp, err := http.Get(url + "/healthz")
		if err == nil {
			body, _ := io.ReadAll(resp.Body)
			_ = resp.Body.Close()
			if resp.StatusCode == http.StatusOK && strings.TrimSpace(string(body)) == "ok" {
				return
			}
		}
		time.Sleep(50 * time.Millisecond)
	}
	t.Fatalf("nas server at %s did not become healthy", url)
}

func startNASTestServer(t *testing.T, opts nasOptions) string {
	t.Helper()
	ctx, cancel := context.WithCancel(context.Background())
	done := make(chan error, 1)
	go func() { done <- runNASServer(ctx, opts) }()
	t.Cleanup(func() {
		cancel()
		select {
		case err := <-done:
			if err != nil && err != context.Canceled {
				t.Errorf("nas server shutdown: %v", err)
			}
		case <-time.After(10 * time.Second):
			t.Error("nas server did not shut down")
		}
	})
	base := fmt.Sprintf("http://%s:%d", opts.HTTPBind, opts.HTTPPort)
	waitForHealthz(t, base)
	return base
}

// tempNASDir uses a short path outside t.TempDir(): the shared status file
// logger keeps its log file open for the process lifetime, which would block
// Windows t.TempDir cleanup, and Windows AF_UNIX paths are length-limited.
func tempNASDir(t *testing.T) string {
	t.Helper()
	dir, err := os.MkdirTemp("", "or-nas-")
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() {
		if runtime.GOOS != "windows" {
			_ = os.RemoveAll(dir)
		}
	})
	return dir
}

func probeUnixSocket(path string) bool {
	ln, err := net.Listen("unix", path)
	if err != nil {
		return false
	}
	_ = ln.Close()
	_ = os.Remove(path)
	return true
}

func nasTestOptions(t *testing.T, rangeSize int) (nasOptions, string) {
	t.Helper()
	dir := tempNASDir(t)
	portBase := freeUDPPortRange(t, rangeSize)
	turnPort := freeTCPPort(t)
	httpPort := freeTCPPort(t)
	for httpPort == turnPort {
		httpPort = freeTCPPort(t)
	}
	hostKey, turnSecret, err := loadNASSecrets(dir, emptyEnv)
	if err != nil {
		t.Fatal(err)
	}
	gatewaySocket := ""
	sock := filepath.Join(dir, "app.sock")
	if probeUnixSocket(sock) {
		gatewaySocket = sock
	} else {
		t.Logf("Unix socket listener unavailable at %s, skipping Unix admin assertions", sock)
	}
	return nasOptions{
		HTTPBind:      "127.0.0.1",
		HTTPPort:      httpPort,
		TURNPort:      turnPort,
		DataDir:       dir,
		PathPrefix:    "or,app/openremote",
		GatewaySocket: gatewaySocket,
		PublicIP:      net.ParseIP("8.8.8.8"),
		MinPort:       portBase,
		MaxPort:       portBase + uint16(rangeSize-1),
		HostKey:       hostKey,
		TurnSecret:    turnSecret,
	}, dir
}

func createNASTestSession(t *testing.T, dataDir, base string) string {
	t.Helper()
	store, err := signal.OpenAccounts(filepath.Join(dataDir, "accounts"))
	if err != nil {
		t.Fatal(err)
	}
	if err := store.Register(signal.Credentials{User: "nas@example.com", Password: "Passw0rd123"}); err != nil {
		t.Fatal(err)
	}
	resp, err := http.Post(base+"/or/api/accounts/login", "application/json",
		strings.NewReader(`{"user":"nas@example.com","password":"Passw0rd123"}`))
	if err != nil {
		t.Fatal(err)
	}
	defer resp.Body.Close()
	body, err := io.ReadAll(resp.Body)
	if err != nil {
		t.Fatal(err)
	}
	if resp.StatusCode != http.StatusOK {
		t.Fatalf("account login = %d %s", resp.StatusCode, body)
	}
	var session struct {
		Token string `json:"token"`
	}
	if err := json.Unmarshal(body, &session); err != nil || session.Token == "" {
		t.Fatalf("account login response missing token: %s", body)
	}
	return session.Token
}

func randomBytes(n int) []byte {
	b := make([]byte, n)
	_, _ = rand.Read(b)
	return b
}

func makeNASRelayPair(t *testing.T, origin, token string, turnPort int, turnSecret string) (*webrtc.PeerConnection, *webrtc.PeerConnection, <-chan []byte) {
	t.Helper()
	user, pass := turnrelay.Credentials(turnSecret, time.Now().Add(time.Hour))
	turnURL := fmt.Sprintf("turn:127.0.0.1:%d?transport=tcp", turnPort)
	dialer, err := rtc.TurnWSDialer(origin, token)
	if err != nil {
		t.Fatal(err)
	}
	newPC := func() *webrtc.PeerConnection {
		se := webrtc.SettingEngine{}
		se.SetICEProxyDialer(dialer)
		api := webrtc.NewAPI(webrtc.WithSettingEngine(se))
		pc, err := api.NewPeerConnection(webrtc.Configuration{
			ICEServers:         []webrtc.ICEServer{{URLs: []string{turnURL}, Username: user, Credential: pass}},
			ICETransportPolicy: webrtc.ICETransportPolicyRelay,
		})
		if err != nil {
			t.Fatal(err)
		}
		return pc
	}
	offerPC := newPC()
	answerPC := newPC()
	t.Cleanup(func() { _ = offerPC.Close(); _ = answerPC.Close() })

	payload := make(chan []byte, 4)
	answerPC.OnDataChannel(func(dc *webrtc.DataChannel) {
		dc.OnMessage(func(msg webrtc.DataChannelMessage) {
			select {
			case payload <- append([]byte(nil), msg.Data...):
			default:
			}
		})
	})
	dc, err := offerPC.CreateDataChannel("probe", nil)
	if err != nil {
		t.Fatal(err)
	}
	dcOpen := make(chan struct{})
	dc.OnOpen(func() { close(dcOpen) })
	offerReady := webrtc.GatheringCompletePromise(offerPC)
	answerReady := webrtc.GatheringCompletePromise(answerPC)
	offer, err := offerPC.CreateOffer(nil)
	if err != nil {
		t.Fatal(err)
	}
	if err := offerPC.SetLocalDescription(offer); err != nil {
		t.Fatal(err)
	}
	<-offerReady
	if err := answerPC.SetRemoteDescription(*offerPC.LocalDescription()); err != nil {
		t.Fatal(err)
	}
	answer, err := answerPC.CreateAnswer(nil)
	if err != nil {
		t.Fatal(err)
	}
	if err := answerPC.SetLocalDescription(answer); err != nil {
		t.Fatal(err)
	}
	<-answerReady
	if err := offerPC.SetRemoteDescription(*answerPC.LocalDescription()); err != nil {
		t.Fatal(err)
	}
	connected := make(chan struct{}, 1)
	offerPC.OnConnectionStateChange(func(s webrtc.PeerConnectionState) {
		if s == webrtc.PeerConnectionStateConnected {
			select {
			case connected <- struct{}{}:
			default:
			}
		}
	})
	select {
	case <-connected:
	case <-time.After(20 * time.Second):
		t.Fatal("timed out waiting for WebRTC connection through nas relay")
	}
	select {
	case <-dcOpen:
	case <-time.After(8 * time.Second):
		t.Fatal("timed out waiting for DataChannel open")
	}
	msg := randomBytes(256)
	var sendErr error
	for i := 0; i < 10; i++ {
		sendErr = dc.Send(msg)
		if sendErr == nil {
			break
		}
		time.Sleep(50 * time.Millisecond)
	}
	if sendErr != nil {
		t.Fatalf("send relay payload: %v", sendErr)
	}
	select {
	case got := <-payload:
		if string(got) != string(msg) {
			t.Fatal("relay payload mismatch")
		}
	case <-time.After(8 * time.Second):
		t.Fatal("timed out waiting for relay DataChannel payload")
	}
	return offerPC, answerPC, payload
}

func TestNASLoopbackEndToEnd(t *testing.T) {
	opts, dataDir := nasTestOptions(t, 40)
	base := startNASTestServer(t, opts)
	token := createNASTestSession(t, dataDir, base)

	for _, prefix := range []string{"", "/or", "/app/openremote"} {
		resp, err := http.Get(base + prefix + "/healthz")
		if err != nil {
			t.Fatalf("GET %s/healthz: %v", prefix, err)
		}
		body, _ := io.ReadAll(resp.Body)
		_ = resp.Body.Close()
		if resp.StatusCode != http.StatusOK || strings.TrimSpace(string(body)) != "ok" {
			t.Fatalf("GET %s/healthz = %d %q", prefix, resp.StatusCode, body)
		}
	}

	// X-Trim-* admin trust is only valid on the Unix socket, never TCP loopback.
	req, err := http.NewRequest("GET", base+"/or/server-status/api/overview", nil)
	if err != nil {
		t.Fatal(err)
	}
	req.Header.Set("X-Trim-Isadmin", "true")
	req.Header.Set("X-Trim-Userid", "1")
	resp, err := http.DefaultClient.Do(req)
	if err != nil {
		t.Fatal(err)
	}
	_ = resp.Body.Close()
	if resp.StatusCode != http.StatusNotFound {
		t.Fatalf("TCP loopback must not be trusted as gateway admin, got %d", resp.StatusCode)
	}
	unixTrusted := false
	if opts.GatewaySocket != "" {
		unixClient := &http.Client{Transport: &http.Transport{
			DialContext: func(ctx context.Context, _, _ string) (net.Conn, error) {
				return (&net.Dialer{}).DialContext(ctx, "unix", opts.GatewaySocket)
			},
		}}
		ureq, err := http.NewRequest("GET", "http://unix/or/server-status/api/overview", nil)
		if err != nil {
			t.Fatal(err)
		}
		ureq.Header.Set("X-Trim-Isadmin", "true")
		ureq.Header.Set("X-Trim-Userid", "1")
		uresp, err := unixClient.Do(ureq)
		if err != nil {
			t.Logf("Unix socket unavailable on this platform, skipping Unix admin assertion: %v", err)
		} else {
			_, _ = io.Copy(io.Discard, uresp.Body)
			_ = uresp.Body.Close()
			if uresp.StatusCode == http.StatusOK {
				unixTrusted = true
			} else {
				t.Fatalf("Unix gateway admin request = %d, want 200", uresp.StatusCode)
			}
		}
	}
	if runtime.GOOS != "windows" && opts.GatewaySocket != "" && !unixTrusted {
		t.Fatal("Unix socket admin trust did not work on POSIX")
	}

	turnPort := opts.TURNPort
	_, _, _ = makeNASRelayPair(t, base+"/app/openremote", token, turnPort, opts.TurnSecret)

	// Three simultaneous pairs = six allocations against the enlarged pool.
	var wg sync.WaitGroup
	var failures atomic.Int32
	for i := 0; i < 3; i++ {
		wg.Add(1)
		go func(idx int) {
			defer wg.Done()
			origin := base + []string{"/or", "/app/openremote", ""}[idx%3]
			defer func() {
				if r := recover(); r != nil {
					failures.Add(1)
					t.Errorf("pair %d panicked: %v", idx, r)
				}
			}()
			makeNASRelayPair(t, origin, token, turnPort, opts.TurnSecret)
		}(i)
	}
	wg.Wait()
	if failures.Load() != 0 {
		t.Fatalf("%d concurrent relay pairs failed", failures.Load())
	}
}

func TestNASSmallAllocationPoolControl(t *testing.T) {
	opts, dataDir := nasTestOptions(t, 2)
	base := startNASTestServer(t, opts)
	token := createNASTestSession(t, dataDir, base)

	user, pass := turnrelay.Credentials(opts.TurnSecret, time.Now().Add(time.Hour))
	turnURL := fmt.Sprintf("turn:127.0.0.1:%d?transport=tcp", opts.TURNPort)
	dialer, err := rtc.TurnWSDialer(fmt.Sprintf("http://%s:%d/or", opts.HTTPBind, opts.HTTPPort), token)
	if err != nil {
		t.Fatal(err)
	}
	var pcs []*webrtc.PeerConnection
	for i := 0; i < 4; i++ {
		se := webrtc.SettingEngine{}
		se.SetICEProxyDialer(dialer)
		api := webrtc.NewAPI(webrtc.WithSettingEngine(se))
		pc, err := api.NewPeerConnection(webrtc.Configuration{
			ICEServers:         []webrtc.ICEServer{{URLs: []string{turnURL}, Username: user, Credential: pass}},
			ICETransportPolicy: webrtc.ICETransportPolicyRelay,
		})
		if err != nil {
			t.Fatal(err)
		}
		pcs = append(pcs, pc)
	}
	defer func() {
		for _, pc := range pcs {
			_ = pc.Close()
		}
	}()
	ready := make([]<-chan struct{}, len(pcs))
	for i, pc := range pcs {
		if _, err := pc.CreateDataChannel("probe", nil); err != nil {
			t.Fatal(err)
		}
		ready[i] = webrtc.GatheringCompletePromise(pc)
		offer, err := pc.CreateOffer(nil)
		if err != nil {
			t.Fatal(err)
		}
		if err := pc.SetLocalDescription(offer); err != nil {
			t.Fatal(err)
		}
	}
	for _, ch := range ready {
		select {
		case <-ch:
		case <-time.After(20 * time.Second):
			t.Fatal("gathering did not complete on 2-port pool")
		}
	}
	// One allocation can emit two SDP candidate lines (components 1 and 2),
	// so count distinct relay ports and PCs that obtained a relay candidate.
	relayPorts := make(map[string]struct{})
	pcsWithRelay := 0
	for _, pc := range pcs {
		hasRelay := false
		for _, line := range strings.Split(pc.LocalDescription().SDP, "\r\n") {
			if !strings.Contains(line, " typ relay") {
				continue
			}
			hasRelay = true
			fields := strings.Fields(line)
			for i, f := range fields {
				if f == "8.8.8.8" && i+1 < len(fields) {
					relayPorts[fields[i+1]] = struct{}{}
				}
			}
		}
		if hasRelay {
			pcsWithRelay++
		}
	}
	if len(relayPorts) == 0 || len(relayPorts) > 2 || pcsWithRelay > 2 {
		t.Fatalf("expected 1..2 relay allocations on 2-port pool, got %d ports across %d PCs", len(relayPorts), pcsWithRelay)
	}
}
