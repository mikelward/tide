package main

import (
	"bytes"
	"encoding/json"
	"fmt"
	"os"
	"os/exec"
	"path/filepath"
	"strings"
	"sync"
	"testing"
	"time"

	"github.com/godbus/dbus/v5"
	"github.com/mikelward/tide/internal/sshkeyring"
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

func dialBus(t *testing.T, addr string) *dbus.Conn {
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
	attrs map[string]string
	value string
}

type fakeKeyring struct {
	mu      sync.Mutex
	conn    *dbus.Conn
	items   map[dbus.ObjectPath]*fakeItem
	order   []dbus.ObjectPath
	nextID  int
	session dbus.ObjectPath
	locked  bool
}

func startFakeKeyring(t *testing.T) (string, *fakeKeyring) {
	t.Helper()
	addr := privateBus(t)
	kc := dialBus(t, addr)
	fk := &fakeKeyring{conn: kc, items: map[dbus.ObjectPath]*fakeItem{}}
	if err := kc.Export(fkService{fk}, sshkeyring.SecretsPath, "org.freedesktop.Secret.Service"); err != nil {
		t.Fatal(err)
	}
	if err := kc.Export(fkCollection{fk}, sshkeyring.SecretsDefault, "org.freedesktop.Secret.Collection"); err != nil {
		t.Fatal(err)
	}
	if err := kc.Export(fkColProps{fk}, sshkeyring.SecretsDefault, "org.freedesktop.DBus.Properties"); err != nil {
		t.Fatal(err)
	}
	reply, err := kc.RequestName(sshkeyring.SecretsName, dbus.NameFlagDoNotQueue)
	if err != nil || reply != dbus.RequestNameReplyPrimaryOwner {
		t.Fatalf("RequestName: %v (%v)", err, reply)
	}
	return addr, fk
}

func (f *fakeKeyring) put(keyPath, pass string) {
	f.mu.Lock()
	defer f.mu.Unlock()
	f.putLocked(map[string]string{
		"xdg:schema": sshkeyring.Schema,
		"unique":     sshkeyring.UniquePrefix + sshkeyring.CleanKeyPath(keyPath),
	}, pass)
}

func (f *fakeKeyring) putLocked(attrs map[string]string, pass string) dbus.ObjectPath {
	for p, it := range f.items {
		if it.attrs["unique"] != "" && it.attrs["unique"] == attrs["unique"] {
			it.value = pass
			return p
		}
	}
	f.nextID++
	p := dbus.ObjectPath(fmt.Sprintf("/org/freedesktop/secrets/collection/login/%d", f.nextID))
	cp := map[string]string{}
	for k, v := range attrs {
		cp[k] = v
	}
	f.items[p] = &fakeItem{attrs: cp, value: pass}
	f.order = append(f.order, p)
	_ = f.conn.Export(fkItem{f, p}, p, "org.freedesktop.Secret.Item")
	_ = f.conn.Export(fkItemProps{f, p}, p, "org.freedesktop.DBus.Properties")
	return p
}

func (f *fakeKeyring) get(keyPath string) (string, bool) {
	f.mu.Lock()
	defer f.mu.Unlock()
	want := sshkeyring.UniquePrefix + sshkeyring.CleanKeyPath(keyPath)
	for _, it := range f.items {
		if it.attrs["unique"] == want {
			return it.value, true
		}
	}
	return "", false
}

type fkService struct{ f *fakeKeyring }

func (s fkService) OpenSession(alg string, in dbus.Variant) (dbus.Variant, dbus.ObjectPath, *dbus.Error) {
	s.f.mu.Lock()
	defer s.f.mu.Unlock()
	s.f.session = "/org/freedesktop/secrets/session/s1"
	return dbus.MakeVariant(""), s.f.session, nil
}

func (s fkService) SearchItems(attrs map[string]string) ([]dbus.ObjectPath, []dbus.ObjectPath, *dbus.Error) {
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
		if s.f.locked {
			locked = append(locked, p)
		} else {
			unlocked = append(unlocked, p)
		}
	}
	return unlocked, locked, nil
}

func (s fkService) GetSecrets(items []dbus.ObjectPath, session dbus.ObjectPath) (map[dbus.ObjectPath]sshkeyring.SecretValue, *dbus.Error) {
	s.f.mu.Lock()
	defer s.f.mu.Unlock()
	out := map[dbus.ObjectPath]sshkeyring.SecretValue{}
	for _, p := range items {
		if it, ok := s.f.items[p]; ok {
			out[p] = sshkeyring.SecretValue{Session: session, Value: []byte(it.value), ContentType: "text/plain"}
		}
	}
	return out, nil
}

type fkCollection struct{ f *fakeKeyring }

func (c fkCollection) CreateItem(props map[string]dbus.Variant, secret sshkeyring.SecretValue, replace bool) (dbus.ObjectPath, dbus.ObjectPath, *dbus.Error) {
	c.f.mu.Lock()
	defer c.f.mu.Unlock()
	if c.f.locked {
		return "/", "/org/freedesktop/secrets/prompt/1", nil
	}
	attrs, _ := props["org.freedesktop.Secret.Item.Attributes"].Value().(map[string]string)
	p := c.f.putLocked(attrs, string(secret.Value))
	return p, "/", nil
}

type fkColProps struct{ f *fakeKeyring }

func (p fkColProps) Get(iface, name string) (dbus.Variant, *dbus.Error) {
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

type fkItem struct {
	f *fakeKeyring
	p dbus.ObjectPath
}

func (o fkItem) Delete() (dbus.ObjectPath, *dbus.Error) {
	o.f.mu.Lock()
	defer o.f.mu.Unlock()
	delete(o.f.items, o.p)
	return "/", nil
}

type fkItemProps struct {
	f *fakeKeyring
	p dbus.ObjectPath
}

func (o fkItemProps) Get(iface, name string) (dbus.Variant, *dbus.Error) {
	o.f.mu.Lock()
	defer o.f.mu.Unlock()
	if name == "Attributes" {
		if it, ok := o.f.items[o.p]; ok {
			return dbus.MakeVariant(it.attrs), nil
		}
	}
	return dbus.Variant{}, dbus.NewError("org.freedesktop.DBus.Error.InvalidArgs", nil)
}

// writeFakeQS writes a stand-in `qs` script that logs IPC calls and replies
// to `sshprompt ask` over the FIFO named in the request JSON.
func writeFakeQS(t *testing.T, answerJSON string, logPath string) string {
	t.Helper()
	p := filepath.Join(t.TempDir(), "qs")
	script := fmt.Sprintf(`#!/bin/sh
printf 'qs %%s\n' "$*" >> %q
if test "$1" = "-c" && test "$2" = "tide" && test "$3" = "ipc" && test "$4" = "call" && test "$5" = "sshprompt"; then
    if test "$6" = "ask"; then
        req=$7
        reply=$(printf '%%s' "$req" | sed -n 's/.*"reply":"\([^"]*\)".*/\1/p')
        echo shown
        if test -n %q; then
            (printf '%%s\n' %q > "$reply") </dev/null >/dev/null 2>&1 &
        fi
        exit 0
    fi
    if test "$6" = "cancel"; then
        exit 0
    fi
fi
echo "unexpected qs args: $*" >&2
exit 1
`, logPath, answerJSON, answerJSON)
	if err := os.WriteFile(p, []byte(script), 0o755); err != nil {
		t.Fatal(err)
	}
	return p
}

func testConfig(t *testing.T, busAddr, qsBin string, env map[string]string) envConfig {
	t.Helper()
	return envConfig{
		connectSession: func() (*dbus.Conn, error) {
			conn, err := dbus.Dial(busAddr)
			if err != nil {
				return nil, err
			}
			if err := conn.Auth(nil); err != nil {
				_ = conn.Close()
				return nil, err
			}
			if err := conn.Hello(); err != nil {
				_ = conn.Close()
				return nil, err
			}
			return conn, nil
		},
		qsBin:      qsBin,
		sshAddBin:  "ssh-add",
		selfBin:    "",
		runtimeDir: t.TempDir(),
		homeDir:    t.TempDir(),
		stateDir:   t.TempDir(),
		procDir:    "",
		timeout:    2 * time.Second,
		getenv: func(k string) string {
			if v, ok := env[k]; ok {
				return v
			}
			return ""
		},
		stdinIsTTY: func() bool { return false },
		parentPID:  func() int { return os.Getpid() },
	}
}

func TestAskpassNeverReturnsKeyringSecretToUntrustedPrompt(t *testing.T) {
	addr, fk := startFakeKeyring(t)
	home := t.TempDir()
	t.Setenv("HOME", home)
	sshDir := filepath.Join(home, ".ssh")
	if err := os.MkdirAll(sshDir, 0o700); err != nil {
		t.Fatal(err)
	}
	keyPath := filepath.Join(sshDir, "id_ed25519")
	if err := os.WriteFile(keyPath, []byte("fake-key"), 0o600); err != nil {
		t.Fatal(err)
	}
	fk.put(keyPath, "top-secret-passphrase")

	// Simulate an attacker-controlled SSH server sending keyboard-interactive
	// prompts that mimic OpenSSH's local key passphrase prompts.
	untrustedPrompts := []string{
		"Enter passphrase for ~/.ssh/id_ed25519: ",
		"Enter passphrase for " + keyPath + ": ",
		"Enter passphrase for key '" + keyPath + "': ",
	}
	for _, prompt := range untrustedPrompts {
		logPath := filepath.Join(t.TempDir(), "qs.log")
		cfg := testConfig(t, addr, writeFakeQS(t, `{"ok":false}`, logPath), nil)
		var stdout, stderr bytes.Buffer
		code := run([]string{prompt}, &stdout, &stderr, cfg)
		if code == 0 || stdout.Len() != 0 || strings.Contains(stdout.String(), "top-secret-passphrase") {
			t.Fatalf("untrusted prompt %q leaked secret or succeeded: code=%d stdout=%q", prompt, code, stdout.String())
		}
		if _, err := os.Stat(logPath); err != nil {
			t.Fatalf("untrusted prompt %q must always show interactive UI, not silent lookup: %v", prompt, err)
		}
	}

	// Non-interactive without TIDE_SSH_ASKPASS_KEY, or with a mismatched key,
	// must refuse to return any secret.
	for _, env := range []map[string]string{
		{"TIDE_SSH_ASKPASS_NONINTERACTIVE": "1"},
		{"TIDE_SSH_ASKPASS_NONINTERACTIVE": "1", "TIDE_SSH_ASKPASS_KEY": filepath.Join(sshDir, "other_key")},
		{"TIDE_SSH_ASKPASS_NONINTERACTIVE": "1", "TIDE_SSH_ASKPASS_KEY": "~/.ssh/id_ed25519"},
	} {
		logPath := filepath.Join(t.TempDir(), "ni.log")
		cfg := testConfig(t, addr, writeFakeQS(t, "", logPath), env)
		var stdout, stderr bytes.Buffer
		code := run([]string{"Enter passphrase for " + keyPath + ": "}, &stdout, &stderr, cfg)
		if code == 0 || stdout.Len() != 0 {
			t.Fatalf("env=%v unexpectedly returned secret: code=%d stdout=%q", env, code, stdout.String())
		}
		if _, err := os.Stat(logPath); !os.IsNotExist(err) {
			t.Fatalf("non-interactive mode must not call qs")
		}
	}
}

func TestAskpassControlledPreloadHitAndStaleRetryGuard(t *testing.T) {
	addr, fk := startFakeKeyring(t)
	keyPath := "/home/user/.ssh/id_ed25519"
	fk.put(keyPath, "from-keyring")

	logPath := filepath.Join(t.TempDir(), "qs.log")
	cfg := testConfig(t, addr, writeFakeQS(t, "", logPath), map[string]string{
		"TIDE_SSH_ASKPASS_NONINTERACTIVE": "1",
		"TIDE_SSH_ASKPASS_KEY":            keyPath,
	})
	callerPID := os.Getpid()
	cfg.parentPID = func() int { return callerPID }

	prompt := "Enter passphrase for " + keyPath + ": "
	var stdout, stderr bytes.Buffer
	code := run([]string{prompt}, &stdout, &stderr, cfg)
	if code != 0 {
		t.Fatalf("controlled preload exit %d, stderr=%q", code, stderr.String())
	}
	if stdout.String() != "from-keyring\n" {
		t.Fatalf("stdout = %q, want %q", stdout.String(), "from-keyring\n")
	}
	if _, err := os.Stat(logPath); !os.IsNotExist(err) {
		t.Fatalf("qs should not be called on controlled preload hit")
	}

	// A repeated identical prompt from the same caller (rejected cached
	// passphrase) must fail non-zero rather than looping.
	stdout.Reset()
	stderr.Reset()
	code = run([]string{prompt}, &stdout, &stderr, cfg)
	if code == 0 || stdout.Len() != 0 || !strings.Contains(stderr.String(), "rejected") {
		t.Fatalf("repeated identical preload prompt should fail as rejected: code=%d stdout=%q stderr=%q", code, stdout.String(), stderr.String())
	}

	// Explicit Bad passphrase retry also fails as rejected.
	stdout.Reset()
	stderr.Reset()
	cfgFresh := cfg
	cfgFresh.parentPID = func() int { return callerPID + 100000 }
	code = run([]string{"Bad passphrase, try again for " + keyPath + ": "}, &stdout, &stderr, cfgFresh)
	if code == 0 || stdout.Len() != 0 || !strings.Contains(stderr.String(), "rejected") {
		t.Fatalf("explicit retry should fail as rejected: code=%d stdout=%q stderr=%q", code, stdout.String(), stderr.String())
	}
}

func TestAskpassNonInteractiveMissAndLocked(t *testing.T) {
	addr, fk := startFakeKeyring(t)
	keyPath := "/home/user/.ssh/id_ed25519"
	logPath := filepath.Join(t.TempDir(), "qs.log")
	cfg := testConfig(t, addr, writeFakeQS(t, "", logPath), map[string]string{
		"TIDE_SSH_ASKPASS_NONINTERACTIVE": "1",
		"TIDE_SSH_ASKPASS_KEY":            keyPath,
	})

	var stdout, stderr bytes.Buffer
	code := run([]string{"Enter passphrase for " + keyPath + ": "}, &stdout, &stderr, cfg)
	if code == 0 || stdout.Len() != 0 {
		t.Fatalf("expected non-zero exit with empty stdout on miss, got code=%d stdout=%q", code, stdout.String())
	}
	if _, err := os.Stat(logPath); !os.IsNotExist(err) {
		t.Fatalf("qs must not be called in non-interactive mode")
	}

	fk.put(keyPath, "secret")
	fk.mu.Lock()
	fk.locked = true
	fk.mu.Unlock()
	stdout.Reset()
	stderr.Reset()
	code = run([]string{"Enter passphrase for " + keyPath + ": "}, &stdout, &stderr, cfg)
	if code == 0 || !strings.Contains(stderr.String(), "locked") {
		t.Fatalf("expected locked failure in non-interactive mode, code=%d stderr=%q", code, stderr.String())
	}
}

func TestAskpassInteractiveRememberAndDecline(t *testing.T) {
	addr, fk := startFakeKeyring(t)
	keyPath := filepath.Join(t.TempDir(), "id_ed25519")
	if err := os.WriteFile(keyPath, []byte("fake-key"), 0o600); err != nil {
		t.Fatal(err)
	}
	logPath := filepath.Join(t.TempDir(), "qs.log")

	// Submit with remember=false: returns passphrase without saving.
	cfg := testConfig(t, addr, writeFakeQS(t, `{"ok":true,"secret":"once-only","remember":false}`, logPath), nil)
	var stdout, stderr bytes.Buffer
	if code := run([]string{"Enter passphrase for " + keyPath + ": "}, &stdout, &stderr, cfg); code != 0 {
		t.Fatalf("exit %d, stderr=%q", code, stderr.String())
	}
	if stdout.String() != "once-only\n" {
		t.Fatalf("stdout = %q", stdout.String())
	}
	if _, ok := fk.get(keyPath); ok {
		t.Fatalf("keyring should not store passphrase when remember=false")
	}
	// Verify canRemember was offered for an existing key file.
	qsLog, _ := os.ReadFile(logPath)
	if !strings.Contains(string(qsLog), `"canRemember":true`) {
		t.Fatalf("expected canRemember:true in request, got %s", qsLog)
	}

	// Submit with remember=true updates the keyring.
	cfgRemember := testConfig(t, addr, writeFakeQS(t, `{"ok":true,"secret":"fresh-right","remember":true}`, logPath), nil)
	stdout.Reset()
	stderr.Reset()
	if code := run([]string{"Enter passphrase for " + keyPath + ": "}, &stdout, &stderr, cfgRemember); code != 0 {
		t.Fatalf("remember exit %d, stderr=%q", code, stderr.String())
	}
	if got, ok := fk.get(keyPath); !ok || got != "fresh-right" {
		t.Fatalf("keyring updated = (%q, %v), want fresh-right", got, ok)
	}

	// Non-existent key path does not offer canRemember.
	logMissing := filepath.Join(t.TempDir(), "missing.log")
	cfgMissing := testConfig(t, addr, writeFakeQS(t, `{"ok":true,"secret":"pw","remember":true}`, logMissing), nil)
	stdout.Reset()
	stderr.Reset()
	missingKey := "/home/user/.ssh/does_not_exist"
	if code := run([]string{"Enter passphrase for " + missingKey + ": "}, &stdout, &stderr, cfgMissing); code != 0 {
		t.Fatalf("missing key exit %d, stderr=%q", code, stderr.String())
	}
	missingLog, _ := os.ReadFile(logMissing)
	if !strings.Contains(string(missingLog), `"canRemember":false`) {
		t.Fatalf("expected canRemember:false for non-existent key, got %s", missingLog)
	}
	if _, ok := fk.get(missingKey); ok {
		t.Fatalf("must not save passphrase for non-existent key path")
	}

	// Cancel returns non-zero and prints nothing.
	cfgCancel := testConfig(t, addr, writeFakeQS(t, `{"ok":false}`, logPath), nil)
	stdout.Reset()
	stderr.Reset()
	if code := run([]string{"Enter passphrase for " + keyPath + ": "}, &stdout, &stderr, cfgCancel); code == 0 || stdout.Len() != 0 {
		t.Fatalf("cancel: code=%d stdout=%q", code, stdout.String())
	}
}

func TestAskpassConfirmAndNoticeAndTimeout(t *testing.T) {
	addr, _ := startFakeKeyring(t)
	logPath := filepath.Join(t.TempDir(), "qs.log")

	// Confirm allow -> exit 0.
	cfg := testConfig(t, addr, writeFakeQS(t, `{"ok":true}`, logPath), map[string]string{
		"SSH_ASKPASS_PROMPT": "confirm",
	})
	var stdout, stderr bytes.Buffer
	if code := run([]string{"Allow use of key id_ed25519?"}, &stdout, &stderr, cfg); code != 0 {
		t.Fatalf("confirm allow: code=%d stderr=%q", code, stderr.String())
	}

	// Confirm deny -> exit 1.
	cfgDeny := testConfig(t, addr, writeFakeQS(t, `{"ok":false}`, logPath), map[string]string{
		"SSH_ASKPASS_PROMPT": "confirm",
	})
	if code := run([]string{"Allow use of key id_ed25519?"}, &stdout, &stderr, cfgDeny); code == 0 {
		t.Fatalf("confirm deny: expected non-zero exit")
	}

	// Notice -> exit 0 when closed.
	cfgNotice := testConfig(t, addr, writeFakeQS(t, `{"ok":true}`, logPath), map[string]string{
		"SSH_ASKPASS_PROMPT": "none",
	})
	if code := run([]string{"Confirm user presence for key ED25519-SK"}, &stdout, &stderr, cfgNotice); code != 0 {
		t.Fatalf("notice: code=%d stderr=%q", code, stderr.String())
	}

	// Timeout -> sends cancel to qs and exits 1.
	timeoutLog := filepath.Join(t.TempDir(), "timeout.log")
	cfgTimeout := testConfig(t, addr, writeFakeQS(t, "", timeoutLog), nil)
	cfgTimeout.timeout = 150 * time.Millisecond
	stderr.Reset()
	if code := run([]string{"user@example.com's password:"}, &stdout, &stderr, cfgTimeout); code == 0 {
		t.Fatalf("timeout: expected non-zero exit")
	}
	data, _ := os.ReadFile(timeoutLog)
	if !strings.Contains(string(data), "sshprompt cancel") {
		t.Fatalf("timeout should call sshprompt cancel, got: %s", data)
	}
}

func TestSaveListForgetEndToEndWithRealOpenSSH(t *testing.T) {
	if _, err := exec.LookPath("ssh-agent"); err != nil {
		t.Skip("ssh-agent not installed")
	}
	if _, err := exec.LookPath("ssh-keygen"); err != nil {
		t.Skip("ssh-keygen not installed")
	}
	if _, err := exec.LookPath("ssh-add"); err != nil {
		t.Skip("ssh-add not installed")
	}

	addr, fk := startFakeKeyring(t)
	t.Setenv("DBUS_SESSION_BUS_ADDRESS", addr)

	// Build this binary so ssh-add can invoke it as SSH_ASKPASS.
	bin := filepath.Join(t.TempDir(), "tide-ssh-askpass")
	buildCmd := exec.Command("go", "build", "-o", bin, ".")
	if out, err := buildCmd.CombinedOutput(); err != nil {
		t.Fatalf("go build: %v\n%s", err, out)
	}

	// Generate a real passphrase-protected Ed25519 key.
	keyDir := t.TempDir()
	keyPath := filepath.Join(keyDir, "id_ed25519")
	if out, err := exec.Command("ssh-keygen", "-q", "-t", "ed25519", "-N", "correct-horse", "-f", keyPath).CombinedOutput(); err != nil {
		t.Fatalf("ssh-keygen: %v\n%s", err, out)
	}

	// Start a real ssh-agent.
	sock := filepath.Join(t.TempDir(), "agent.sock")
	agentCmd := exec.Command("ssh-agent", "-D", "-a", sock)
	agentOut, err := agentCmd.StdoutPipe()
	if err != nil {
		t.Fatal(err)
	}
	if err := agentCmd.Start(); err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() {
		_ = agentCmd.Process.Kill()
		_ = agentCmd.Wait()
	})
	buf := make([]byte, 256)
	if _, err := agentOut.Read(buf); err != nil {
		t.Fatalf("ssh-agent ready: %v", err)
	}

	t.Setenv("SSH_AUTH_SOCK", sock)
	t.Setenv("XDG_RUNTIME_DIR", t.TempDir())

	// 1. Wrong passphrase: ssh-add prompts again on mismatch and exits non-zero
	// when the user cancels; NOTHING is saved to the keyring.
	wrongQS := filepath.Join(t.TempDir(), "qs-wrong")
	wrongCount := filepath.Join(t.TempDir(), "wrong.count")
	wrongScript := fmt.Sprintf(`#!/bin/sh
if test "$1" = "-c" && test "$5" = "sshprompt" && test "$6" = "ask"; then
    req=$7
    reply=$(printf '%%s' "$req" | sed -n 's/.*"reply":"\([^"]*\)".*/\1/p')
    echo shown
    if test -f %q; then
        (printf '{"ok":false}\n' > "$reply") </dev/null >/dev/null 2>&1 &
    else
        : > %q
        (printf '{"ok":true,"secret":"wrong-pass"}\n' > "$reply") </dev/null >/dev/null 2>&1 &
    fi
    exit 0
fi
exit 0
`, wrongCount, wrongCount)
	if err := os.WriteFile(wrongQS, []byte(wrongScript), 0o755); err != nil {
		t.Fatal(err)
	}
	t.Setenv("TIDE_QS_COMMAND", wrongQS)
	cmdWrong := exec.Command(bin, "--save", keyPath)
	if err := cmdWrong.Run(); err == nil {
		t.Fatalf("--save with wrong passphrase unexpectedly succeeded")
	}
	if _, ok := fk.get(keyPath); ok {
		t.Fatalf("--save must not persist a wrong passphrase")
	}

	// 2. Correct passphrase: ssh-add loads key AND passphrase is saved.
	rightQS := writeFakeQS(t, `{"ok":true,"secret":"correct-horse"}`, filepath.Join(t.TempDir(), "right.log"))
	t.Setenv("TIDE_QS_COMMAND", rightQS)
	cmdRight := exec.Command(bin, "--save", keyPath)
	if out, err := cmdRight.CombinedOutput(); err != nil {
		t.Fatalf("--save with right passphrase failed: %v\n%s", err, out)
	}
	if got, ok := fk.get(keyPath); !ok || got != "correct-horse" {
		t.Fatalf("saved passphrase = (%q, %v), want correct-horse", got, ok)
	}
	listAgent, err := exec.Command("ssh-add", "-L").CombinedOutput()
	if err != nil || !strings.Contains(string(listAgent), "ssh-ed25519") {
		t.Fatalf("ssh-add -L after --save: %v\n%s", err, listAgent)
	}

	// 3. --list prints the saved key path (never the passphrase).
	listOut, err := exec.Command(bin, "--list").CombinedOutput()
	if err != nil {
		t.Fatalf("--list failed: %v\n%s", err, listOut)
	}
	if strings.TrimSpace(string(listOut)) != keyPath {
		t.Fatalf("--list = %q, want %q", string(listOut), keyPath)
	}
	if strings.Contains(string(listOut), "correct-horse") {
		t.Fatalf("--list leaked passphrase")
	}

	// 4. --forget removes the saved passphrase.
	if out, err := exec.Command(bin, "--forget", keyPath).CombinedOutput(); err != nil {
		t.Fatalf("--forget failed: %v\n%s", err, out)
	}
	if _, ok := fk.get(keyPath); ok {
		t.Fatalf("passphrase still present after --forget")
	}
}

// Sanity check that JSON marshal of shellRequest uses expected field names for SshPrompt.qml.
func TestShellRequestJSON(t *testing.T) {
	b, err := json.Marshal(shellRequest{
		Reply:       "/run/user/1000/tide-ssh-askpass.abcd",
		Mode:        "passphrase",
		Title:       "SSH key passphrase",
		Message:     "Enter passphrase for /home/user/.ssh/id_ed25519:",
		CanRemember: true,
		Caller:      "git fetch → ssh",
		Command:     "ssh git@github.com",
		Directory:   "~/src/repo",
		Unit:        "app-term.scope",
	})
	if err != nil {
		t.Fatal(err)
	}
	var m map[string]any
	if err := json.Unmarshal(b, &m); err != nil {
		t.Fatal(err)
	}
	for _, k := range []string{"reply", "mode", "title", "message", "canRemember", "caller", "command", "directory", "unit"} {
		if _, ok := m[k]; !ok {
			t.Errorf("missing JSON key %q in %s", k, b)
		}
	}

	bEmpty, err := json.Marshal(shellRequest{
		Reply:   "/run/user/1000/tide-ssh-askpass.abcd",
		Mode:    "confirm",
		Title:   "SSH confirmation",
		Message: "Allow?",
	})
	if err != nil {
		t.Fatal(err)
	}
	var mEmpty map[string]any
	if err := json.Unmarshal(bEmpty, &mEmpty); err != nil {
		t.Fatal(err)
	}
	for _, k := range []string{"caller", "command", "directory", "unit"} {
		if _, ok := mEmpty[k]; ok {
			t.Errorf("expected empty %q to be omitted from %s", k, bEmpty)
		}
	}
}
