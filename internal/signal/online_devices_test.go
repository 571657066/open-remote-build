// SPDX-License-Identifier: GPL-3.0-only
// OpenRemote original portions only. Copyright (c) 2026 pepedd864.
// See LICENSE and NOTICE (GPLv3 section 7(b) attribution). No warranty.
// Third-party materials retain their own licenses. See THIRD_PARTY.md.

package signal

import (
	"strings"
	"testing"
)

func TestOnlineDevicesDeduplicatesSlots(t *testing.T) {
	store := accountsForTest(t)
	creds := Credentials{User: "online@example.com", Password: "online test 123"}
	if err := store.register(creds); err != nil {
		t.Fatal(err)
	}
	var record credentialRecord
	if err := readJSON(store.userFile(creds.User), &record); err != nil {
		t.Fatal(err)
	}
	session, err := store.createSession(creds.User, nil, record.SessionVersion)
	if err != nil {
		t.Fatal(err)
	}
	owner := identity{User: creds.User, key: tokenKey(session.Token), Expires: session.Expires, Version: record.SessionVersion}
	base := creds.User + "/" + strings.Repeat("a", 32)
	other := creds.User + "/" + strings.Repeat("b", 32)

	b := broker{
		config: ServerConfig{Accounts: store},
		devices: map[string]*liveDevice{
			base:                     {owner: owner},
			base + hostKeySuffix:     {owner: owner},
			base + filesKeySuffix:    {owner: owner},
			base + terminalKeySuffix: {owner: owner},
			other:                    {owner: owner},
		},
	}
	online := b.onlineDevicesLocked()
	if len(online) != 2 || !online[base] || !online[other] {
		t.Fatalf("four slots + one presence-only device => %v, want 2 bases", online)
	}

	b.devices[base+displayKeySuffix] = &liveDevice{owner: owner}
	online = b.onlineDevicesLocked()
	if len(online) != 2 || !online[base] || !online[other] {
		t.Fatalf("after adding #display slot => %v, want 2 bases", online)
	}
}
