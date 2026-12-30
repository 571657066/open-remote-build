// SPDX-License-Identifier: GPL-3.0-only
// OpenRemote original portions only. Copyright (c) 2026 pepedd864.
// See LICENSE and NOTICE (GPLv3 section 7(b) attribution). No warranty.
// Third-party materials retain their own licenses. See THIRD_PARTY.md.

package main

import (
	"bytes"
	"context"
	"flag"
	"fmt"
	"log"
	"net"
	"net/netip"
	"os"
	"path/filepath"
	"strconv"
	"strings"
	"time"

	"github.com/pepedd864/open-remote/internal/signal"
	"github.com/pepedd864/open-remote/internal/turnrelay"
)

const nasUsage = `usage: open-remote nas [args]

Run the all-in-one NAS server: built-in TURN (loopback TCP) plus the signaling,
account, and admin web server. Media is relayed purely over TCP/WebSocket.

environment (flags of the same name override them):
  HTTP_BIND        HTTP listen address (default 0.0.0.0)
  HTTP_PORT        HTTP listen port (default 18080)
  TURN_PORT        loopback TURN TCP/UDP listen port (default 3478)
  DATA_DIR         persistent data directory (default /data)
  PATH_PREFIX      comma-separated URL prefixes (default or,app/openremote)
  GATEWAY_SOCKET   fnOS unified gateway Unix socket (default empty)
  PUBLIC_IP        public IPv4 advertised in TURN allocations (default 114.66.37.59)
  TURN_MIN_PORT    lowest allocation UDP port (default 49160)
  TURN_MAX_PORT    highest allocation UDP port (default 49259)
  OPENREMOTE_TURN_SECRET / OPENREMOTE_HOST_KEY  optional explicit secrets (>=32 bytes);
                   otherwise <DATA_DIR>/secrets.txt is loaded and persisted
`

const (
	nasDefaultHTTPBind     = "0.0.0.0"
	nasDefaultHTTPPort     = 18080
	nasDefaultTURNPort     = 3478
	nasDefaultDataDir      = "/data"
	nasDefaultPathPrefix   = "or,app/openremote"
	nasDefaultPublicIP     = "114.66.37.59"
	nasDefaultMinPort      = 49160
	nasDefaultMaxPort      = 49259
	nasSecretTurnSecretKey = "OPENREMOTE_TURN_SECRET"
	nasSecretHostKeyKey    = "OPENREMOTE_HOST_KEY"
)

type nasOptions struct {
	HTTPBind      string
	HTTPPort      int
	TURNPort      int
	DataDir       string
	PathPrefix    string
	GatewaySocket string
	PublicIP      net.IP
	MinPort       uint16
	MaxPort       uint16
	HostKey       string
	TurnSecret    string
}

var nasNonPublicRanges = []netip.Prefix{
	netip.MustParsePrefix("0.0.0.0/8"),
	netip.MustParsePrefix("100.64.0.0/10"),
	netip.MustParsePrefix("192.0.0.0/24"),
	netip.MustParsePrefix("192.0.2.0/24"),
	netip.MustParsePrefix("198.18.0.0/15"),
	netip.MustParsePrefix("198.51.100.0/24"),
	netip.MustParsePrefix("203.0.113.0/24"),
	netip.MustParsePrefix("240.0.0.0/4"),
}

func isPublicIPv4(ip net.IP) bool {
	addr, ok := netip.AddrFromSlice(ip)
	addr = addr.Unmap()
	if !ok || !addr.Is4() || !addr.IsGlobalUnicast() || addr.IsPrivate() {
		return false
	}
	for _, prefix := range nasNonPublicRanges {
		if prefix.Contains(addr) {
			return false
		}
	}
	return true
}

func envOr(getenv func(string) string, key, fallback string) string {
	if v := strings.TrimSpace(getenv(key)); v != "" {
		return v
	}
	return fallback
}

func envPort(getenv func(string) string, key string, fallback int) (int, error) {
	raw := strings.TrimSpace(getenv(key))
	if raw == "" {
		return fallback, nil
	}
	port, err := strconv.Atoi(raw)
	if err != nil || port < 1 || port > 65535 {
		return 0, fmt.Errorf("invalid %s %q", key, raw)
	}
	return port, nil
}

func parseNASArgs(args []string, getenv func(string) string) (nasOptions, error) {
	httpPort, err := envPort(getenv, "HTTP_PORT", nasDefaultHTTPPort)
	if err != nil {
		return nasOptions{}, err
	}
	turnPort, err := envPort(getenv, "TURN_PORT", nasDefaultTURNPort)
	if err != nil {
		return nasOptions{}, err
	}
	minPort, err := envPort(getenv, "TURN_MIN_PORT", nasDefaultMinPort)
	if err != nil {
		return nasOptions{}, err
	}
	maxPort, err := envPort(getenv, "TURN_MAX_PORT", nasDefaultMaxPort)
	if err != nil {
		return nasOptions{}, err
	}
	flags := flag.NewFlagSet("nas", flag.ContinueOnError)
	httpBind := flags.String("http-bind", envOr(getenv, "HTTP_BIND", nasDefaultHTTPBind), "HTTP listen address")
	flagHTTPPort := flags.Int("http-port", httpPort, "HTTP listen port")
	flagTURNPort := flags.Int("turn-port", turnPort, "loopback TURN TCP/UDP listen port")
	dataDir := flags.String("data-dir", envOr(getenv, "DATA_DIR", nasDefaultDataDir), "persistent data directory")
	pathPrefix := flags.String("path-prefix", envOr(getenv, "PATH_PREFIX", nasDefaultPathPrefix), "comma-separated URL prefixes")
	gatewaySocket := flags.String("gateway-socket", envOr(getenv, "GATEWAY_SOCKET", ""), "fnOS unified gateway Unix socket")
	publicIP := flags.String("public-ip", envOr(getenv, "PUBLIC_IP", nasDefaultPublicIP), "public IPv4 advertised in allocations")
	flagMinPort := flags.Int("turn-min-port", minPort, "lowest allocation UDP port")
	flagMaxPort := flags.Int("turn-max-port", maxPort, "highest allocation UDP port")
	if err := flags.Parse(args); err != nil {
		return nasOptions{}, err
	}
	ip := net.ParseIP(*publicIP)
	if ip == nil || !isPublicIPv4(ip) {
		return nasOptions{}, fmt.Errorf("PUBLIC_IP must be a public IPv4 address")
	}
	if *flagHTTPPort < 1 || *flagHTTPPort > 65535 || *flagTURNPort < 1 || *flagTURNPort > 65535 ||
		*flagMinPort < 1 || *flagMinPort > 65535 || *flagMaxPort < 1 || *flagMaxPort > 65535 || *flagMinPort > *flagMaxPort {
		return nasOptions{}, fmt.Errorf("invalid NAS listen or TURN allocation port range")
	}
	if strings.TrimSpace(*dataDir) == "" {
		return nasOptions{}, fmt.Errorf("DATA_DIR must not be empty")
	}
	opts := nasOptions{
		HTTPBind:      strings.TrimSpace(*httpBind),
		HTTPPort:      *flagHTTPPort,
		TURNPort:      *flagTURNPort,
		DataDir:       strings.TrimSpace(*dataDir),
		PathPrefix:    strings.TrimSpace(*pathPrefix),
		GatewaySocket: strings.TrimSpace(*gatewaySocket),
		PublicIP:      ip.To4(),
		MinPort:       uint16(*flagMinPort),
		MaxPort:       uint16(*flagMaxPort),
	}
	return opts, nil
}

// loadNASSecrets loads the two persistent launcher-compatible keys from
// <dataDir>/secrets.txt. When both keys already exist with >=32 bytes the file
// is never modified (preserving account bindings and 2.1.6 rollback). Missing
// keys are generated and merged atomically with mode 0600. Secret values never
// appear in logs or error messages.
func loadNASSecrets(dataDir string, getenv func(string) string) (string, string, error) {
	envHostKey := strings.TrimSpace(getenv("OPENREMOTE_HOST_KEY"))
	envTurnSecret := strings.TrimSpace(getenv("OPENREMOTE_TURN_SECRET"))
	if envHostKey != "" || envTurnSecret != "" {
		// Explicit env override is all-or-nothing; never mix with secrets.txt
		// so runtime secrets and the persisted rollback file cannot diverge.
		if len(envHostKey) < 32 || len(envTurnSecret) < 32 {
			return "", "", fmt.Errorf("OPENREMOTE_HOST_KEY and OPENREMOTE_TURN_SECRET must both be set with at least 32 bytes")
		}
		return envHostKey, envTurnSecret, nil
	}
	if err := os.MkdirAll(dataDir, 0o700); err != nil {
		return "", "", fmt.Errorf("create data dir: %w", err)
	}
	path := filepath.Join(dataDir, "secrets.txt")
	original, err := os.ReadFile(path)
	if err != nil && !os.IsNotExist(err) {
		return "", "", fmt.Errorf("read secrets file: %w", err)
	}
	values := make(map[string]string)
	for _, line := range strings.Split(string(original), "\n") {
		trimmed := strings.TrimSpace(line)
		if trimmed == "" || strings.HasPrefix(trimmed, "#") {
			continue
		}
		key, value, ok := strings.Cut(trimmed, "=")
		if !ok {
			continue
		}
		key, value = strings.TrimSpace(key), strings.TrimSpace(value)
		if key == nasSecretTurnSecretKey || key == nasSecretHostKeyKey {
			values[key] = value
		}
	}
	for key := range values {
		if len(values[key]) < 32 {
			// Do not silently rotate an existing secret; that would break
			// existing device bindings and TURN credentials.
			return "", "", fmt.Errorf("%s in secrets.txt must contain at least 32 bytes", key)
		}
	}
	missingTurn := values[nasSecretTurnSecretKey] == ""
	missingHost := values[nasSecretHostKeyKey] == ""
	if missingTurn || missingHost {
		if missingTurn {
			secret := turnrelay.NewSecret()
			if secret == values[nasSecretHostKeyKey] {
				secret = turnrelay.NewSecret()
			}
			values[nasSecretTurnSecretKey] = secret
		}
		if missingHost {
			secret := turnrelay.NewSecret()
			if secret == values[nasSecretTurnSecretKey] {
				secret = turnrelay.NewSecret()
			}
			values[nasSecretHostKeyKey] = secret
		}
		var buf bytes.Buffer
		buf.Write(original)
		if len(original) > 0 && original[len(original)-1] != '\n' {
			buf.WriteByte('\n')
		}
		if missingTurn {
			fmt.Fprintf(&buf, "%s=%s\n", nasSecretTurnSecretKey, values[nasSecretTurnSecretKey])
		}
		if missingHost {
			fmt.Fprintf(&buf, "%s=%s\n", nasSecretHostKeyKey, values[nasSecretHostKeyKey])
		}
		if err := writeSecretsAtomic(path, buf.Bytes()); err != nil {
			return "", "", err
		}
		var generated []string
		if missingTurn {
			generated = append(generated, nasSecretTurnSecretKey)
		}
		if missingHost {
			generated = append(generated, nasSecretHostKeyKey)
		}
		log.Printf("generated missing %s secrets in %s (values not logged)", strings.Join(generated, ", "), filepath.Base(path))
	}
	return values[nasSecretHostKeyKey], values[nasSecretTurnSecretKey], nil
}

func writeSecretsAtomic(path string, data []byte) error {
	dir := filepath.Dir(path)
	tmp, err := os.CreateTemp(dir, ".secrets-*.tmp")
	if err != nil {
		return fmt.Errorf("create secrets temp file: %w", err)
	}
	tmpName := tmp.Name()
	defer func() { _ = os.Remove(tmpName) }()
	if err := tmp.Chmod(0o600); err != nil {
		_ = tmp.Close()
		return fmt.Errorf("chmod secrets temp file: %w", err)
	}
	if _, err := tmp.Write(data); err != nil {
		_ = tmp.Close()
		return fmt.Errorf("write secrets temp file: %w", err)
	}
	if err := tmp.Sync(); err != nil {
		_ = tmp.Close()
		return fmt.Errorf("sync secrets temp file: %w", err)
	}
	if err := tmp.Close(); err != nil {
		return fmt.Errorf("close secrets temp file: %w", err)
	}
	if err := os.Rename(tmpName, path); err != nil {
		return fmt.Errorf("replace secrets file: %w", err)
	}
	return nil
}

func buildNASSignalOptions(opts nasOptions, turnTarget string) signalOptions {
	turnURL := "turn:" + turnTarget + "?transport=tcp"
	return signalOptions{
		Listen:         net.JoinHostPort(opts.HTTPBind, strconv.Itoa(opts.HTTPPort)),
		AuditDays:      signal.DefaultAuditDays,
		MailLogCodes:   true,
		PathPrefix:     opts.PathPrefix,
		UnixListen:     opts.GatewaySocket,
		StatusPage:     true,
		MaxAccounts:    signal.DefaultMaxAccounts,
		MaxConnections: signal.DefaultMaxConnections,
		AccountDir:     filepath.Join(opts.DataDir, "accounts"),
		TURNTCP:        turnURL,
		TurnWSTunnel:   true,
		TurnWSTarget:   turnTarget,
		RelayOnly:      true,
		RelayKbps:      0,
		MaxSession:     24 * time.Hour,
		HostKey:        opts.HostKey,
		TurnSecret:     opts.TurnSecret,
	}
}

func runNAS(ctx context.Context, args []string) error {
	opts, err := parseNASArgs(args, os.Getenv)
	if err != nil {
		return err
	}
	hostKey, turnSecret, err := loadNASSecrets(opts.DataDir, os.Getenv)
	if err != nil {
		return err
	}
	opts.HostKey, opts.TurnSecret = hostKey, turnSecret
	return runNASServer(ctx, opts)
}

func runNASServer(ctx context.Context, opts nasOptions) error {
	if opts.PublicIP == nil || !isPublicIPv4(opts.PublicIP) {
		return fmt.Errorf("PUBLIC_IP must be a public IPv4 address")
	}
	if opts.MinPort == 0 || opts.MaxPort < opts.MinPort || len(opts.HostKey) < 32 || len(opts.TurnSecret) < 32 {
		return fmt.Errorf("invalid NAS TURN allocation range or secrets")
	}
	r, err := turnrelay.Open(turnrelay.Config{
		Listen:    net.JoinHostPort("127.0.0.1", strconv.Itoa(opts.TURNPort)),
		RelayBind: "0.0.0.0",
		PublicIP:  opts.PublicIP,
		MinPort:   opts.MinPort,
		MaxPort:   opts.MaxPort,
		Secret:    opts.TurnSecret,
		TCP:       true,
	})
	if err != nil {
		return fmt.Errorf("open TURN relay: %w", err)
	}
	defer r.Close()
	_, port, err := net.SplitHostPort(r.Addr.String())
	if err != nil {
		return err
	}
	target := net.JoinHostPort("127.0.0.1", port)
	log.Printf("NAS TURN listening on %s (TCP, allocation UDP ports %d-%d, no published ports)", r.Addr, opts.MinPort, opts.MaxPort)
	return runSignalServer(ctx, buildNASSignalOptions(opts, target))
}
