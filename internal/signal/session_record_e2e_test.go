// SPDX-License-Identifier: GPL-3.0-only
// OpenRemote original portions only. Copyright (c) 2026 pepedd864.
// See LICENSE and NOTICE (GPLv3 section 7(b) attribution). No warranty.
// Third-party materials retain their own licenses. See THIRD_PARTY.md.

package signal

import (
	"context"
	"encoding/json"
	"net/http/httptest"
	"testing"
	"time"
)

// TestPairedSessionProducesStatusRecords proves the full audit path: a real
// pair-coded session through the signaling handler must leave one start and
// one end record visible in the status records API.
func TestPairedSessionProducesStatusRecords(t *testing.T) {
	store := accountsForTest(t)
	handler := NewServer(ServerConfig{Accounts: store, StatusPage: true, MaxSession: time.Minute})
	srv := httptest.NewServer(handler)
	defer srv.Close()

	ctx, cancel := context.WithTimeout(context.Background(), 20*time.Second)
	defer cancel()

	host, err := Dial(ctx, srv.URL, "host")
	if err != nil {
		t.Fatal(err)
	}
	defer host.CloseNow()
	ready, err := Read(ctx, host)
	if err != nil || ready.Code == "" {
		t.Fatalf("host code: %+v %v", ready, err)
	}
	viewer, err := Dial(ctx, srv.URL, "controller")
	if err != nil {
		t.Fatal(err)
	}
	defer viewer.CloseNow()
	if err := Write(ctx, viewer, Message{Kind: "join", Code: ready.Code, Mode: ModeControl}); err != nil {
		t.Fatal(err)
	}
	if msg, err := Read(ctx, viewer); err != nil || msg.Kind != "waiting" {
		t.Fatalf("viewer waiting: %+v %v", msg, err)
	}
	if msg, err := Read(ctx, host); err != nil || msg.Kind != "request" {
		t.Fatalf("host request: %+v %v", msg, err)
	}
	if err := Write(ctx, host, Message{Kind: "approval", Mode: ModeControl}); err != nil {
		t.Fatal(err)
	}
	if msg, err := Read(ctx, host); err != nil || msg.Kind != "accepted" {
		t.Fatalf("host accepted: %+v %v", msg, err)
	}
	if msg, err := Read(ctx, viewer); err != nil || msg.Kind != "accepted" {
		t.Fatalf("viewer accepted: %+v %v", msg, err)
	}
	const sdp = "v=0\r\no=- 1 1 IN IP4 127.0.0.1\r\n"
	if err := Write(ctx, host, Message{Kind: "offer", SDP: sdp}); err != nil {
		t.Fatal(err)
	}
	if msg, err := Read(ctx, viewer); err != nil || msg.Kind != "offer" {
		t.Fatalf("viewer offer: %+v %v", msg, err)
	}
	if err := Write(ctx, viewer, Message{Kind: "answer", SDP: sdp}); err != nil {
		t.Fatal(err)
	}
	if msg, err := Read(ctx, host); err != nil || msg.Kind != "answer" {
		t.Fatalf("host answer: %+v %v", msg, err)
	}

	fetch := func() (int, map[string]int) {
		t.Helper()
		rec := serveStatusAsFnOSAdmin(handler, httptest.NewRequest("GET", "/server-status/api/records?filter=session", nil))
		if rec.Code != 200 {
			t.Fatalf("records code=%d body=%s", rec.Code, rec.Body.String())
		}
		var page struct {
			Total  int                `json:"total"`
			Events []statusRecordJSON `json:"events"`
		}
		if err := json.Unmarshal(rec.Body.Bytes(), &page); err != nil {
			t.Fatalf("records decode: %v body=%s", err, rec.Body.String())
		}
		types := map[string]int{}
		for _, e := range page.Events {
			types[e.Type]++
		}
		return page.Total, types
	}

	waitFor := func(wantTotal int, wantTypes map[string]int) {
		t.Helper()
		deadline := time.Now().Add(3 * time.Second)
		for {
			total, types := fetch()
			if total == wantTotal {
				ok := true
				for kind, n := range wantTypes {
					if types[kind] != n {
						ok = false
					}
				}
				if ok && len(types) == len(wantTypes) {
					return
				}
			}
			if time.Now().After(deadline) {
				t.Fatalf("records timeout: total=%d types=%v, want total=%d types=%v", total, types, wantTotal, wantTypes)
			}
			time.Sleep(20 * time.Millisecond)
		}
	}

	waitFor(1, map[string]int{"session_start": 1})
	viewer.CloseNow()
	waitFor(2, map[string]int{"session_start": 1, "session_end": 1})
}
