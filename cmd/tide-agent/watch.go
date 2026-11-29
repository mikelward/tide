package main

import (
	"errors"
	"fmt"
	"sync"

	"github.com/godbus/dbus/v5"
)

// signals hands each signal on a connection to the handlers that asked for
// its member, so one connection serves several watchers.
type signals struct {
	mu       sync.Mutex
	handlers map[string][]func(*dbus.Signal)
}

func watchSignals(conn *dbus.Conn) *signals {
	s := &signals{handlers: map[string][]func(*dbus.Signal){}}
	ch := make(chan *dbus.Signal, 16)
	conn.Signal(ch)
	go func() {
		for sig := range ch {
			s.mu.Lock()
			hs := s.handlers[sig.Name]
			s.mu.Unlock()
			for _, h := range hs {
				h(sig)
			}
		}
	}()
	return s
}

func (s *signals) on(name string, h func(*dbus.Signal)) {
	s.mu.Lock()
	s.handlers[name] = append(s.handlers[name], h)
	s.mu.Unlock()
}

// watchName calls changed with whether name has an owner now, then each
// time that changes, with the owner's unique name ("" for none).
func watchName(conn *dbus.Conn, sigs *signals, name string, changed func(owner string)) error {
	if err := conn.AddMatchSignal(
		dbus.WithMatchSender("org.freedesktop.DBus"),
		dbus.WithMatchInterface("org.freedesktop.DBus"),
		dbus.WithMatchMember("NameOwnerChanged"),
		dbus.WithMatchArg(0, name),
	); err != nil {
		return fmt.Errorf("couldn't watch %s: %w", name, err)
	}
	sigs.on("org.freedesktop.DBus.NameOwnerChanged", func(sig *dbus.Signal) {
		// Only the bus says who owns a name. A peer can send any signal
		// straight to this connection, past the match rule, so one that
		// claims to be NameOwnerChanged from anyone else is a forgery
		// (an empty owner would turn NetworkManager's own calls away).
		if sig.Sender != "org.freedesktop.DBus" {
			return
		}
		if len(sig.Body) == 3 {
			if n, _ := sig.Body[0].(string); n == name {
				owner, _ := sig.Body[2].(string)
				changed(owner)
			}
		}
	})
	var owner string
	err := conn.BusObject().Call("org.freedesktop.DBus.GetNameOwner", 0, name).Store(&owner)
	if err != nil {
		if e, ok := err.(dbus.Error); ok && e.Name == "org.freedesktop.DBus.Error.NameHasNoOwner" {
			changed("")
			return nil
		}
		return fmt.Errorf("couldn't ask who owns %s: %w", name, err)
	}
	changed(owner)
	return nil
}

// ownerPID is the process that owns a bus name, for `tide doctor`.
func ownerPID(conn *dbus.Conn, owner string) uint32 {
	var pid uint32
	if err := conn.BusObject().Call("org.freedesktop.DBus.GetConnectionUnixProcessID", 0, owner).Store(&pid); err != nil {
		return 0
	}
	return pid
}

// The lock (SPEC.md §10) runs as tide-lock.service, or, when that can't
// run, as tide-lock-fallback.service (hyprlock). The session is locked
// while either is anything but inactive or failed.
var lockUnits = []string{"tide-lock.service", "tide-lock-fallback.service"}

func lockedState(active string) bool {
	switch active {
	case "active", "activating", "deactivating", "reloading":
		return true
	}
	return false
}

// watchLock calls changed with whether the session is locked, locked or
// not, then on each change, from systemd's user manager.
func watchLock(conn *dbus.Conn, sigs *signals, changed func(bool)) error {
	// The units' changes count only from systemd itself: a peer can send
	// any signal straight to this connection, and a forged "locked" would
	// turn every request away.
	var systemd string
	if err := conn.BusObject().Call("org.freedesktop.DBus.GetNameOwner", 0, "org.freedesktop.systemd1").Store(&systemd); err != nil {
		return fmt.Errorf("couldn't find systemd's user manager: %w", err)
	}
	manager := conn.Object("org.freedesktop.systemd1", "/org/freedesktop/systemd1")
	// systemd sends units' PropertiesChanged only to subscribed clients.
	if err := manager.Call("org.freedesktop.systemd1.Manager.Subscribe", 0).Err; err != nil {
		if e, ok := err.(dbus.Error); !ok || e.Name != "org.freedesktop.systemd1.AlreadySubscribed" {
			return fmt.Errorf("couldn't subscribe to systemd's unit changes: %w", err)
		}
	}
	// Each unit's state, by its object path. Until the first states are
	// in, a change only records its unit's state: the session is said to
	// be locked or not once, from them all, and then on each change.
	var mu sync.Mutex
	states := map[dbus.ObjectPath]bool{}
	started, last := false, false
	tell := func() {
		l := false
		for _, locked := range states {
			l = l || locked
		}
		if l != last || !started {
			started, last = true, l
			changed(l)
		}
	}
	report := func(path dbus.ObjectPath, active string) {
		mu.Lock()
		defer mu.Unlock()
		states[path] = lockedState(active)
		if started {
			tell()
		}
	}
	var paths []dbus.ObjectPath
	for _, unit := range lockUnits {
		var path dbus.ObjectPath
		if err := manager.Call("org.freedesktop.systemd1.Manager.LoadUnit", 0, unit).Store(&path); err != nil {
			return fmt.Errorf("couldn't find %s: %w", unit, err)
		}
		if err := conn.AddMatchSignal(
			dbus.WithMatchObjectPath(path),
			dbus.WithMatchInterface("org.freedesktop.DBus.Properties"),
			dbus.WithMatchMember("PropertiesChanged"),
		); err != nil {
			return fmt.Errorf("couldn't watch %s: %w", unit, err)
		}
		paths = append(paths, path)
	}
	watched := func(path dbus.ObjectPath) bool {
		for _, p := range paths {
			if p == path {
				return true
			}
		}
		return false
	}
	sigs.on("org.freedesktop.DBus.Properties.PropertiesChanged", func(sig *dbus.Signal) {
		if sig.Sender != systemd || !watched(sig.Path) || len(sig.Body) < 2 {
			return
		}
		if iface, _ := sig.Body[0].(string); iface != "org.freedesktop.systemd1.Unit" {
			return
		}
		props, _ := sig.Body[1].(map[string]dbus.Variant)
		if v, ok := props["ActiveState"]; ok {
			s, _ := v.Value().(string)
			report(sig.Path, s)
		}
	})
	// The states that can be read count; a unit that can't be read
	// counts from its first change.
	first := map[dbus.ObjectPath]string{}
	var errs []error
	for i, path := range paths {
		v, err := conn.Object("org.freedesktop.systemd1", path).GetProperty("org.freedesktop.systemd1.Unit.ActiveState")
		if err != nil {
			errs = append(errs, fmt.Errorf("couldn't read whether %s runs: %w", lockUnits[i], err))
			continue
		}
		first[path], _ = v.Value().(string)
	}
	mu.Lock()
	defer mu.Unlock()
	for path, active := range first {
		// A change heard while reading is newer than what was read.
		if _, ok := states[path]; !ok {
			states[path] = lockedState(active)
		}
	}
	tell()
	return errors.Join(errs...)
}
