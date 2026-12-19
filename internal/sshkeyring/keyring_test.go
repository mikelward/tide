package sshkeyring

import (
	"fmt"
	"os"
	"os/exec"
	"path/filepath"
	"strings"
	"sync"
	"testing"

	"github.com/godbus/dbus/v5"
	"github.com/godbus/dbus/v5/prop"
)

func privateBus(t *testing.T) string {
	t.Helper()
	bin, err := exec.LookPath("dbus-daemon")
	if err != nil {
		t.Skip("dbus-daemon not installed")
	}
	sock := filepath.Join(t.TempDir(), "bus")
	addr := "unix:path=" + sock
	cmd := exec.Command(bin, "--session", "--nofork", "--nopidfile", "--address="+addr, "--print-address=1")
	out, err := cmd.StdoutPipe()
	if err != nil {
		t.Fatal(err)
	}
	if err := cmd.Start(); err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() {
		_ = cmd.Process.Kill()
		_ = cmd.Wait()
	})
	buf := make([]byte, 256)
	n, err := out.Read(buf)
	if err != nil {
		t.Fatalf("dbus-daemon address: %v", err)
	}
	return strings.TrimSpace(string(buf[:n]))
}

func connectBus(t *testing.T, addr string) *dbus.Conn {
	t.Helper()
	conn, err := dbus.Dial(addr)
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { _ = conn.Close() })
	if err := conn.Auth(nil); err != nil {
		t.Fatal(err)
	}
	if err := conn.Hello(); err != nil {
		t.Fatal(err)
	}
	return conn
}

type fakeItem struct {
	attrs  map[string]string
	value  string
	locked bool
}

type fakeKeyring struct {
	mu      sync.Mutex
	conn    *dbus.Conn
	items   map[dbus.ObjectPath]*fakeItem
	order   []dbus.ObjectPath
	nextID  int
	session dbus.ObjectPath
	locked  bool
	prompt  dbus.ObjectPath
}

func newFakeKeyring(t *testing.T) (*fakeKeyring, *SecretService) {
	t.Helper()
	addr := privateBus(t)
	kc := connectBus(t, addr)
	fk := &fakeKeyring{
		conn:  kc,
		items: map[dbus.ObjectPath]*fakeItem{},
	}
	if err := kc.Export(fakeService{fk}, SecretsPath, "org.freedesktop.Secret.Service"); err != nil {
		t.Fatal(err)
	}
	if err := kc.Export(fakeCollection{fk}, SecretsDefault, "org.freedesktop.Secret.Collection"); err != nil {
		t.Fatal(err)
	}
	_, err := prop.Export(kc, SecretsDefault, prop.Map{
		"org.freedesktop.Secret.Collection": {
			"Locked": {
				Value:    false,
				Writable: false,
				Emit:     prop.EmitFalse,
				Callback: nil,
			},
			"Items": {
				Value:    []dbus.ObjectPath{},
				Writable: false,
				Emit:     prop.EmitFalse,
			},
		},
	})
	if err != nil {
		t.Fatal(err)
	}
	// Replace prop.Export with a custom Properties handler so live state is always returned.
	if err := kc.Export(fakeCollectionProps{fk}, SecretsDefault, "org.freedesktop.DBus.Properties"); err != nil {
		t.Fatal(err)
	}
	reply, err := kc.RequestName(SecretsName, dbus.NameFlagDoNotQueue)
	if err != nil || reply != dbus.RequestNameReplyPrimaryOwner {
		t.Fatalf("RequestName: %v (%v)", err, reply)
	}
	return fk, NewSecretService(connectBus(t, addr))
}

func (f *fakeKeyring) addItem(attrs map[string]string, value string, locked bool) dbus.ObjectPath {
	f.mu.Lock()
	defer f.mu.Unlock()
	return f.addItemLocked(attrs, value, locked)
}

func (f *fakeKeyring) addItemLocked(attrs map[string]string, value string, locked bool) dbus.ObjectPath {
	for p, it := range f.items {
		if it.attrs["unique"] != "" && it.attrs["unique"] == attrs["unique"] {
			it.value = value
			it.locked = locked
			return p
		}
	}
	f.nextID++
	p := dbus.ObjectPath(fmt.Sprintf("/org/freedesktop/secrets/collection/login/%d", f.nextID))
	cp := map[string]string{}
	for k, v := range attrs {
		cp[k] = v
	}
	f.items[p] = &fakeItem{attrs: cp, value: value, locked: locked}
	f.order = append(f.order, p)
	_ = f.conn.Export(fakeItemObj{f, p}, p, "org.freedesktop.Secret.Item")
	_ = f.conn.Export(fakeItemProps{f, p}, p, "org.freedesktop.DBus.Properties")
	return p
}

type fakeService struct{ f *fakeKeyring }

func (s fakeService) OpenSession(alg string, in dbus.Variant) (dbus.Variant, dbus.ObjectPath, *dbus.Error) {
	s.f.mu.Lock()
	defer s.f.mu.Unlock()
	s.f.session = "/org/freedesktop/secrets/session/s1"
	return dbus.MakeVariant(""), s.f.session, nil
}

func (s fakeService) SearchItems(attrs map[string]string) ([]dbus.ObjectPath, []dbus.ObjectPath, *dbus.Error) {
	s.f.mu.Lock()
	defer s.f.mu.Unlock()
	var unlocked, locked []dbus.ObjectPath
	for _, p := range s.f.order {
		it, ok := s.f.items[p]
		if !ok {
			continue
		}
		match := true
		for k, v := range attrs {
			if it.attrs[k] != v {
				match = false
				break
			}
		}
		if !match {
			continue
		}
		if s.f.locked || it.locked {
			locked = append(locked, p)
		} else {
			unlocked = append(unlocked, p)
		}
	}
	return unlocked, locked, nil
}

func (s fakeService) GetSecrets(items []dbus.ObjectPath, session dbus.ObjectPath) (map[dbus.ObjectPath]SecretValue, *dbus.Error) {
	s.f.mu.Lock()
	defer s.f.mu.Unlock()
	if s.f.session == "" || session != s.f.session {
		return nil, dbus.NewError("org.freedesktop.Secret.Error.NoSession", nil)
	}
	out := map[dbus.ObjectPath]SecretValue{}
	for _, p := range items {
		if it, ok := s.f.items[p]; ok {
			out[p] = SecretValue{Session: session, Value: []byte(it.value), ContentType: "text/plain"}
		}
	}
	return out, nil
}

type fakeCollection struct{ f *fakeKeyring }

func (c fakeCollection) CreateItem(props map[string]dbus.Variant, secret SecretValue, replace bool) (dbus.ObjectPath, dbus.ObjectPath, *dbus.Error) {
	c.f.mu.Lock()
	defer c.f.mu.Unlock()
	if c.f.session == "" || secret.Session != c.f.session {
		return "/", "/", dbus.NewError("org.freedesktop.Secret.Error.NoSession", nil)
	}
	if c.f.locked || c.f.prompt != "" {
		pr := c.f.prompt
		if pr == "" {
			pr = "/org/freedesktop/secrets/prompt/1"
		}
		return "/", pr, nil
	}
	attrs, _ := props["org.freedesktop.Secret.Item.Attributes"].Value().(map[string]string)
	p := c.f.addItemLocked(attrs, string(secret.Value), false)
	return p, "/", nil
}

type fakeCollectionProps struct{ f *fakeKeyring }

func (p fakeCollectionProps) Get(iface, name string) (dbus.Variant, *dbus.Error) {
	p.f.mu.Lock()
	defer p.f.mu.Unlock()
	switch name {
	case "Locked":
		return dbus.MakeVariant(p.f.locked), nil
	case "Items":
		out := make([]dbus.ObjectPath, 0, len(p.f.order))
		for _, path := range p.f.order {
			if _, ok := p.f.items[path]; ok {
				out = append(out, path)
			}
		}
		return dbus.MakeVariant(out), nil
	}
	return dbus.Variant{}, dbus.NewError("org.freedesktop.DBus.Error.InvalidArgs", nil)
}

type fakeItemObj struct {
	f *fakeKeyring
	p dbus.ObjectPath
}

func (o fakeItemObj) Delete() (dbus.ObjectPath, *dbus.Error) {
	o.f.mu.Lock()
	defer o.f.mu.Unlock()
	if o.f.prompt != "" {
		return o.f.prompt, nil
	}
	delete(o.f.items, o.p)
	return "/", nil
}

type fakeItemProps struct {
	f *fakeKeyring
	p dbus.ObjectPath
}

func (o fakeItemProps) Get(iface, name string) (dbus.Variant, *dbus.Error) {
	o.f.mu.Lock()
	defer o.f.mu.Unlock()
	if name == "Attributes" {
		if it, ok := o.f.items[o.p]; ok {
			return dbus.MakeVariant(it.attrs), nil
		}
	}
	return dbus.Variant{}, dbus.NewError("org.freedesktop.DBus.Error.InvalidArgs", nil)
}

func TestSecretServiceRoundTrip(t *testing.T) {
	fk, svc := newFakeKeyring(t)

	unlocked, err := svc.Unlocked()
	if err != nil || !unlocked {
		t.Fatalf("Unlocked = %v, %v; want true, nil", unlocked, err)
	}

	keyPath := "/home/user/.ssh/id_ed25519"
	if err := svc.Save(keyPath, "s3cr3t"); err != nil {
		t.Fatalf("Save: %v", err)
	}

	// Also add an unrelated item and a GNOME-saved entry.
	fk.addItem(map[string]string{"service": "other"}, "nope", false)
	gnomeKey := "/home/user/.ssh/id_mldsa44_ed25519"
	fk.addItem(map[string]string{"unique": "ssh-store:" + gnomeKey}, "pq-pass", false)

	got, found, locked, err := svc.Lookup(keyPath)
	if err != nil || !found || locked || got != "s3cr3t" {
		t.Fatalf("Lookup(saved) = (%q, %v, %v, %v)", got, found, locked, err)
	}
	got, found, locked, err = svc.Lookup(gnomeKey)
	if err != nil || !found || locked || got != "pq-pass" {
		t.Fatalf("Lookup(gnome) = (%q, %v, %v, %v)", got, found, locked, err)
	}

	keys, locked, err := svc.SavedKeys()
	if err != nil || locked {
		t.Fatalf("SavedKeys: %v, locked=%v", err, locked)
	}
	if len(keys) != 2 || keys[0] != keyPath || keys[1] != gnomeKey {
		t.Fatalf("SavedKeys = %v; want [%s %s]", keys, keyPath, gnomeKey)
	}

	removed, err := svc.Remove(keyPath)
	if err != nil || removed != 1 {
		t.Fatalf("Remove = (%d, %v); want (1, nil)", removed, err)
	}
	_, found, _, err = svc.Lookup(keyPath)
	if err != nil || found {
		t.Fatalf("Lookup after Remove = (found=%v, err=%v); want false, nil", found, err)
	}
}

func TestSecretServiceLockedNeverPrompts(t *testing.T) {
	fk, svc := newFakeKeyring(t)
	keyPath := "/home/user/.ssh/id_ed25519"
	fk.addItem(map[string]string{"unique": "ssh-store:" + keyPath}, "pw", false)

	fk.mu.Lock()
	fk.locked = true
	fk.mu.Unlock()

	unlocked, err := svc.Unlocked()
	if err != nil || unlocked {
		t.Fatalf("Unlocked when locked = %v, %v; want false, nil", unlocked, err)
	}
	_, found, locked, err := svc.Lookup(keyPath)
	if err != nil || found || !locked {
		t.Fatalf("Lookup when locked = (found=%v, locked=%v, err=%v); want false, true, nil", found, locked, err)
	}
	keys, locked, err := svc.SavedKeys()
	if err != nil || !locked || len(keys) != 0 {
		t.Fatalf("SavedKeys when locked = (%v, %v, %v); want [], true, nil", keys, locked, err)
	}
	if err := svc.Save(keyPath, "new"); err == nil || !strings.Contains(err.Error(), "locked") {
		t.Fatalf("Save when locked = %v; want locked error", err)
	}
	if _, err := svc.Remove(keyPath); err == nil || !strings.Contains(err.Error(), "locked") {
		t.Fatalf("Remove when locked = %v; want locked error", err)
	}
}

func TestSecretServiceReopensForgottenSession(t *testing.T) {
	fk, svc := newFakeKeyring(t)
	keyPath := "/home/user/.ssh/id_ed25519"
	if err := svc.Save(keyPath, "first"); err != nil {
		t.Fatal(err)
	}
	fk.mu.Lock()
	fk.session = ""
	fk.mu.Unlock()

	got, found, _, err := svc.Lookup(keyPath)
	if err != nil || !found || got != "first" {
		t.Fatalf("Lookup after session reset = (%q, %v, %v)", got, found, err)
	}

	fk.mu.Lock()
	fk.session = ""
	fk.mu.Unlock()
	if err := svc.Save(keyPath, "second"); err != nil {
		t.Fatalf("Save after session reset: %v", err)
	}
	got, found, _, err = svc.Lookup(keyPath)
	if err != nil || !found || got != "second" {
		t.Fatalf("Lookup after re-save = (%q, %v, %v)", got, found, err)
	}
}

// Keep unused os import check satisfied if refactored.
var _ = os.Getenv
