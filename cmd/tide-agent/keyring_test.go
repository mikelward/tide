package main

import (
	"strings"
	"testing"

	"github.com/godbus/dbus/v5"
)

// keyringWorld is a private bus with the fake Secret Service on it, and
// the agent's client for it.
func keyringWorld(t *testing.T) (*fakeKeyring, *secretService) {
	t.Helper()
	addr := privateBus(t)
	kc := connect(t, addr)
	k := &fakeKeyring{conn: kc, items: map[dbus.ObjectPath]keyItem{}}
	kc.Export(keyringService{k}, secretsPath, "org.freedesktop.Secret.Service")
	kc.Export(keyringCollection{k}, secretsDefault, "org.freedesktop.Secret.Collection")
	own(t, kc, secretsName)
	return k, &secretService{conn: connect(t, addr)}
}

// An entry the keyring only offers to delete, behind a prompt, is still
// there: removing it hasn't worked.
func TestRemoveBehindAPromptFails(t *testing.T) {
	k, svc := keyringWorld(t)
	k.add(map[string]string{"connection-uuid": "u-1", "setting-name": "802-11-wireless-security", "setting-key": "psk"}, "old")
	k.mu.Lock()
	k.prompt = "/org/freedesktop/secrets/prompt/1"
	k.mu.Unlock()
	if err := svc.remove("u-1"); err == nil {
		t.Fatalf("removing behind a prompt worked; the keyring still holds %v", k.values())
	}
}

// A locked keyring is asked to save once, not once more as though its
// session had gone.
func TestSaveToALockedKeyringAsksOnce(t *testing.T) {
	k, svc := keyringWorld(t)
	k.mu.Lock()
	k.prompt = "/org/freedesktop/secrets/prompt/1"
	k.mu.Unlock()
	err := svc.save("u-1", "Home", saved{"802-11-wireless-security", "psk", "pw"})
	if err == nil || !strings.Contains(err.Error(), "locked") {
		t.Fatalf("saving to a locked keyring: %v", err)
	}
	k.mu.Lock()
	defer k.mu.Unlock()
	if k.creates != 1 {
		t.Fatalf("CreateItem was called %d times, want 1", k.creates)
	}
}

// A keyring that restarted has forgotten the session: a new one is opened,
// and the secret saved and read under it.
func TestKeyringSessionReopens(t *testing.T) {
	k, svc := keyringWorld(t)
	if err := svc.save("u-1", "Home", saved{"802-11-wireless-security", "psk", "pw"}); err != nil {
		t.Fatal(err)
	}
	k.mu.Lock()
	k.session = ""
	k.mu.Unlock()
	got, err := svc.lookup("u-1", "802-11-wireless-security")
	if err != nil || got["psk"] != "pw" {
		t.Fatalf("lookup after a restart: %v, %v", got, err)
	}
	k.mu.Lock()
	k.session = ""
	k.mu.Unlock()
	if err := svc.save("u-2", "Work", saved{"802-11-wireless-security", "psk", "pw2"}); err != nil {
		t.Fatalf("save after a restart: %v", err)
	}
	if v := k.values()["u-2/802-11-wireless-security/psk"]; v != "pw2" {
		t.Fatalf("saved %q", v)
	}
}
