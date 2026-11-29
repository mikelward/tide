package main

import (
	"testing"
	"time"

	"github.com/godbus/dbus/v5"
)

// lockWorld is a private bus with systemd's user manager on it, and a
// connection that watches the lock.
func lockWorld(t *testing.T) (*fakeSystemd, *dbus.Conn) {
	t.Helper()
	addr := privateBus(t)
	sc := connect(t, addr)
	systemd := &fakeSystemd{conn: sc, states: map[dbus.ObjectPath]string{}}
	sc.Export(systemd, "/org/freedesktop/systemd1", "org.freedesktop.systemd1.Manager")
	for _, path := range []dbus.ObjectPath{lockPath, fallbackPath} {
		path := path
		sc.ExportMethodTable(map[string]any{
			"Get": func(iface, prop string) (dbus.Variant, *dbus.Error) {
				s := systemd.get(path)
				if s == "unreadable" {
					return dbus.Variant{}, dbus.NewError("org.freedesktop.DBus.Error.Failed", nil)
				}
				return dbus.MakeVariant(s), nil
			},
		}, path, "org.freedesktop.DBus.Properties")
	}
	own(t, sc, "org.freedesktop.systemd1")
	return systemd, connect(t, addr)
}

// A tide-agent started while unlocked says so: the shell keeps what the
// last one said, which may be "locked" if it stopped under the lock.
func TestWatchLockSaysUnlockedAtFirst(t *testing.T) {
	_, conn := lockWorld(t)
	var got []bool
	if err := watchLock(conn, watchSignals(conn), func(l bool) { got = append(got, l) }); err != nil {
		t.Fatal(err)
	}
	if len(got) != 1 || got[0] {
		t.Fatalf("watchLock said %v at first, want [false]", got)
	}
}

func TestWatchLockSaysLockedAtFirst(t *testing.T) {
	systemd, conn := lockWorld(t)
	systemd.mu.Lock()
	systemd.states[fallbackPath] = "active"
	systemd.mu.Unlock()
	var got []bool
	if err := watchLock(conn, watchSignals(conn), func(l bool) { got = append(got, l) }); err != nil {
		t.Fatal(err)
	}
	if len(got) != 1 || !got[0] {
		t.Fatalf("watchLock said %v at first, want [true]", got)
	}
}

// A first read that fails leaves the agent running: what could be read
// is said at once, and the changes after it still say whether the
// session is locked.
func TestWatchLockReportsChangesAfterAFailedFirstRead(t *testing.T) {
	systemd, conn := lockWorld(t)
	systemd.mu.Lock()
	systemd.states[lockPath] = "active"
	systemd.states[fallbackPath] = "unreadable"
	systemd.mu.Unlock()
	got := make(chan bool, 4)
	if err := watchLock(conn, watchSignals(conn), func(l bool) { got <- l }); err == nil {
		t.Fatal("watchLock read an unreadable unit")
	}
	select {
	case l := <-got:
		if !l {
			t.Fatal("watchLock said unlocked at first while tide-lock.service runs")
		}
	default:
		t.Fatal("watchLock said nothing at first")
	}
	for _, want := range []struct {
		path   dbus.ObjectPath
		state  string
		locked bool
	}{
		// The fallback stopping leaves the session locked: nothing said.
		{fallbackPath, "inactive", true},
		{lockPath, "inactive", false},
		{lockPath, "active", true},
	} {
		systemd.setUnit(want.path, want.state)
		if want.path == fallbackPath {
			continue
		}
		select {
		case l := <-got:
			if l != want.locked {
				t.Fatalf("after %s, watchLock said locked=%v", want.state, l)
			}
		case <-time.After(5 * time.Second):
			t.Fatalf("watchLock said nothing after %s", want.state)
		}
	}
}
