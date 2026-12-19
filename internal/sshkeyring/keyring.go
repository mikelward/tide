// Package sshkeyring reads and stores SSH key passphrases in the session's
// Secret Service keyring (gnome-keyring in tide, SPEC.md §5.7).
//
// Entries use the `unique=ssh-store:<abs-path>` attribute and
// `org.freedesktop.Secret.Generic` schema that GNOME Keyring and
// gcr-ssh-agent use, so passphrases saved under GNOME are found here and
// vice versa. Nothing here triggers an unlock prompt when the keyring is
// locked, and nothing logs a passphrase.
package sshkeyring

import (
	"errors"
	"fmt"
	"path/filepath"
	"strings"
	"sync"

	"github.com/godbus/dbus/v5"
)

const (
	// SecretsName is the freedesktop Secret Service bus name.
	SecretsName = "org.freedesktop.secrets"
	// SecretsPath is the Secret Service root object path.
	SecretsPath = dbus.ObjectPath("/org/freedesktop/secrets")
	// SecretsDefault is the default (login) keyring collection alias.
	SecretsDefault = dbus.ObjectPath("/org/freedesktop/secrets/aliases/default")
	// Schema is the Secret Service xdg:schema used for SSH key passphrases.
	Schema = "org.freedesktop.Secret.Generic"
	// UniquePrefix precedes the cleaned private key path in the `unique` attribute.
	UniquePrefix = "ssh-store:"
)

// ErrLocked reports that the default keyring collection is locked.
var ErrLocked = errors.New("the keyring is locked")

// Client reads, writes, lists, and deletes SSH key passphrases in the keyring.
type Client interface {
	Unlocked() (bool, error)
	Lookup(keyPath string) (passphrase string, found bool, locked bool, err error)
	Save(keyPath, passphrase string) error
	Remove(keyPath string) (int, error)
	SavedKeys() (paths []string, locked bool, err error)
}

// SecretValue matches the Secret Service (oayays) D-Bus struct.
type SecretValue struct {
	Session     dbus.ObjectPath
	Parameters  []byte
	Value       []byte
	ContentType string
}

// SecretService talks to org.freedesktop.secrets over a session bus connection.
type SecretService struct {
	conn *dbus.Conn
	mu   sync.Mutex
	// Plain session on the user's own session bus, opened on first use.
	session dbus.ObjectPath
}

// NewSecretService returns a SecretService client over conn.
func NewSecretService(conn *dbus.Conn) *SecretService {
	return &SecretService{conn: conn}
}

func (k *SecretService) openSession() (dbus.ObjectPath, error) {
	k.mu.Lock()
	defer k.mu.Unlock()
	if k.session != "" {
		return k.session, nil
	}
	var out dbus.Variant
	var session dbus.ObjectPath
	err := k.conn.Object(SecretsName, SecretsPath).
		Call("org.freedesktop.Secret.Service.OpenSession", 0, "plain", dbus.MakeVariant("")).
		Store(&out, &session)
	if err != nil {
		return "", fmt.Errorf("couldn't open a keyring session: %w", err)
	}
	k.session = session
	return session, nil
}

// withSession runs f with an open Secret Service session, reopening once if
// the daemon restarted and forgot the previous session.
func (k *SecretService) withSession(f func(dbus.ObjectPath) error) error {
	session, err := k.openSession()
	if err != nil {
		return err
	}
	err = f(session)
	if !forgotten(err) {
		return err
	}
	k.mu.Lock()
	if k.session == session {
		k.session = ""
	}
	k.mu.Unlock()
	session, err2 := k.openSession()
	if err2 != nil {
		return fmt.Errorf("%w, and %w", err, err2)
	}
	return f(session)
}

func forgotten(err error) bool {
	var e dbus.Error
	if !errors.As(err, &e) {
		return false
	}
	return e.Name == "org.freedesktop.Secret.Error.NoSession" || e.Name == "org.freedesktop.DBus.Error.UnknownObject"
}

// Unlocked reports whether the default keyring collection is currently unlocked.
func (k *SecretService) Unlocked() (bool, error) {
	prop, err := k.conn.Object(SecretsName, SecretsDefault).GetProperty("org.freedesktop.Secret.Collection.Locked")
	if err != nil {
		return false, fmt.Errorf("couldn't check whether the keyring is locked: %w", err)
	}
	locked, ok := prop.Value().(bool)
	if !ok {
		return false, fmt.Errorf("unexpected keyring Locked property type %T", prop.Value())
	}
	return !locked, nil
}

// Lookup retrieves the saved passphrase for keyPath without prompting to unlock.
func (k *SecretService) Lookup(keyPath string) (string, bool, bool, error) {
	unique := UniquePrefix + CleanKeyPath(keyPath)
	var unlocked, locked []dbus.ObjectPath
	attrs := map[string]string{"unique": unique}
	if err := k.conn.Object(SecretsName, SecretsPath).
		Call("org.freedesktop.Secret.Service.SearchItems", 0, attrs).
		Store(&unlocked, &locked); err != nil {
		return "", false, false, fmt.Errorf("couldn't search the keyring: %w", err)
	}
	if len(unlocked) == 0 {
		if len(locked) > 0 {
			return "", false, true, nil
		}
		return "", false, false, nil
	}
	var found map[dbus.ObjectPath]SecretValue
	err := k.withSession(func(session dbus.ObjectPath) error {
		return k.conn.Object(SecretsName, SecretsPath).
			Call("org.freedesktop.Secret.Service.GetSecrets", 0, unlocked[:1], session).
			Store(&found)
	})
	if err != nil {
		return "", false, false, fmt.Errorf("couldn't read the keyring secret: %w", err)
	}
	v, ok := found[unlocked[0]]
	if !ok {
		return "", false, false, nil
	}
	return string(v.Value), true, false, nil
}

// Save stores passphrase for keyPath in the default collection, replacing any
// existing entry for that key. Fails with ErrLocked if the collection is locked.
func (k *SecretService) Save(keyPath, passphrase string) error {
	clean := CleanKeyPath(keyPath)
	props := map[string]dbus.Variant{
		"org.freedesktop.Secret.Item.Label": dbus.MakeVariant(fmt.Sprintf("Unlock password for: %s", filepath.Base(clean))),
		"org.freedesktop.Secret.Item.Attributes": dbus.MakeVariant(map[string]string{
			"xdg:schema": Schema,
			"unique":     UniquePrefix + clean,
		}),
	}
	return k.withSession(func(session dbus.ObjectPath) error {
		var item, prompt dbus.ObjectPath
		secret := SecretValue{Session: session, Value: []byte(passphrase), ContentType: "text/plain"}
		if err := k.conn.Object(SecretsName, SecretsDefault).
			Call("org.freedesktop.Secret.Collection.CreateItem", 0, props, secret, true).
			Store(&item, &prompt); err != nil {
			return fmt.Errorf("couldn't save passphrase in the keyring: %w", err)
		}
		if prompt != "/" {
			return fmt.Errorf("couldn't save passphrase: %w", ErrLocked)
		}
		return nil
	})
}

// Remove deletes saved passphrase entries for keyPath.
func (k *SecretService) Remove(keyPath string) (int, error) {
	unique := UniquePrefix + CleanKeyPath(keyPath)
	var unlocked, locked []dbus.ObjectPath
	if err := k.conn.Object(SecretsName, SecretsPath).
		Call("org.freedesktop.Secret.Service.SearchItems", 0, map[string]string{"unique": unique}).
		Store(&unlocked, &locked); err != nil {
		return 0, fmt.Errorf("couldn't search the keyring: %w", err)
	}
	left := len(locked)
	removed := 0
	for _, item := range unlocked {
		var prompt dbus.ObjectPath
		if err := k.conn.Object(SecretsName, item).Call("org.freedesktop.Secret.Item.Delete", 0).Store(&prompt); err != nil {
			return removed, fmt.Errorf("couldn't delete keyring entry: %w", err)
		}
		if prompt != "/" {
			left++
		} else {
			removed++
		}
	}
	if left > 0 {
		return removed, fmt.Errorf("left %d entry(s) in the keyring: %w", left, ErrLocked)
	}
	return removed, nil
}

// SavedKeys lists every private key path stored under `unique=ssh-store:...`
// in the default collection. If the collection is locked, it returns locked=true
// without prompting.
func (k *SecretService) SavedKeys() ([]string, bool, error) {
	unlocked, err := k.Unlocked()
	if err != nil {
		return nil, false, err
	}
	if !unlocked {
		return nil, true, nil
	}
	prop, err := k.conn.Object(SecretsName, SecretsDefault).GetProperty("org.freedesktop.Secret.Collection.Items")
	if err != nil {
		return nil, false, fmt.Errorf("couldn't list keyring items: %w", err)
	}
	items, ok := prop.Value().([]dbus.ObjectPath)
	if !ok {
		return nil, false, fmt.Errorf("unexpected keyring Items property type %T", prop.Value())
	}
	seen := map[string]bool{}
	var paths []string
	for _, item := range items {
		ap, err := k.conn.Object(SecretsName, item).GetProperty("org.freedesktop.Secret.Item.Attributes")
		if err != nil {
			return nil, false, fmt.Errorf("couldn't read keyring item attributes: %w", err)
		}
		attrs, ok := ap.Value().(map[string]string)
		if !ok {
			continue
		}
		u := attrs["unique"]
		if !strings.HasPrefix(u, UniquePrefix) {
			continue
		}
		p := strings.TrimPrefix(u, UniquePrefix)
		if p == "" {
			continue
		}
		clean := CleanKeyPath(p)
		if !seen[clean] {
			seen[clean] = true
			paths = append(paths, clean)
		}
	}
	return paths, false, nil
}
