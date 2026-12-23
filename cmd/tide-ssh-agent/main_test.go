package main

import (
	"bytes"
	"context"
	"fmt"
	"net"
	"os"
	"os/exec"
	"path/filepath"
	"strings"
	"sync"
	"syscall"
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
	kc, err := dbus.Dial(addr)
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { _ = kc.Close() })
	if err := kc.Auth(nil); err != nil {
		t.Fatal(err)
	}
	if err := kc.Hello(); err != nil {
		t.Fatal(err)
	}
	fk := &fakeKeyring{conn: kc, items: map[dbus.ObjectPath]*fakeItem{}}
	if err := kc.Export(fkService{fk}, sshkeyring.SecretsPath, "org.freedesktop.Secret.Service"); err != nil {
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
	f.nextID++
	p := dbus.ObjectPath(fmt.Sprintf("/org/freedesktop/secrets/collection/login/%d", f.nextID))
	f.items[p] = &fakeItem{
		attrs: map[string]string{
			"xdg:schema": sshkeyring.Schema,
			"unique":     sshkeyring.UniquePrefix + sshkeyring.CleanKeyPath(keyPath),
		},
		value: pass,
	}
	f.order = append(f.order, p)
	_ = f.conn.Export(fkItemProps{f, p}, p, "org.freedesktop.DBus.Properties")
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
		it := s.f.items[p]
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

type fkColProps struct{ f *fakeKeyring }

func (p fkColProps) Get(iface, name string) (dbus.Variant, *dbus.Error) {
	p.f.mu.Lock()
	defer p.f.mu.Unlock()
	switch name {
	case "Locked":
		return dbus.MakeVariant(p.f.locked), nil
	case "Items":
		return dbus.MakeVariant(p.f.order), nil
	}
	return dbus.Variant{}, dbus.NewError("org.freedesktop.DBus.Error.InvalidArgs", nil)
}

type fkItemProps struct {
	f *fakeKeyring
	p dbus.ObjectPath
}

func (o fkItemProps) Get(iface, name string) (dbus.Variant, *dbus.Error) {
	o.f.mu.Lock()
	defer o.f.mu.Unlock()
	if name == "Attributes" {
		return dbus.MakeVariant(o.f.items[o.p].attrs), nil
	}
	return dbus.Variant{}, dbus.NewError("org.freedesktop.DBus.Error.InvalidArgs", nil)
}

func TestCheckStandAsideAndPreconditions(t *testing.T) {
	runDir := t.TempDir()
	extSock := filepath.Join(t.TempDir(), "corp.sock")
	l, err := net.Listen("unix", extSock)
	if err != nil {
		t.Fatal(err)
	}
	defer l.Close()

	base := func(env map[string]string, hasAgent bool) config {
		return config{
			lookPath: func(name string) (string, error) {
				if name == "ssh-agent" && !hasAgent {
					return "", exec.ErrNotFound
				}
				return "/usr/bin/" + name, nil
			},
			getenv:      func(k string) string { return env[k] },
			sshAgentBin: "ssh-agent",
		}
	}

	var errBuf bytes.Buffer
	// Normal: proceeds (exit 0).
	if code := run([]string{"--check"}, &errBuf, base(map[string]string{"XDG_RUNTIME_DIR": runDir}, true)); code != 0 {
		t.Fatalf("normal --check = %d (%s), want 0", code, errBuf.String())
	}

	// TIDE_SSH_AGENT=0: skips (exit 1).
	errBuf.Reset()
	if code := run([]string{"--check"}, &errBuf, base(map[string]string{"XDG_RUNTIME_DIR": runDir, "TIDE_SSH_AGENT": "0"}, true)); code != 1 {
		t.Fatalf("TIDE_SSH_AGENT=0 --check = %d, want 1", code)
	}

	// Missing ssh-agent: skips (exit 1).
	errBuf.Reset()
	if code := run([]string{"--check"}, &errBuf, base(map[string]string{"XDG_RUNTIME_DIR": runDir}, false)); code != 1 {
		t.Fatalf("missing ssh-agent --check = %d, want 1", code)
	}

	// Live external SSH_AUTH_SOCK: stands aside (exit 1).
	errBuf.Reset()
	if code := run([]string{"--check"}, &errBuf, base(map[string]string{"XDG_RUNTIME_DIR": runDir, "SSH_AUTH_SOCK": extSock}, true)); code != 1 || !strings.Contains(errBuf.String(), "standing aside") {
		t.Fatalf("external agent --check = %d (%s), want 1 with standing aside", code, errBuf.String())
	}
	if code := run([]string{"--live-socket", extSock}, &errBuf, base(nil, true)); code != 0 {
		t.Fatalf("--live-socket live = %d, want 0", code)
	}
	if code := run([]string{"--live-socket=" + extSock}, &errBuf, base(nil, true)); code != 0 {
		t.Fatalf("--live-socket= live = %d, want 0", code)
	}

	// Stale disconnected external socket file left on disk: proceeds (exit 0).
	staleSock := filepath.Join(t.TempDir(), "stale.sock")
	lStale, err := net.ListenUnix("unix", &net.UnixAddr{Name: staleSock, Net: "unix"})
	if err != nil {
		t.Fatal(err)
	}
	lStale.SetUnlinkOnClose(false)
	_ = lStale.Close()
	errBuf.Reset()
	if code := run([]string{"--check"}, &errBuf, base(map[string]string{"XDG_RUNTIME_DIR": runDir, "SSH_AUTH_SOCK": staleSock}, true)); code != 0 {
		t.Fatalf("stale external sock --check = %d (%s), want 0", code, errBuf.String())
	}
	if code := run([]string{"--live-socket", staleSock}, &errBuf, base(nil, true)); code != 1 {
		t.Fatalf("--live-socket stale = %d, want 1", code)
	}

	// Missing external SSH_AUTH_SOCK: proceeds (exit 0).
	errBuf.Reset()
	if code := run([]string{"--check"}, &errBuf, base(map[string]string{"XDG_RUNTIME_DIR": runDir, "SSH_AUTH_SOCK": filepath.Join(runDir, "dead.sock")}, true)); code != 0 {
		t.Fatalf("dead external sock --check = %d (%s), want 0", code, errBuf.String())
	}

	// tide's own socket path: proceeds (exit 0).
	errBuf.Reset()
	if code := run([]string{"--check"}, &errBuf, base(map[string]string{"XDG_RUNTIME_DIR": runDir, "SSH_AUTH_SOCK": sshkeyring.SocketPath(runDir)}, true)); code != 0 {
		t.Fatalf("own sock --check = %d (%s), want 0", code, errBuf.String())
	}
}

func TestServePreloadsKeysNotifiesAndCleansUp(t *testing.T) {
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

	// Build real tide-ssh-askpass and tide-ssh-agent binaries.
	binDir := t.TempDir()
	askpassBin := filepath.Join(binDir, "tide-ssh-askpass")
	if out, err := exec.Command("go", "build", "-o", askpassBin, "../tide-ssh-askpass").CombinedOutput(); err != nil {
		t.Fatalf("build tide-ssh-askpass: %v\n%s", err, out)
	}
	agentBin := filepath.Join(binDir, "tide-ssh-agent")
	if out, err := exec.Command("go", "build", "-o", agentBin, ".").CombinedOutput(); err != nil {
		t.Fatalf("build tide-ssh-agent: %v\n%s", err, out)
	}

	// Generate one key with a good saved passphrase and one with a stale wrong passphrase.
	keyDir := t.TempDir()
	goodKey := filepath.Join(keyDir, "id_ed25519")
	badKey := filepath.Join(keyDir, "id_bad")
	if out, err := exec.Command("ssh-keygen", "-q", "-t", "ed25519", "-N", "good-pass", "-f", goodKey).CombinedOutput(); err != nil {
		t.Fatalf("ssh-keygen good: %v\n%s", err, out)
	}
	if out, err := exec.Command("ssh-keygen", "-q", "-t", "ed25519", "-N", "real-pass", "-f", badKey).CombinedOutput(); err != nil {
		t.Fatalf("ssh-keygen bad: %v\n%s", err, out)
	}
	fk.put(goodKey, "good-pass")
	fk.put(badKey, "stale-wrong-pass")
	fk.put(filepath.Join(keyDir, "deleted_key"), "orphan-pass")

	// Stand-in systemctl tracking a tiny env file.
	envState := filepath.Join(t.TempDir(), "systemd.env")
	sysLog := filepath.Join(t.TempDir(), "systemctl.log")
	systemctlBin := filepath.Join(binDir, "systemctl")
	sysScript := fmt.Sprintf(`#!/bin/sh
printf 'systemctl %%s\n' "$*" >> %q
touch %q
case "$2" in
    show-environment)
        cat %q
        ;;
    set-environment)
        shift 2
        for kv in "$@"; do
            k=${kv%%=*}
            grep -v "^${k}=" %q > %q.tmp 2>/dev/null || :
            printf '%%s\n' "$kv" >> %q.tmp
            mv %q.tmp %q
        done
        ;;
    unset-environment)
        shift 2
        for k in "$@"; do
            grep -v "^${k}=" %q > %q.tmp 2>/dev/null || :
            mv %q.tmp %q
        done
        ;;
esac
`, sysLog, envState, envState, envState, envState, envState, envState, envState, envState, envState, envState, envState)
	if err := os.WriteFile(systemctlBin, []byte(sysScript), 0o755); err != nil {
		t.Fatal(err)
	}

	// Listen on a unixgram NOTIFY_SOCKET to receive READY=1.
	notifySock := filepath.Join(t.TempDir(), "notify.sock")
	nConn, err := net.ListenUnixgram("unixgram", &net.UnixAddr{Name: notifySock, Net: "unixgram"})
	if err != nil {
		t.Fatal(err)
	}
	defer nConn.Close()
	readyCh := make(chan string, 1)
	go func() {
		buf := make([]byte, 128)
		n, err := nConn.Read(buf)
		if err == nil {
			readyCh <- string(buf[:n])
		}
	}()

	runDir := t.TempDir()
	homeDir := t.TempDir()
	expectedSock := sshkeyring.SocketPath(runDir)

	// Start tide-ssh-agent as a child process so we can send SIGTERM cleanly.
	var errBuf bytes.Buffer
	cmd := exec.Command(agentBin)
	cmd.Stderr = &errBuf
	cmd.Env = append(filteredEnv(os.Environ(), "HOME", "SSH_AUTH_SOCK", "SSH_ASKPASS", "SSH_ASKPASS_REQUIRE", "TIDE_SSH_AGENT", "XDG_RUNTIME_DIR", "NOTIFY_SOCKET"),
		"HOME="+homeDir,
		"XDG_RUNTIME_DIR="+runDir,
		"NOTIFY_SOCKET="+notifySock,
		"TIDE_SSH_ASKPASS_BIN="+askpassBin,
		"TIDE_SYSTEMCTL_COMMAND="+systemctlBin,
	)
	if err := cmd.Start(); err != nil {
		t.Fatalf("start tide-ssh-agent: %v", err)
	}

	select {
	case msg := <-readyCh:
		if !strings.Contains(msg, "READY=1") {
			t.Fatalf("unexpected notify message: %q", msg)
		}
	case <-time.After(10 * time.Second):
		_ = cmd.Process.Kill()
		t.Fatalf("timed out waiting for READY=1; stderr:\n%s", errBuf.String())
	}

	// Verify systemd env has SSH_AUTH_SOCK, SSH_ASKPASS, and SSH_ASKPASS_REQUIRE=force.
	envData, _ := os.ReadFile(envState)
	if !strings.Contains(string(envData), "SSH_AUTH_SOCK="+expectedSock) {
		t.Errorf("systemd env missing SSH_AUTH_SOCK=%s:\n%s", expectedSock, envData)
	}
	if !strings.Contains(string(envData), "SSH_ASKPASS="+askpassBin) {
		t.Errorf("systemd env missing SSH_ASKPASS:\n%s", envData)
	}
	if !strings.Contains(string(envData), "SSH_ASKPASS_REQUIRE=force\n") {
		t.Errorf("systemd env missing SSH_ASKPASS_REQUIRE=force:\n%s", envData)
	}

	// Verify goodKey was preloaded into the real ssh-agent (and badKey didn't block!).
	listCmd := exec.Command("ssh-add", "-L")
	listCmd.Env = append(filteredEnv(os.Environ(), "SSH_AUTH_SOCK"), "SSH_AUTH_SOCK="+expectedSock)
	listOut, err := listCmd.CombinedOutput()
	if err != nil {
		t.Fatalf("ssh-add -L failed: %v\n%s\nagent stderr:\n%s", err, listOut, errBuf.String())
	}
	goodPub, _ := os.ReadFile(goodKey + ".pub")
	if !strings.Contains(string(listOut), strings.Fields(string(goodPub))[1]) {
		t.Errorf("goodKey not loaded in ssh-agent; ssh-add -L:\n%s", listOut)
	}

	// Send SIGTERM and verify clean exit, socket removal, and env cleanup.
	if err := cmd.Process.Signal(syscall.SIGTERM); err != nil {
		t.Fatal(err)
	}
	if err := cmd.Wait(); err != nil {
		t.Fatalf("tide-ssh-agent exited non-zero on SIGTERM: %v\nstderr:\n%s", err, errBuf.String())
	}
	if _, err := os.Stat(expectedSock); !os.IsNotExist(err) {
		t.Errorf("socket %s should be removed on shutdown", expectedSock)
	}
	envAfter, _ := os.ReadFile(envState)
	if strings.Contains(string(envAfter), "SSH_AUTH_SOCK=") || strings.Contains(string(envAfter), "SSH_ASKPASS=") || strings.Contains(string(envAfter), "SSH_ASKPASS_REQUIRE=") {
		t.Errorf("systemd env not cleaned up on stop:\n%s", envAfter)
	}
	if !strings.Contains(errBuf.String(), "couldn't preload "+badKey) {
		t.Errorf("expected warning for badKey preload failure in stderr:\n%s", errBuf.String())
	}
	if strings.Contains(errBuf.String(), "good-pass") || strings.Contains(errBuf.String(), "stale-wrong-pass") {
		t.Errorf("passphrase leaked into stderr:\n%s", errBuf.String())
	}
}

func TestServeConfirmWithoutDisplay(t *testing.T) {
	if _, err := exec.LookPath("ssh-agent"); err != nil {
		t.Skip("ssh-agent not installed")
	}
	if _, err := exec.LookPath("ssh-keygen"); err != nil {
		t.Skip("ssh-keygen not installed")
	}
	if _, err := exec.LookPath("ssh-add"); err != nil {
		t.Skip("ssh-add not installed")
	}

	binDir := t.TempDir()
	agentBin := filepath.Join(binDir, "tide-ssh-agent")
	if out, err := exec.Command("go", "build", "-o", agentBin, ".").CombinedOutput(); err != nil {
		t.Fatalf("build tide-ssh-agent: %v\n%s", err, out)
	}

	keyDir := t.TempDir()
	keyPath := filepath.Join(keyDir, "id_confirm")
	if out, err := exec.Command("ssh-keygen", "-q", "-t", "ed25519", "-N", "", "-f", keyPath).CombinedOutput(); err != nil {
		t.Fatalf("ssh-keygen: %v\n%s", err, out)
	}
	msgPath := filepath.Join(keyDir, "msg.txt")
	if err := os.WriteFile(msgPath, []byte("hello"), 0o600); err != nil {
		t.Fatal(err)
	}

	// Fake askpass script that logs SSH_ASKPASS_PROMPT and exits per decision file.
	askpassLog := filepath.Join(t.TempDir(), "askpass.log")
	decisionFile := filepath.Join(t.TempDir(), "decision")
	askpassBin := filepath.Join(binDir, "fake-askpass")
	script := fmt.Sprintf(`#!/bin/sh
printf '%%s|%%s\n' "${SSH_ASKPASS_PROMPT:-}" "$*" >> %q
if test "$(cat %q 2>/dev/null)" = allow; then
    exit 0
fi
exit 1
`, askpassLog, decisionFile)
	if err := os.WriteFile(askpassBin, []byte(script), 0o755); err != nil {
		t.Fatal(err)
	}

	// Stand-in systemctl no-op so serve doesn't touch any host systemd manager.
	systemctlBin := filepath.Join(binDir, "systemctl")
	if err := os.WriteFile(systemctlBin, []byte("#!/bin/sh\nexit 0\n"), 0o755); err != nil {
		t.Fatal(err)
	}

	notifySock := filepath.Join(t.TempDir(), "notify.sock")
	nConn, err := net.ListenUnixgram("unixgram", &net.UnixAddr{Name: notifySock, Net: "unixgram"})
	if err != nil {
		t.Fatal(err)
	}
	defer nConn.Close()
	readyCh := make(chan string, 1)
	go func() {
		buf := make([]byte, 128)
		if n, err := nConn.Read(buf); err == nil {
			readyCh <- string(buf[:n])
		}
	}()

	runDir := t.TempDir()
	homeDir := t.TempDir()
	sock := sshkeyring.SocketPath(runDir)

	var errBuf bytes.Buffer
	cmd := exec.Command(agentBin)
	cmd.Stderr = &errBuf
	// Crucially omit DISPLAY and SSH_ASKPASS_REQUIRE to match a Wayland-only
	// session without XWayland.
	cmd.Env = append(filteredEnv(os.Environ(), "HOME", "DISPLAY", "SSH_AUTH_SOCK", "SSH_ASKPASS", "SSH_ASKPASS_REQUIRE", "TIDE_SSH_AGENT", "XDG_RUNTIME_DIR", "NOTIFY_SOCKET", "DBUS_SESSION_BUS_ADDRESS"),
		"HOME="+homeDir,
		"XDG_RUNTIME_DIR="+runDir,
		"NOTIFY_SOCKET="+notifySock,
		"TIDE_SSH_ASKPASS_BIN="+askpassBin,
		"TIDE_SYSTEMCTL_COMMAND="+systemctlBin,
	)
	if err := cmd.Start(); err != nil {
		t.Fatalf("start tide-ssh-agent: %v", err)
	}
	defer func() {
		_ = cmd.Process.Signal(syscall.SIGTERM)
		_ = cmd.Wait()
	}()

	select {
	case msg := <-readyCh:
		if !strings.Contains(msg, "READY=1") {
			t.Fatalf("unexpected notify: %q", msg)
		}
	case <-time.After(10 * time.Second):
		t.Fatalf("timed out waiting for READY=1; stderr:\n%s", errBuf.String())
	}

	// Load the key with confirmation required (-c).
	addCmd := exec.Command("ssh-add", "-c", keyPath)
	addCmd.Env = append(filteredEnv(os.Environ(), "DISPLAY", "SSH_AUTH_SOCK"), "SSH_AUTH_SOCK="+sock)
	if out, err := addCmd.CombinedOutput(); err != nil {
		t.Fatalf("ssh-add -c failed: %v\n%s", err, out)
	}

	// Allow direction: signing succeeds and invokes askpass with SSH_ASKPASS_PROMPT=confirm.
	if err := os.WriteFile(decisionFile, []byte("allow"), 0o600); err != nil {
		t.Fatal(err)
	}
	signAllow := exec.Command("ssh-keygen", "-Y", "sign", "-f", keyPath+".pub", "-n", "file", msgPath)
	signAllow.Env = append(filteredEnv(os.Environ(), "DISPLAY", "SSH_AUTH_SOCK"), "SSH_AUTH_SOCK="+sock)
	if out, err := signAllow.CombinedOutput(); err != nil {
		t.Fatalf("ssh-keygen -Y sign (allow, no DISPLAY) failed: %v\n%s\nagent stderr:\n%s", err, out, errBuf.String())
	}
	logBytes, err := os.ReadFile(askpassLog)
	if err != nil || !strings.Contains(string(logBytes), "confirm|") {
		t.Fatalf("expected confirm prompt in askpass log, got %q (%v)", string(logBytes), err)
	}

	// Deny direction: signing fails when askpass exits non-zero.
	if err := os.WriteFile(decisionFile, []byte("deny"), 0o600); err != nil {
		t.Fatal(err)
	}
	_ = os.Remove(msgPath + ".sig")
	signDeny := exec.Command("ssh-keygen", "-Y", "sign", "-f", keyPath+".pub", "-n", "file", msgPath)
	signDeny.Env = append(filteredEnv(os.Environ(), "DISPLAY", "SSH_AUTH_SOCK"), "SSH_AUTH_SOCK="+sock)
	if out, err := signDeny.CombinedOutput(); err == nil {
		t.Fatalf("ssh-keygen -Y sign unexpectedly succeeded when confirmation was denied:\n%s", out)
	}
}

func TestPublishEnvReplacesDistroAskpassAndRestores(t *testing.T) {
	binDir := t.TempDir()
	askpassBin := filepath.Join(binDir, "tide-ssh-askpass")
	if err := os.WriteFile(askpassBin, []byte("#!/bin/sh\nexit 0\n"), 0o755); err != nil {
		t.Fatal(err)
	}
	envState := filepath.Join(t.TempDir(), "systemd.env")
	systemctlBin := filepath.Join(binDir, "systemctl")
	sysScript := fmt.Sprintf(`#!/bin/sh
touch %q
case "$2" in
    show-environment)
        cat %q
        ;;
    set-environment)
        shift 2
        for kv in "$@"; do
            k=${kv%%=*}
            grep -v "^${k}=" %q > %q.tmp 2>/dev/null || :
            printf '%%s\n' "$kv" >> %q.tmp
            mv %q.tmp %q
        done
        ;;
    unset-environment)
        shift 2
        for k in "$@"; do
            grep -v "^${k}=" %q > %q.tmp 2>/dev/null || :
            mv %q.tmp %q
        done
        ;;
esac
`, envState, envState, envState, envState, envState, envState, envState, envState, envState, envState, envState)
	if err := os.WriteFile(systemctlBin, []byte(sysScript), 0o755); err != nil {
		t.Fatal(err)
	}

	cfg := config{
		lookPath:     exec.LookPath,
		askpassBin:   askpassBin,
		systemctlBin: systemctlBin,
	}
	sock := filepath.Join(t.TempDir(), "ssh-agent.sock")

	// 1. Pre-existing distro askpass (/usr/bin/ksshaskpass) is replaced on start
	// alongside SSH_ASKPASS_REQUIRE=force, and restored/unset on shutdown.
	if err := os.WriteFile(envState, []byte("SSH_ASKPASS=/usr/bin/ksshaskpass\n"), 0o600); err != nil {
		t.Fatal(err)
	}
	var errBuf bytes.Buffer
	setAskpass, prevAskpass, setAskpassRequire := publishEnv(sock, &errBuf, cfg)
	if !setAskpass || prevAskpass != "/usr/bin/ksshaskpass" || !setAskpassRequire {
		t.Fatalf("publishEnv(ksshaskpass) = (%v, %q, %v), want (true, /usr/bin/ksshaskpass, true); stderr=%s", setAskpass, prevAskpass, setAskpassRequire, errBuf.String())
	}
	got, _ := os.ReadFile(envState)
	if !strings.Contains(string(got), "SSH_ASKPASS="+askpassBin+"\n") {
		t.Fatalf("expected SSH_ASKPASS replaced with %s, got:\n%s", askpassBin, got)
	}
	if !strings.Contains(string(got), "SSH_ASKPASS_REQUIRE=force\n") {
		t.Fatalf("expected SSH_ASKPASS_REQUIRE=force, got:\n%s", got)
	}

	unpublishEnv(sock, setAskpass, prevAskpass, setAskpassRequire, &errBuf, cfg)
	gotAfter, _ := os.ReadFile(envState)
	if !strings.Contains(string(gotAfter), "SSH_ASKPASS=/usr/bin/ksshaskpass\n") {
		t.Fatalf("expected SSH_ASKPASS restored to /usr/bin/ksshaskpass on stop, got:\n%s", gotAfter)
	}
	if strings.Contains(string(gotAfter), "SSH_AUTH_SOCK=") || strings.Contains(string(gotAfter), "SSH_ASKPASS_REQUIRE=") {
		t.Fatalf("expected SSH_AUTH_SOCK and SSH_ASKPASS_REQUIRE unset on stop, got:\n%s", gotAfter)
	}

	// 2. Pre-existing SSH_ASKPASS_REQUIRE is preserved on start and not unset on stop.
	if err := os.WriteFile(envState, []byte("SSH_ASKPASS_REQUIRE=prefer\n"), 0o600); err != nil {
		t.Fatal(err)
	}
	errBuf.Reset()
	setAskpass, prevAskpass, setAskpassRequire = publishEnv(sock, &errBuf, cfg)
	if !setAskpass || prevAskpass != "" || setAskpassRequire {
		t.Fatalf("publishEnv(existing require) = (%v, %q, %v), want (true, \"\", false)", setAskpass, prevAskpass, setAskpassRequire)
	}
	gotPref, _ := os.ReadFile(envState)
	if !strings.Contains(string(gotPref), "SSH_ASKPASS_REQUIRE=prefer\n") {
		t.Fatalf("expected SSH_ASKPASS_REQUIRE=prefer preserved, got:\n%s", gotPref)
	}
	unpublishEnv(sock, setAskpass, prevAskpass, setAskpassRequire, &errBuf, cfg)
	gotPrefAfter, _ := os.ReadFile(envState)
	if !strings.Contains(string(gotPrefAfter), "SSH_ASKPASS_REQUIRE=prefer\n") {
		t.Fatalf("expected SSH_ASKPASS_REQUIRE=prefer preserved on stop, got:\n%s", gotPrefAfter)
	}

	// 3. Custom SSH_ASKPASS is preserved untouched and SSH_ASKPASS_REQUIRE is left unset.
	if err := os.WriteFile(envState, []byte("SSH_ASKPASS=/usr/bin/custom-askpass\n"), 0o600); err != nil {
		t.Fatal(err)
	}
	errBuf.Reset()
	setAskpass, prevAskpass, setAskpassRequire = publishEnv(sock, &errBuf, cfg)
	if setAskpass || prevAskpass != "" || setAskpassRequire {
		t.Fatalf("publishEnv(custom) = (%v, %q, %v), want (false, \"\", false)", setAskpass, prevAskpass, setAskpassRequire)
	}
	gotCustom, _ := os.ReadFile(envState)
	if !strings.Contains(string(gotCustom), "SSH_ASKPASS=/usr/bin/custom-askpass\n") {
		t.Fatalf("expected custom SSH_ASKPASS untouched, got:\n%s", gotCustom)
	}
	if strings.Contains(string(gotCustom), "SSH_ASKPASS_REQUIRE=") {
		t.Fatalf("expected SSH_ASKPASS_REQUIRE unset with custom SSH_ASKPASS, got:\n%s", gotCustom)
	}

	// 4. resolveAgentAskpass replaces empty and distro askpasses, preserving custom ones.
	if got := resolveAgentAskpass("", cfg); got != askpassBin {
		t.Errorf("resolveAgentAskpass(\"\") = %q, want %q", got, askpassBin)
	}
	if got := resolveAgentAskpass("/usr/bin/ksshaskpass", cfg); got != askpassBin {
		t.Errorf("resolveAgentAskpass(ksshaskpass) = %q, want %q", got, askpassBin)
	}
	if got := resolveAgentAskpass("/usr/bin/custom-askpass", cfg); got != "/usr/bin/custom-askpass" {
		t.Errorf("resolveAgentAskpass(custom) = %q, want /usr/bin/custom-askpass", got)
	}
}

func TestPreloadUnencryptedDefaultKeysWithLockedKeyring(t *testing.T) {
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
	fk.locked = true

	homeDir := t.TempDir()
	sshDir := filepath.Join(homeDir, ".ssh")
	if err := os.MkdirAll(sshDir, 0o700); err != nil {
		t.Fatal(err)
	}
	plainKey := filepath.Join(sshDir, "id_ed25519")
	encKey := filepath.Join(sshDir, "id_rsa")
	badPermKey := filepath.Join(sshDir, "id_ecdsa")
	if out, err := exec.Command("ssh-keygen", "-q", "-t", "ed25519", "-N", "", "-f", plainKey).CombinedOutput(); err != nil {
		t.Fatalf("ssh-keygen plain: %v\n%s", err, out)
	}
	if out, err := exec.Command("ssh-keygen", "-q", "-t", "rsa", "-b", "2048", "-N", "secret", "-f", encKey).CombinedOutput(); err != nil {
		t.Fatalf("ssh-keygen enc: %v\n%s", err, out)
	}
	if out, err := exec.Command("ssh-keygen", "-q", "-t", "ecdsa", "-N", "", "-f", badPermKey).CombinedOutput(); err != nil {
		t.Fatalf("ssh-keygen badperm: %v\n%s", err, out)
	}
	if err := os.Chmod(badPermKey, 0o644); err != nil {
		t.Fatal(err)
	}

	// Start a real ssh-agent on a temp socket.
	sock := filepath.Join(t.TempDir(), "agent.sock")
	agent := exec.Command("ssh-agent", "-D", "-a", sock)
	stdout, err := agent.StdoutPipe()
	if err != nil {
		t.Fatal(err)
	}
	if err := agent.Start(); err != nil {
		t.Fatal(err)
	}
	defer func() {
		_ = agent.Process.Kill()
		_ = agent.Wait()
	}()
	buf := make([]byte, 256)
	if _, err := stdout.Read(buf); err != nil {
		t.Fatalf("waiting for ssh-agent ready: %v", err)
	}

	cfg := config{
		connectSession: func() (*dbus.Conn, error) {
			c, err := dbus.Dial(addr)
			if err != nil {
				return nil, err
			}
			if err := c.Auth(nil); err != nil {
				_ = c.Close()
				return nil, err
			}
			if err := c.Hello(); err != nil {
				_ = c.Close()
				return nil, err
			}
			return c, nil
		},
		lookPath: exec.LookPath,
		getenv: func(k string) string {
			if k == "HOME" {
				return homeDir
			}
			return ""
		},
		sshAddBin:      "ssh-add",
		askpassBin:     "false",
		preloadTimeout: 5 * time.Second,
	}

	var errBuf bytes.Buffer
	preloadKeys(sock, &errBuf, cfg)

	listCmd := exec.Command("ssh-add", "-L")
	listCmd.Env = append(filteredEnv(os.Environ(), "SSH_AUTH_SOCK"), "SSH_AUTH_SOCK="+sock)
	listOut, err := listCmd.CombinedOutput()
	if err != nil {
		t.Fatalf("ssh-add -L failed: %v\n%s\nstderr:\n%s", err, listOut, errBuf.String())
	}
	plainPub, _ := os.ReadFile(plainKey + ".pub")
	encPub, _ := os.ReadFile(encKey + ".pub")
	if !strings.Contains(string(listOut), strings.Fields(string(plainPub))[1]) {
		t.Errorf("unencrypted default key was not preloaded; ssh-add -L:\n%s\nstderr:\n%s", listOut, errBuf.String())
	}
	if strings.Contains(string(listOut), strings.Fields(string(encPub))[1]) {
		t.Errorf("encrypted default key should not be loaded; ssh-add -L:\n%s", listOut)
	}
	if strings.Contains(errBuf.String(), "couldn't preload default key "+encKey) {
		t.Errorf("encrypted default key should skip quietly without warning:\n%s", errBuf.String())
	}
	if !strings.Contains(errBuf.String(), "couldn't preload default key "+badPermKey) {
		t.Errorf("expected warning for bad-permission default key in stderr:\n%s", errBuf.String())
	}
}

func TestPreloadDefaultKeysHasIndependentTimeout(t *testing.T) {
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

	homeDir := t.TempDir()
	sshDir := filepath.Join(homeDir, ".ssh")
	if err := os.MkdirAll(sshDir, 0o700); err != nil {
		t.Fatal(err)
	}
	savedKey := filepath.Join(t.TempDir(), "id_saved")
	plainKey := filepath.Join(sshDir, "id_ed25519")
	if out, err := exec.Command("ssh-keygen", "-q", "-t", "ed25519", "-N", "pass", "-f", savedKey).CombinedOutput(); err != nil {
		t.Fatalf("ssh-keygen saved: %v\n%s", err, out)
	}
	if out, err := exec.Command("ssh-keygen", "-q", "-t", "ed25519", "-N", "", "-f", plainKey).CombinedOutput(); err != nil {
		t.Fatalf("ssh-keygen plain: %v\n%s", err, out)
	}
	fk.put(savedKey, "pass")
	// Also give the unencrypted default key a stale keyring entry to verify
	// a failed keyring preload does not mark it seen and block default preload.
	fk.put(plainKey, "stale-pass")

	sock := filepath.Join(t.TempDir(), "agent.sock")
	agent := exec.Command("ssh-agent", "-D", "-a", sock)
	stdout, err := agent.StdoutPipe()
	if err != nil {
		t.Fatal(err)
	}
	if err := agent.Start(); err != nil {
		t.Fatal(err)
	}
	defer func() {
		_ = agent.Process.Kill()
		_ = agent.Wait()
	}()
	buf := make([]byte, 256)
	if _, err := stdout.Read(buf); err != nil {
		t.Fatalf("waiting for ssh-agent ready: %v", err)
	}

	ctxCalls := 0
	cfg := config{
		connectSession: func() (*dbus.Conn, error) {
			c, err := dbus.Dial(addr)
			if err != nil {
				return nil, err
			}
			if err := c.Auth(nil); err != nil {
				_ = c.Close()
				return nil, err
			}
			if err := c.Hello(); err != nil {
				_ = c.Close()
				return nil, err
			}
			return c, nil
		},
		lookPath: exec.LookPath,
		getenv: func(k string) string {
			if k == "HOME" {
				return homeDir
			}
			return ""
		},
		newPreloadContext: func() (context.Context, context.CancelFunc) {
			ctxCalls++
			if ctxCalls == 1 {
				// Simulate an expired/canceled keyring preload budget.
				ctx, cancel := context.WithCancel(context.Background())
				cancel()
				return ctx, cancel
			}
			return context.WithTimeout(context.Background(), 5*time.Second)
		},
		sshAddBin:      "ssh-add",
		askpassBin:     "false",
		preloadTimeout: 5 * time.Second,
	}

	var errBuf bytes.Buffer
	preloadKeys(sock, &errBuf, cfg)

	if ctxCalls != 2 {
		t.Fatalf("expected 2 independent preload contexts, got %d", ctxCalls)
	}
	if !strings.Contains(errBuf.String(), "couldn't preload "+savedKey) {
		t.Errorf("expected failed keyring preload warning for %s, got:\n%s", savedKey, errBuf.String())
	}
	listCmd := exec.Command("ssh-add", "-L")
	listCmd.Env = append(filteredEnv(os.Environ(), "SSH_AUTH_SOCK"), "SSH_AUTH_SOCK="+sock)
	listOut, err := listCmd.CombinedOutput()
	if err != nil {
		t.Fatalf("ssh-add -L failed: %v\n%s\nstderr:\n%s", err, listOut, errBuf.String())
	}
	plainPub, _ := os.ReadFile(plainKey + ".pub")
	if !strings.Contains(string(listOut), strings.Fields(string(plainPub))[1]) {
		t.Errorf("unencrypted default key was not preloaded after keyring timeout; ssh-add -L:\n%s\nstderr:\n%s", listOut, errBuf.String())
	}
}
