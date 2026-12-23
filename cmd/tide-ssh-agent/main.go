// Command tide-ssh-agent runs and supervises OpenSSH's ssh-agent for a tide
// session (SPEC.md §5.7).
//
//	tide-ssh-agent --check     exits 0 when tide should run its agent, 1 to stand aside
//	tide-ssh-agent --preload   loads keyring-saved and unencrypted default keys into $SSH_AUTH_SOCK
//	tide-ssh-agent             runs ssh-agent on $XDG_RUNTIME_DIR/tide/ssh-agent.sock
//
// Standing aside: if TIDE_SSH_AGENT=0, ssh-agent isn't installed, or
// SSH_AUTH_SOCK already points to another live Unix socket (for example a
// work machine's custom agent), tide does nothing and leaves it untouched.
//
// When running, it binds $XDG_RUNTIME_DIR/tide/ssh-agent.sock via
// `ssh-agent -D`, publishes SSH_AUTH_SOCK (and SSH_ASKPASS=tide-ssh-askpass
// plus SSH_ASKPASS_REQUIRE=force when unset or replacing a distro desktop
// askpass) to systemd's user manager, preloads keys whose passphrases are
// stored in the already-unlocked login keyring plus any unencrypted default
// keys, notifies systemd (READY=1), and cleans up on shutdown without
// clobbering externally changed variables.
package main

import (
	"bufio"
	"context"
	"errors"
	"fmt"
	"io"
	"net"
	"os"
	"os/exec"
	"os/signal"
	"path/filepath"
	"strings"
	"syscall"
	"time"

	"github.com/godbus/dbus/v5"
	"github.com/mikelward/tide/internal/sshkeyring"
)

const (
	agentReadyTimeout = 5 * time.Second
	preloadTimeout    = 5 * time.Second
	stopTimeout       = 3 * time.Second
)

type config struct {
	connectSession    func() (*dbus.Conn, error)
	lookPath          func(string) (string, error)
	getenv            func(string) string
	newPreloadContext func() (context.Context, context.CancelFunc)
	sshAgentBin       string
	sshAddBin         string
	askpassBin        string
	systemctlBin      string
	notifySocket      string
	readyTimeout      time.Duration
	preloadTimeout    time.Duration
}

func (c config) preloadContext() (context.Context, context.CancelFunc) {
	if c.newPreloadContext != nil {
		return c.newPreloadContext()
	}
	return context.WithTimeout(context.Background(), c.preloadTimeout)
}

func defaultConfig() config {
	sshAgent := os.Getenv("TIDE_SSH_AGENT_BIN")
	if sshAgent == "" {
		sshAgent = "ssh-agent"
	}
	sshAdd := os.Getenv("TIDE_SSH_ADD_COMMAND")
	if sshAdd == "" {
		sshAdd = "ssh-add"
	}
	askpass := os.Getenv("TIDE_SSH_ASKPASS_BIN")
	if askpass == "" {
		askpass = "tide-ssh-askpass"
	}
	systemctl := os.Getenv("TIDE_SYSTEMCTL_COMMAND")
	if systemctl == "" {
		systemctl = "systemctl"
	}
	return config{
		connectSession: func() (*dbus.Conn, error) { return dbus.ConnectSessionBus() },
		lookPath:       exec.LookPath,
		getenv:         os.Getenv,
		sshAgentBin:    sshAgent,
		sshAddBin:      sshAdd,
		askpassBin:     askpass,
		systemctlBin:   systemctl,
		notifySocket:   os.Getenv("NOTIFY_SOCKET"),
		readyTimeout:   agentReadyTimeout,
		preloadTimeout: preloadTimeout,
	}
}

func main() {
	os.Exit(run(os.Args[1:], os.Stderr, defaultConfig()))
}

func run(args []string, stderr io.Writer, cfg config) int {
	if len(args) > 0 {
		switch args[0] {
		case "-h", "--help":
			fmt.Fprintln(stderr, "usage: tide-ssh-agent [--check | --live-socket PATH | --preload]")
			return 0
		case "--check":
			if len(args) != 1 {
				fmt.Fprintln(stderr, "tide-ssh-agent: --check takes no arguments")
				return 2
			}
			_, reason := shouldRun(cfg)
			if reason != "" {
				fmt.Fprintf(stderr, "tide-ssh-agent: skipping: %s\n", reason)
				return 1
			}
			return 0
		case "--live-socket":
			if len(args) != 2 || args[1] == "" {
				fmt.Fprintln(stderr, "tide-ssh-agent: --live-socket requires a socket path")
				return 2
			}
			if sshkeyring.IsLiveSocket(args[1]) {
				return 0
			}
			return 1
		case "--preload":
			if len(args) != 1 {
				fmt.Fprintln(stderr, "tide-ssh-agent: --preload takes no arguments")
				return 2
			}
			sock := cfg.getenv("SSH_AUTH_SOCK")
			if sock == "" {
				fmt.Fprintln(stderr, "tide-ssh-agent: SSH_AUTH_SOCK isn't set")
				return 1
			}
			preloadKeys(sock, stderr, cfg)
			return 0
		default:
			if strings.HasPrefix(args[0], "--live-socket=") {
				if len(args) != 1 {
					fmt.Fprintln(stderr, "tide-ssh-agent: --live-socket takes one socket path")
					return 2
				}
				p := strings.TrimPrefix(args[0], "--live-socket=")
				if p == "" {
					fmt.Fprintln(stderr, "tide-ssh-agent: --live-socket requires a socket path")
					return 2
				}
				if sshkeyring.IsLiveSocket(p) {
					return 0
				}
				return 1
			}
			fmt.Fprintf(stderr, "tide-ssh-agent: unknown option %q\n", args[0])
			return 2
		}
	}
	return serve(stderr, cfg)
}

// shouldRun returns the socket path to bind if tide's agent should run, or a
// non-empty reason to stand aside / skip.
func shouldRun(cfg config) (string, string) {
	if cfg.getenv("TIDE_SSH_AGENT") == "0" {
		return "", "TIDE_SSH_AGENT=0"
	}
	if _, err := cfg.lookPath(cfg.sshAgentBin); err != nil {
		return "", fmt.Sprintf("%s isn't installed", cfg.sshAgentBin)
	}
	runtimeDir := cfg.getenv("XDG_RUNTIME_DIR")
	if runtimeDir == "" {
		return "", "XDG_RUNTIME_DIR isn't set"
	}
	fi, err := os.Stat(runtimeDir)
	if err != nil || !fi.IsDir() {
		return "", fmt.Sprintf("XDG_RUNTIME_DIR (%s) isn't a directory", runtimeDir)
	}
	if ext, ok := sshkeyring.ExistingExternalAgent(cfg.getenv("SSH_AUTH_SOCK"), runtimeDir); ok {
		return "", fmt.Sprintf("standing aside: SSH_AUTH_SOCK is already set to %s", ext)
	}
	return sshkeyring.SocketPath(runtimeDir), ""
}

func serve(stderr io.Writer, cfg config) int {
	sock, reason := shouldRun(cfg)
	if reason != "" {
		fmt.Fprintf(stderr, "tide-ssh-agent: not starting: %s\n", reason)
		return 0
	}
	dir := filepath.Dir(sock)
	if err := os.MkdirAll(dir, 0o700); err != nil {
		fmt.Fprintf(stderr, "tide-ssh-agent: couldn't create %s: %v\n", dir, err)
		return 1
	}
	if fi, err := os.Lstat(sock); err == nil {
		if fi.Mode()&os.ModeSocket == 0 {
			fmt.Fprintf(stderr, "tide-ssh-agent: %s exists and isn't a socket; refusing to remove it\n", sock)
			return 1
		}
		if err := os.Remove(sock); err != nil {
			fmt.Fprintf(stderr, "tide-ssh-agent: couldn't remove stale socket %s: %v\n", sock, err)
			return 1
		}
	} else if !errors.Is(err, os.ErrNotExist) {
		fmt.Fprintf(stderr, "tide-ssh-agent: couldn't inspect %s: %v\n", sock, err)
		return 1
	}

	fmt.Fprintf(stderr, "tide-ssh-agent: starting ssh-agent on %s\n", sock)
	cmd := exec.Command(cfg.sshAgentBin, "-D", "-a", sock)
	cmd.Stderr = stderr
	askpass := resolveAgentAskpass(cfg.getenv("SSH_ASKPASS"), cfg)
	askpassRequire := cfg.getenv("SSH_ASKPASS_REQUIRE")
	// OpenSSH < 10 checks DISPLAY (not WAYLAND_DISPLAY) unless
	// SSH_ASKPASS_REQUIRE=force is set, so without it `ssh-add -c`
	// confirmations fail in Wayland-only sessions without XWayland.
	if askpass != "" && askpassRequire == "" {
		askpassRequire = "force"
	}
	if askpass != "" || askpassRequire != "" {
		agentEnv := filteredEnv(os.Environ(), "SSH_ASKPASS", "SSH_ASKPASS_REQUIRE")
		if askpass != "" {
			agentEnv = append(agentEnv, "SSH_ASKPASS="+askpass)
		}
		if askpassRequire != "" {
			agentEnv = append(agentEnv, "SSH_ASKPASS_REQUIRE="+askpassRequire)
		}
		cmd.Env = agentEnv
	}
	stdout, err := cmd.StdoutPipe()
	if err != nil {
		fmt.Fprintf(stderr, "tide-ssh-agent: couldn't pipe ssh-agent stdout: %v\n", err)
		return 1
	}
	if err := cmd.Start(); err != nil {
		fmt.Fprintf(stderr, "tide-ssh-agent: couldn't start %s: %v\n", cfg.sshAgentBin, err)
		return 1
	}

	// OpenSSH's `ssh-agent -D` prints its SSH_AUTH_SOCK=... line to stdout
	// only after bind() and listen() succeed, giving a race-free ready barrier.
	readyCh := make(chan error, 1)
	go func() {
		scanner := bufio.NewScanner(stdout)
		sent := false
		for scanner.Scan() {
			if !sent {
				readyCh <- nil
				sent = true
			}
		}
		if !sent {
			if err := scanner.Err(); err != nil {
				readyCh <- err
			} else {
				readyCh <- errors.New("ssh-agent closed stdout before reporting ready")
			}
		}
	}()

	waitCh := make(chan error, 1)
	go func() {
		waitCh <- cmd.Wait()
	}()

	select {
	case err := <-readyCh:
		if err != nil {
			fmt.Fprintf(stderr, "tide-ssh-agent: ssh-agent failed to become ready: %v\n", err)
			_ = cmd.Process.Kill()
			<-waitCh
			return 1
		}
	case err := <-waitCh:
		fmt.Fprintf(stderr, "tide-ssh-agent: ssh-agent exited before becoming ready: %v\n", err)
		return 1
	case <-time.After(cfg.readyTimeout):
		fmt.Fprintf(stderr, "tide-ssh-agent: ssh-agent didn't bind %s within %s\n", sock, cfg.readyTimeout)
		_ = cmd.Process.Kill()
		<-waitCh
		return 1
	}

	setAskpass, prevAskpass, setAskpassRequire := publishEnv(sock, stderr, cfg)
	preloadKeys(sock, stderr, cfg)

	if err := sdNotifyReady(cfg.notifySocket); err != nil {
		fmt.Fprintf(stderr, "tide-ssh-agent: couldn't notify systemd: %v\n", err)
	}

	sigCh := make(chan os.Signal, 1)
	signal.Notify(sigCh, syscall.SIGTERM, syscall.SIGINT)
	defer signal.Stop(sigCh)

	exitCode := 0
	select {
	case sig := <-sigCh:
		fmt.Fprintf(stderr, "tide-ssh-agent: stopping on %s\n", sig)
		_ = cmd.Process.Signal(syscall.SIGTERM)
		select {
		case <-waitCh:
		case <-time.After(stopTimeout):
			fmt.Fprintln(stderr, "tide-ssh-agent: ssh-agent didn't exit in time; killing")
			_ = cmd.Process.Kill()
			<-waitCh
		}
	case err := <-waitCh:
		if err != nil {
			fmt.Fprintf(stderr, "tide-ssh-agent: ssh-agent exited unexpectedly: %v\n", err)
			exitCode = 1
		} else {
			fmt.Fprintln(stderr, "tide-ssh-agent: ssh-agent exited")
		}
	}

	unpublishEnv(sock, setAskpass, prevAskpass, setAskpassRequire, stderr, cfg)
	if fi, err := os.Lstat(sock); err == nil && fi.Mode()&os.ModeSocket != 0 {
		if err := os.Remove(sock); err != nil {
			fmt.Fprintf(stderr, "tide-ssh-agent: couldn't remove socket %s: %v\n", sock, err)
		}
	}
	fmt.Fprintf(stderr, "tide-ssh-agent: stopped (exit %d)\n", exitCode)
	return exitCode
}

func systemdEnv(cfg config) (map[string]string, error) {
	if _, err := cfg.lookPath(cfg.systemctlBin); err != nil {
		return nil, err
	}
	ctx, cancel := context.WithTimeout(context.Background(), 3*time.Second)
	defer cancel()
	out, err := exec.CommandContext(ctx, cfg.systemctlBin, "--user", "show-environment").Output()
	if err != nil {
		return nil, err
	}
	env := map[string]string{}
	scanner := bufio.NewScanner(strings.NewReader(string(out)))
	for scanner.Scan() {
		line := scanner.Text()
		if i := strings.IndexByte(line, '='); i > 0 {
			env[line[:i]] = line[i+1:]
		}
	}
	return env, nil
}

func resolveAgentAskpass(cur string, cfg config) string {
	if cur == "" || sshkeyring.IsDistroAskpass(cur) {
		if askpassPath, err := cfg.lookPath(cfg.askpassBin); err == nil {
			return askpassPath
		}
	}
	return cur
}

// publishEnv exports SSH_AUTH_SOCK (and SSH_ASKPASS plus
// SSH_ASKPASS_REQUIRE=force when unset or replacing a distro desktop askpass)
// to systemd's user manager, returning whether it set SSH_ASKPASS, any
// previous distro value to restore on shutdown, and whether it set
// SSH_ASKPASS_REQUIRE.
func publishEnv(sock string, stderr io.Writer, cfg config) (bool, string, bool) {
	if _, err := cfg.lookPath(cfg.systemctlBin); err != nil {
		fmt.Fprintf(stderr, "tide-ssh-agent: %s not found, skipping systemd environment export\n", cfg.systemctlBin)
		return false, "", false
	}
	args := []string{"--user", "set-environment", "SSH_AUTH_SOCK=" + sock}
	setAskpass := false
	prevAskpass := ""
	setAskpassRequire := false
	if _, err := cfg.lookPath(cfg.askpassBin); err == nil {
		cur, err := systemdEnv(cfg)
		if err != nil {
			fmt.Fprintf(stderr, "tide-ssh-agent: couldn't read systemd environment before setting SSH_ASKPASS: %v\n", err)
		}
		curAskpass := ""
		curRequire := ""
		if err == nil {
			curAskpass = cur["SSH_ASKPASS"]
			curRequire = cur["SSH_ASKPASS_REQUIRE"]
		}
		if err != nil || curAskpass == "" || sshkeyring.IsDistroAskpass(curAskpass) {
			args = append(args, "SSH_ASKPASS="+cfg.askpassBin)
			setAskpass = true
			prevAskpass = curAskpass
			if err != nil || curRequire == "" {
				args = append(args, "SSH_ASKPASS_REQUIRE=force")
				setAskpassRequire = true
			}
		}
	}
	ctx, cancel := context.WithTimeout(context.Background(), 3*time.Second)
	defer cancel()
	if out, err := exec.CommandContext(ctx, cfg.systemctlBin, args...).CombinedOutput(); err != nil {
		fmt.Fprintf(stderr, "tide-ssh-agent: couldn't export environment to systemd: %v (%s)\n", err, strings.TrimSpace(string(out)))
		return false, "", false
	}
	return setAskpass, prevAskpass, setAskpassRequire
}

// unpublishEnv removes SSH_AUTH_SOCK and cleans up SSH_ASKPASS and
// SSH_ASKPASS_REQUIRE in systemd's user manager only if they still hold the
// values tide-ssh-agent set. If publishEnv replaced a distro desktop askpass,
// that value is restored so a subsequent non-tide session inherits it.
func unpublishEnv(sock string, setAskpass bool, prevAskpass string, setAskpassRequire bool, stderr io.Writer, cfg config) {
	cur, err := systemdEnv(cfg)
	if err != nil {
		fmt.Fprintf(stderr, "tide-ssh-agent: couldn't read systemd environment on shutdown: %v\n", err)
		return
	}
	var unset []string
	if cur["SSH_AUTH_SOCK"] == sock {
		unset = append(unset, "SSH_AUTH_SOCK")
	}
	restoreAskpass := false
	if setAskpass && cur["SSH_ASKPASS"] == cfg.askpassBin {
		if prevAskpass != "" && prevAskpass != cfg.askpassBin {
			restoreAskpass = true
		} else {
			unset = append(unset, "SSH_ASKPASS")
		}
	}
	if setAskpassRequire && cur["SSH_ASKPASS_REQUIRE"] == "force" {
		unset = append(unset, "SSH_ASKPASS_REQUIRE")
	}
	if len(unset) > 0 {
		args := append([]string{"--user", "unset-environment"}, unset...)
		ctx, cancel := context.WithTimeout(context.Background(), 3*time.Second)
		defer cancel()
		if out, err := exec.CommandContext(ctx, cfg.systemctlBin, args...).CombinedOutput(); err != nil {
			fmt.Fprintf(stderr, "tide-ssh-agent: couldn't clear systemd environment: %v (%s)\n", err, strings.TrimSpace(string(out)))
		}
	}
	if restoreAskpass {
		ctx, cancel := context.WithTimeout(context.Background(), 3*time.Second)
		defer cancel()
		if out, err := exec.CommandContext(ctx, cfg.systemctlBin, "--user", "set-environment", "SSH_ASKPASS="+prevAskpass).CombinedOutput(); err != nil {
			fmt.Fprintf(stderr, "tide-ssh-agent: couldn't restore SSH_ASKPASS in systemd environment: %v (%s)\n", err, strings.TrimSpace(string(out)))
		}
	}
}

func preloadKeys(sock string, stderr io.Writer, cfg config) {
	sshAddPath, err := cfg.lookPath(cfg.sshAddBin)
	if err != nil {
		fmt.Fprintf(stderr, "tide-ssh-agent: %s not found, skipping SSH key preload\n", cfg.sshAddBin)
		return
	}

	seen := map[string]bool{}
	preloadKeyringKeys(sock, sshAddPath, seen, stderr, cfg)
	preloadDefaultKeys(sock, sshAddPath, seen, stderr, cfg)
}

func preloadKeyringKeys(sock, sshAddPath string, seen map[string]bool, stderr io.Writer, cfg config) {
	askpassPath, err := cfg.lookPath(cfg.askpassBin)
	if err != nil {
		fmt.Fprintf(stderr, "tide-ssh-agent: %s not found, skipping keyring preload\n", cfg.askpassBin)
		return
	}
	conn, err := cfg.connectSession()
	if err != nil {
		fmt.Fprintf(stderr, "tide-ssh-agent: couldn't connect to session bus for keyring preload: %v\n", err)
		return
	}
	defer conn.Close()

	kr := sshkeyring.NewSecretService(conn)
	paths, locked, err := kr.SavedKeys()
	if err != nil {
		fmt.Fprintf(stderr, "tide-ssh-agent: couldn't list saved SSH keys from keyring: %v\n", err)
		return
	}
	if locked {
		fmt.Fprintln(stderr, "tide-ssh-agent: login keyring is locked, skipping keyring SSH key preload")
		return
	}
	if len(paths) == 0 {
		return
	}

	ctx, cancel := cfg.preloadContext()
	defer cancel()

	loaded := 0
	for _, keyPath := range paths {
		fi, err := os.Stat(keyPath)
		if err != nil {
			if !errors.Is(err, os.ErrNotExist) {
				fmt.Fprintf(stderr, "tide-ssh-agent: skipping %s: %v\n", keyPath, err)
			}
			continue
		}
		if !fi.Mode().IsRegular() {
			continue
		}
		cmd := exec.CommandContext(ctx, sshAddPath, keyPath)
		cmd.Stdin = nil
		cmd.Env = append(filteredEnv(os.Environ(),
			"SSH_AUTH_SOCK",
			"SSH_ASKPASS",
			"SSH_ASKPASS_REQUIRE",
			"TIDE_SSH_ASKPASS_NONINTERACTIVE",
			"TIDE_SSH_ASKPASS_KEY",
			"TIDE_SSH_ASKPASS_SKIP_KEYRING",
		),
			"SSH_AUTH_SOCK="+sock,
			"SSH_ASKPASS="+askpassPath,
			"SSH_ASKPASS_REQUIRE=force",
			"TIDE_SSH_ASKPASS_NONINTERACTIVE=1",
			"TIDE_SSH_ASKPASS_KEY="+keyPath,
		)
		out, err := cmd.CombinedOutput()
		if err != nil {
			fmt.Fprintf(stderr, "tide-ssh-agent: couldn't preload %s: %v (%s)\n", keyPath, err, strings.TrimSpace(string(out)))
			continue
		}
		seen[sshkeyring.CleanKeyPath(keyPath)] = true
		loaded++
	}
	if loaded > 0 {
		fmt.Fprintf(stderr, "tide-ssh-agent: preloaded %d key(s) from the login keyring\n", loaded)
	}
}

// preloadDefaultKeys loads any unseen unencrypted default SSH keys from
// $HOME/.ssh without prompting. Encrypted default keys not saved in the
// keyring are skipped cleanly (never opening a prompt or querying the keyring).
func preloadDefaultKeys(sock, sshAddPath string, seen map[string]bool, stderr io.Writer, cfg config) {
	defaults := sshkeyring.DefaultKeyPaths(cfg.getenv("HOME"))
	var pending []string
	for _, keyPath := range defaults {
		if !seen[sshkeyring.CleanKeyPath(keyPath)] {
			pending = append(pending, keyPath)
		}
	}
	if len(pending) == 0 {
		return
	}

	// Prefer `false` over tide-ssh-askpass so encrypted default keys exit 1
	// immediately with no /proc walk or ssh-askpass.log noise, and never set
	// TIDE_SSH_ASKPASS_KEY so no keyring secret can be returned.
	useFalse := false
	askpassPath, err := cfg.lookPath("false")
	if err == nil {
		useFalse = true
	} else if askpassPath, err = cfg.lookPath(cfg.askpassBin); err != nil {
		fmt.Fprintf(stderr, "tide-ssh-agent: neither false nor %s found, skipping default SSH key preload\n", cfg.askpassBin)
		return
	}

	ctx, cancel := cfg.preloadContext()
	defer cancel()

	loaded := 0
	for _, keyPath := range pending {
		cmd := exec.CommandContext(ctx, sshAddPath, keyPath)
		cmd.Stdin = nil
		env := append(filteredEnv(os.Environ(),
			"SSH_AUTH_SOCK",
			"SSH_ASKPASS",
			"SSH_ASKPASS_REQUIRE",
			"TIDE_SSH_ASKPASS_NONINTERACTIVE",
			"TIDE_SSH_ASKPASS_KEY",
			"TIDE_SSH_ASKPASS_SKIP_KEYRING",
		),
			"SSH_AUTH_SOCK="+sock,
			"SSH_ASKPASS="+askpassPath,
			"SSH_ASKPASS_REQUIRE=force",
		)
		if !useFalse {
			env = append(env, "TIDE_SSH_ASKPASS_NONINTERACTIVE=1")
		}
		cmd.Env = env
		out, err := cmd.CombinedOutput()
		if err != nil {
			msg := strings.TrimSpace(string(out))
			if ctx.Err() != nil {
				fmt.Fprintf(stderr, "tide-ssh-agent: timed out preloading default key %s: %v\n", keyPath, err)
			} else if msg != "" && (useFalse || !strings.Contains(msg, "prompt skipped in non-interactive mode")) {
				// Expected skip: OpenSSH exits 1 with empty output when
				// SSH_ASKPASS=false refuses an encrypted key. Anything else
				// (such as bad file permissions) is reported.
				fmt.Fprintf(stderr, "tide-ssh-agent: couldn't preload default key %s: %v (%s)\n", keyPath, err, msg)
			}
			continue
		}
		loaded++
	}
	if loaded > 0 {
		fmt.Fprintf(stderr, "tide-ssh-agent: preloaded %d unencrypted default key(s)\n", loaded)
	}
}

func filteredEnv(env []string, drop ...string) []string {
	skip := map[string]bool{}
	for _, k := range drop {
		skip[k] = true
	}
	out := make([]string, 0, len(env))
	for _, kv := range env {
		name := kv
		if i := strings.IndexByte(kv, '='); i >= 0 {
			name = kv[:i]
		}
		if !skip[name] {
			out = append(out, kv)
		}
	}
	return out
}

func sdNotifyReady(notifySock string) error {
	if notifySock == "" {
		return nil
	}
	if strings.HasPrefix(notifySock, "@") {
		notifySock = "\x00" + notifySock[1:]
	}
	addr := &net.UnixAddr{Name: notifySock, Net: "unixgram"}
	conn, err := net.DialUnix("unixgram", nil, addr)
	if err != nil {
		return err
	}
	defer conn.Close()
	_, err = conn.Write([]byte("READY=1\n"))
	return err
}
