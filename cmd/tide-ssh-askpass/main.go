// Command tide-ssh-askpass is tide's OpenSSH SSH_ASKPASS helper and keyring
// tool (SPEC.md §5.7).
//
//	tide-ssh-askpass [PROMPT]          OpenSSH askpass mode
//	tide-ssh-askpass --save [KEY...]   add key(s) to ssh-agent and remember passphrase(s) in the login keyring
//	tide-ssh-askpass --forget [KEY...] remove saved passphrase(s) from the login keyring
//	tide-ssh-askpass --list            list key paths saved in the unlocked login keyring
//
// Silent keyring lookup (via Secret Service, using GNOME Keyring's
// `unique=ssh-store:<abs-path>` schema) is restricted to tide-ssh-agent's
// controlled preload path (TIDE_SSH_ASKPASS_NONINTERACTIVE=1 with matching
// TIDE_SSH_ASKPASS_KEY) so untrusted SSH prompts never receive saved secrets.
// Interactive prompts go to tide's Quickshell prompt (`qs -c tide ipc call
// sshprompt ask ...`), answering over a mode-0600 FIFO in $XDG_RUNTIME_DIR.
// Passphrases are never logged and never placed in process arguments.
package main

import (
	"bufio"
	"context"
	"crypto/rand"
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"os"
	"os/exec"
	"os/signal"
	"path/filepath"
	"strconv"
	"strings"
	"syscall"
	"time"

	"github.com/godbus/dbus/v5"
	"github.com/mikelward/tide/internal/sshkeyring"
)

const defaultTimeout = 300 * time.Second

type envConfig struct {
	connectSession func() (*dbus.Conn, error)
	qsBin          string
	sshAddBin      string
	selfBin        string
	runtimeDir     string
	homeDir        string
	stateDir       string
	procDir        string
	timeout        time.Duration
	getenv         func(string) string
	stdinIsTTY     func() bool
	readTTYPass    func(prompt string, out io.Writer) (string, error)
	parentPID      func() int
	now            func() time.Time
}

func defaultConfig() envConfig {
	self, err := os.Executable()
	if err != nil {
		self = os.Args[0]
	}
	qs := os.Getenv("TIDE_QS_COMMAND")
	if qs == "" {
		qs = "qs"
	}
	sshAdd := os.Getenv("TIDE_SSH_ADD_COMMAND")
	if sshAdd == "" {
		sshAdd = "ssh-add"
	}
	timeout := defaultTimeout
	if raw := os.Getenv("TIDE_SSH_ASKPASS_TIMEOUT"); raw != "" {
		if secs, err := strconv.Atoi(raw); err == nil && secs > 0 {
			timeout = time.Duration(secs) * time.Second
		}
	}
	homeDir := os.Getenv("HOME")
	stateDir := os.Getenv("XDG_STATE_HOME")
	if stateDir == "" && homeDir != "" {
		stateDir = filepath.Join(homeDir, ".local", "state")
	}
	return envConfig{
		connectSession: func() (*dbus.Conn, error) { return dbus.ConnectSessionBus() },
		qsBin:          qs,
		sshAddBin:      sshAdd,
		selfBin:        self,
		runtimeDir:     os.Getenv("XDG_RUNTIME_DIR"),
		homeDir:        homeDir,
		stateDir:       stateDir,
		procDir:        "/proc",
		timeout:        timeout,
		getenv:         os.Getenv,
		stdinIsTTY:     func() bool { return isTerminal(os.Stdin) },
		readTTYPass:    readTTYPassphrase,
		parentPID:      os.Getppid,
		now:            time.Now,
	}
}

func isTerminal(f *os.File) bool {
	if f == nil {
		return false
	}
	fi, err := f.Stat()
	if err != nil || fi.Mode()&os.ModeCharDevice == 0 {
		return false
	}
	if nullFi, err := os.Stat(os.DevNull); err == nil && os.SameFile(fi, nullFi) {
		return false
	}
	tty, err := os.OpenFile("/dev/tty", os.O_RDWR, 0)
	if err != nil {
		return false
	}
	_ = tty.Close()
	return true
}

func main() {
	os.Exit(run(os.Args[1:], os.Stdout, os.Stderr, defaultConfig()))
}

func run(args []string, stdout, stderr io.Writer, cfg envConfig) int {
	logger := newAskpassLogger(cfg, stderr)
	if len(args) > 0 {
		switch args[0] {
		case "-h", "--help":
			printUsage(stdout)
			return 0
		case "--list":
			logger.log("start", logField{"mode", "list"})
			if len(args) != 1 {
				fmt.Fprintln(stderr, "tide-ssh-askpass: --list takes no arguments")
				logger.log("end", logField{"mode", "list"}, logField{"exit", "2"}, logField{"outcome", "error"})
				return 2
			}
			code := runList(stdout, stderr, cfg)
			logger.log("end", logField{"mode", "list"}, logField{"exit", strconv.Itoa(code)})
			return code
		case "--forget":
			logger.log("start", logField{"mode", "forget"})
			code := runForget(args[1:], stdout, stderr, cfg)
			logger.log("end", logField{"mode", "forget"}, logField{"exit", strconv.Itoa(code)})
			return code
		case "--save":
			logger.log("start", logField{"mode", "save"})
			code := runSave(args[1:], stdout, stderr, cfg)
			logger.log("end", logField{"mode", "save"}, logField{"exit", strconv.Itoa(code)})
			return code
		}
	}
	prompt := strings.Join(args, " ")
	if strings.TrimSpace(prompt) == "" {
		prompt = "Enter passphrase:"
	}
	return runAskpass(prompt, stdout, stderr, cfg, logger)
}

func printUsage(w io.Writer) {
	fmt.Fprintln(w, "usage: tide-ssh-askpass [PROMPT]")
	fmt.Fprintln(w, "       tide-ssh-askpass --save [KEY...]")
	fmt.Fprintln(w, "       tide-ssh-askpass --forget [KEY...]")
	fmt.Fprintln(w, "       tide-ssh-askpass --list")
}

func openKeyring(cfg envConfig) (sshkeyring.Client, func(), error) {
	conn, err := cfg.connectSession()
	if err != nil {
		return nil, func() {}, fmt.Errorf("couldn't connect to the session bus: %w", err)
	}
	return sshkeyring.NewSecretService(conn), func() { _ = conn.Close() }, nil
}

func runList(stdout, stderr io.Writer, cfg envConfig) int {
	kr, closeKR, err := openKeyring(cfg)
	if err != nil {
		fmt.Fprintf(stderr, "tide-ssh-askpass: %v\n", err)
		return 1
	}
	defer closeKR()
	paths, locked, err := kr.SavedKeys()
	if err != nil {
		fmt.Fprintf(stderr, "tide-ssh-askpass: %v\n", err)
		return 1
	}
	if locked {
		fmt.Fprintln(stderr, "tide-ssh-askpass: the login keyring is locked")
		return 1
	}
	for _, p := range paths {
		fmt.Fprintln(stdout, p)
	}
	return 0
}

func defaultKeyPaths(home string) []string {
	if home == "" {
		return nil
	}
	candidates := []string{
		"id_ed25519",
		"id_mldsa44_ed25519",
		"id_ecdsa",
		"id_rsa",
	}
	var found []string
	for _, name := range candidates {
		p := filepath.Join(home, ".ssh", name)
		fi, err := os.Stat(p)
		if err == nil && fi.Mode().IsRegular() {
			found = append(found, p)
		}
	}
	return found
}

func runForget(keys []string, stdout, stderr io.Writer, cfg envConfig) int {
	if len(keys) == 0 {
		keys = defaultKeyPaths(cfg.homeDir)
		if len(keys) == 0 {
			fmt.Fprintln(stderr, "tide-ssh-askpass: no key given and no default SSH key found in ~/.ssh")
			return 1
		}
	}
	kr, closeKR, err := openKeyring(cfg)
	if err != nil {
		fmt.Fprintf(stderr, "tide-ssh-askpass: %v\n", err)
		return 1
	}
	defer closeKR()
	code := 0
	for _, raw := range keys {
		p := sshkeyring.CleanKeyPath(raw)
		n, err := kr.Remove(p)
		if err != nil {
			fmt.Fprintf(stderr, "tide-ssh-askpass: couldn't forget %s: %v\n", p, err)
			code = 1
			continue
		}
		if n == 0 {
			fmt.Fprintf(stderr, "tide-ssh-askpass: no saved passphrase for %s\n", p)
		} else {
			fmt.Fprintf(stdout, "Forgot passphrase for %s\n", p)
		}
	}
	return code
}

func runSave(keys []string, stdout, stderr io.Writer, cfg envConfig) int {
	sock := cfg.getenv("SSH_AUTH_SOCK")
	if sock == "" {
		fmt.Fprintln(stderr, "tide-ssh-askpass: SSH_AUTH_SOCK isn't set; is tide-ssh-agent.service running?")
		return 1
	}
	if fi, err := os.Stat(sock); err != nil || fi.Mode()&os.ModeSocket == 0 {
		fmt.Fprintf(stderr, "tide-ssh-askpass: SSH_AUTH_SOCK (%s) isn't a live socket\n", sock)
		return 1
	}
	if len(keys) == 0 {
		keys = defaultKeyPaths(cfg.homeDir)
		if len(keys) == 0 {
			fmt.Fprintln(stderr, "tide-ssh-askpass: no key given and no default SSH key found in ~/.ssh")
			return 1
		}
	}
	kr, closeKR, err := openKeyring(cfg)
	if err != nil {
		fmt.Fprintf(stderr, "tide-ssh-askpass: %v\n", err)
		return 1
	}
	defer closeKR()
	unlocked, err := kr.Unlocked()
	if err != nil {
		fmt.Fprintf(stderr, "tide-ssh-askpass: %v\n", err)
		return 1
	}
	if !unlocked {
		fmt.Fprintln(stderr, "tide-ssh-askpass: the login keyring is locked; unlock it first before saving SSH passphrases")
		return 1
	}

	capDir := cfg.runtimeDir
	if capDir == "" {
		fmt.Fprintln(stderr, "tide-ssh-askpass: XDG_RUNTIME_DIR isn't set")
		return 1
	}
	useTTY := cfg.stdinIsTTY() && cfg.getenv("TIDE_SSH_ASKPASS_GUI") != "1"

	code := 0
	for _, raw := range keys {
		keyPath := sshkeyring.CleanKeyPath(raw)
		fi, err := os.Stat(keyPath)
		if err != nil || !fi.Mode().IsRegular() {
			fmt.Fprintf(stderr, "tide-ssh-askpass: %s: not a readable key file\n", keyPath)
			code = 1
			continue
		}
		if err := saveOneKey(keyPath, capDir, useTTY, kr, stdout, stderr, cfg); err != nil {
			fmt.Fprintf(stderr, "tide-ssh-askpass: %s: %v\n", keyPath, err)
			code = 1
		}
	}
	return code
}

func saveOneKey(keyPath, capDir string, useTTY bool, kr sshkeyring.Client, stdout, stderr io.Writer, cfg envConfig) error {
	// Capture file lives on tmpfs ($XDG_RUNTIME_DIR) with mode 0600, wiped and
	// removed unconditionally before returning.
	capFile, err := os.CreateTemp(capDir, "tide-ssh-askpass-cap.*")
	if err != nil {
		return fmt.Errorf("couldn't create temporary capture file: %w", err)
	}
	capPath := capFile.Name()
	_ = capFile.Close()
	defer wipeAndRemove(capPath)

	cmd := exec.Command(cfg.sshAddBin, keyPath)
	cmd.Stdin = nil
	cmd.Stdout = stdout
	cmd.Stderr = stderr
	env := filteredEnv(os.Environ(),
		"SSH_ASKPASS",
		"SSH_ASKPASS_REQUIRE",
		"TIDE_SSH_ASKPASS_CAPTURE",
		"TIDE_SSH_ASKPASS_KEY",
		"TIDE_SSH_ASKPASS_SKIP_KEYRING",
		"TIDE_SSH_ASKPASS_NONINTERACTIVE",
		"TIDE_SSH_ASKPASS_TTY",
	)
	env = append(env,
		"SSH_ASKPASS="+cfg.selfBin,
		"SSH_ASKPASS_REQUIRE=force",
		"TIDE_SSH_ASKPASS_CAPTURE="+capPath,
		"TIDE_SSH_ASKPASS_SKIP_KEYRING=1",
	)
	if useTTY {
		env = append(env, "TIDE_SSH_ASKPASS_TTY=1")
	}
	cmd.Env = env

	if err := cmd.Run(); err != nil {
		return fmt.Errorf("ssh-add failed: %w", err)
	}
	data, err := os.ReadFile(capPath)
	if err != nil {
		return fmt.Errorf("couldn't read captured passphrase: %w", err)
	}
	if len(data) == 0 {
		// Unencrypted key: ssh-add loaded it without asking for a passphrase.
		return nil
	}
	passphrase := strings.TrimSuffix(string(data), "\n")
	if err := kr.Save(keyPath, passphrase); err != nil {
		return err
	}
	fmt.Fprintf(stdout, "Saved passphrase for %s in the login keyring\n", keyPath)
	return nil
}

func wipeAndRemove(path string) {
	if f, err := os.OpenFile(path, os.O_WRONLY, 0); err == nil {
		if fi, err := f.Stat(); err == nil && fi.Size() > 0 {
			zeros := make([]byte, fi.Size())
			_, _ = f.WriteAt(zeros, 0)
		}
		_ = f.Close()
	}
	_ = os.Remove(path)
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

func getParentPID(cfg envConfig) int {
	if cfg.parentPID != nil {
		return cfg.parentPID()
	}
	return os.Getppid()
}

func askErrOutcome(err error) string {
	switch {
	case errors.Is(err, errInterrupted):
		return "interrupted"
	case errors.Is(err, errTimeout):
		return "timeout"
	default:
		return "error"
	}
}

func promptKindName(k sshkeyring.PromptKind) string {
	switch k {
	case sshkeyring.KindPassphrase:
		return "passphrase"
	case sshkeyring.KindPIN:
		return "pin"
	default:
		return "other"
	}
}

func runAskpass(prompt string, stdout, stderr io.Writer, cfg envConfig, logger *askpassLogger) int {
	askMode := cfg.getenv("SSH_ASKPASS_PROMPT")
	nonInteractive := cfg.getenv("TIDE_SSH_ASKPASS_NONINTERACTIVE") == "1"
	caller := inspectCaller(cfg.procDir, getParentPID(cfg), cfg.homeDir)

	modeName := "passphrase"
	kindName := ""
	var info sshkeyring.PromptInfo
	switch askMode {
	case "confirm":
		modeName = "confirm"
	case "none":
		modeName = "notice"
	default:
		info = sshkeyring.ParsePrompt(prompt)
		kindName = promptKindName(info.Kind)
	}

	keyForLog := ""
	if info.Kind == sshkeyring.KindPassphrase && info.KeyPath != "" {
		keyForLog = truncateMiddleRunes(sanitizeText(shortenHome(info.KeyPath, cfg.homeDir)), maxCommandRunes)
	}
	logger.log("start",
		logField{"mode", modeName},
		logField{"kind", kindName},
		logField{"key", keyForLog},
		logField{"caller", caller.Chain},
		logField{"cmd", caller.Command},
		logField{"cwd", caller.Directory},
		logField{"unit", caller.Unit},
	)
	finish := func(code int, outcome, errMsg string) int {
		logger.log("end",
			logField{"mode", modeName},
			logField{"exit", strconv.Itoa(code)},
			logField{"outcome", outcome},
			logField{"err", errMsg},
		)
		return code
	}

	switch askMode {
	case "confirm":
		if nonInteractive {
			msg := "confirmation prompt refused in non-interactive mode"
			fmt.Fprintf(stderr, "tide-ssh-askpass: %s\n", msg)
			return finish(1, "noninteractive", msg)
		}
		ans, err := askShell(shellRequest{
			Mode:      "confirm",
			Title:     "SSH confirmation",
			Message:   strings.TrimSpace(prompt),
			Caller:    caller.Chain,
			Command:   caller.Command,
			Directory: caller.Directory,
			Unit:      caller.Unit,
		}, stderr, cfg)
		if err != nil {
			fmt.Fprintf(stderr, "tide-ssh-askpass: %v\n", err)
			return finish(1, askErrOutcome(err), err.Error())
		}
		if !ans.OK {
			return finish(1, "denied", "")
		}
		return finish(0, "allowed", "")

	case "none":
		if nonInteractive {
			return finish(0, "noninteractive", "")
		}
		_, err := askShell(shellRequest{
			Mode:      "notice",
			Title:     "SSH security key",
			Message:   strings.TrimSpace(prompt),
			Caller:    caller.Chain,
			Command:   caller.Command,
			Directory: caller.Directory,
			Unit:      caller.Unit,
		}, stderr, cfg)
		if err != nil && !errors.Is(err, errInterrupted) {
			fmt.Fprintf(stderr, "tide-ssh-askpass: %v\n", err)
			return finish(1, askErrOutcome(err), err.Error())
		}
		if errors.Is(err, errInterrupted) {
			return finish(0, "interrupted", "")
		}
		return finish(0, "closed", "")
	}

	var kr sshkeyring.Client
	var closeKR func()
	krUnlocked := false
	cachedRejected := info.Retry
	// Silent keyring lookup is restricted strictly to tide-ssh-agent's
	// controlled preload path (TIDE_SSH_ASKPASS_NONINTERACTIVE=1 with an
	// explicit absolute TIDE_SSH_ASKPASS_KEY matching the prompt). Never
	// return a saved secret silently to an untrusted SSH prompt, because an
	// attacker-controlled server can send arbitrary keyboard-interactive
	// prompt text such as "Enter passphrase for ~/.ssh/id_ed25519:".
	preloadKey := cfg.getenv("TIDE_SSH_ASKPASS_KEY")
	allowSilentLookup := nonInteractive &&
		preloadKey != "" &&
		filepath.IsAbs(preloadKey) &&
		info.Kind == sshkeyring.KindPassphrase &&
		sshkeyring.CleanKeyPath(preloadKey) == info.KeyPath

	if info.Kind == sshkeyring.KindPassphrase {
		var err error
		kr, closeKR, err = openKeyring(cfg)
		if err != nil {
			fmt.Fprintf(stderr, "tide-ssh-askpass: keyring unavailable: %v\n", err)
		} else {
			defer closeKR()
			if allowSilentLookup {
				skipKeyring := info.Retry || cfg.getenv("TIDE_SSH_ASKPASS_SKIP_KEYRING") == "1"
				if !skipKeyring && alreadyTriedCache(cfg, info.KeyPath) {
					skipKeyring = true
					cachedRejected = true
				}
				if !skipKeyring {
					pass, found, locked, lerr := kr.Lookup(info.KeyPath)
					if lerr != nil {
						fmt.Fprintf(stderr, "tide-ssh-askpass: keyring lookup failed: %v\n", lerr)
					} else if found {
						if err := markTriedCache(cfg, info.KeyPath); err != nil {
							fmt.Fprintf(stderr, "tide-ssh-askpass: couldn't record cache attempt: %v\n", err)
						}
						fmt.Fprintln(stdout, pass)
						return finish(0, "keyring", "")
					} else if locked {
						fmt.Fprintln(stderr, "tide-ssh-askpass: saved passphrase is in the locked login keyring")
					}
				}
			}
			if u, uerr := kr.Unlocked(); uerr != nil {
				fmt.Fprintf(stderr, "tide-ssh-askpass: couldn't check keyring lock state: %v\n", uerr)
			} else {
				krUnlocked = u
			}
		}
	}

	if nonInteractive {
		var msg string
		if cachedRejected {
			msg = fmt.Sprintf("saved passphrase for %s was rejected", info.KeyPath)
		} else if allowSilentLookup {
			msg = fmt.Sprintf("no unlocked passphrase saved for %s", info.KeyPath)
		} else {
			msg = "prompt skipped in non-interactive mode"
		}
		fmt.Fprintf(stderr, "tide-ssh-askpass: %s\n", msg)
		return finish(1, "noninteractive", msg)
	}

	capturePath := cfg.getenv("TIDE_SSH_ASKPASS_CAPTURE")
	if cfg.getenv("TIDE_SSH_ASKPASS_TTY") == "1" {
		pass, err := cfg.readTTYPass(prompt, stderr)
		if err != nil {
			fmt.Fprintf(stderr, "tide-ssh-askpass: %v\n", err)
			return finish(1, "error", err.Error())
		}
		if capturePath != "" {
			if err := writeCapture(capturePath, pass); err != nil {
				fmt.Fprintf(stderr, "tide-ssh-askpass: %v\n", err)
				return finish(1, "error", err.Error())
			}
		}
		fmt.Fprintln(stdout, pass)
		return finish(0, "tty", "")
	}

	title := "SSH authentication"
	switch info.Kind {
	case sshkeyring.KindPassphrase:
		title = "SSH key passphrase"
	case sshkeyring.KindPIN:
		title = "SSH security key PIN"
	}
	keyFileExists := false
	if info.Kind == sshkeyring.KindPassphrase && info.KeyPath != "" {
		if fi, err := os.Stat(info.KeyPath); err == nil && fi.Mode().IsRegular() {
			keyFileExists = true
		}
	}
	canRemember := capturePath == "" && keyFileExists && kr != nil && krUnlocked
	ans, err := askShell(shellRequest{
		Mode:        "passphrase",
		Title:       title,
		Message:     strings.TrimSpace(prompt),
		CanRemember: canRemember,
		Caller:      caller.Chain,
		Command:     caller.Command,
		Directory:   caller.Directory,
		Unit:        caller.Unit,
	}, stderr, cfg)
	if err != nil {
		fmt.Fprintf(stderr, "tide-ssh-askpass: %v\n", err)
		return finish(1, askErrOutcome(err), err.Error())
	}
	if !ans.OK {
		return finish(1, "canceled", "")
	}
	if capturePath != "" {
		if err := writeCapture(capturePath, ans.Secret); err != nil {
			fmt.Fprintf(stderr, "tide-ssh-askpass: %v\n", err)
			return finish(1, "error", err.Error())
		}
	} else if ans.Remember && canRemember {
		if err := kr.Save(info.KeyPath, ans.Secret); err != nil {
			fmt.Fprintf(stderr, "tide-ssh-askpass: couldn't save passphrase in keyring: %v\n", err)
		}
	}
	fmt.Fprintln(stdout, ans.Secret)
	return finish(0, "answered", "")
}

// triedCacheDir holds empty marker files keyed by (parent PID, parent start
// time, key-path hash) so a calling ssh process that reuses the exact same
// prompt on retry (OpenSSH sshconnect2.c load_identity_file) falls through to
// the interactive prompt instead of looping on a stale keyring passphrase.
func triedCacheDir(cfg envConfig) string {
	if cfg.runtimeDir == "" {
		return ""
	}
	return filepath.Join(cfg.runtimeDir, "tide", "askpass-tried")
}

func procStartTicks(pid int) string {
	data, err := os.ReadFile(fmt.Sprintf("/proc/%d/stat", pid))
	if err != nil {
		return "0"
	}
	// Field 2 (comm) may contain spaces/parentheses; everything after the last
	// ')' starts at field 3 (state), so field 22 (starttime) is index 19.
	s := string(data)
	idx := strings.LastIndexByte(s, ')')
	if idx < 0 || idx+2 >= len(s) {
		return "0"
	}
	fields := strings.Fields(s[idx+2:])
	if len(fields) <= 19 {
		return "0"
	}
	return fields[19]
}

func triedCachePath(cfg envConfig, keyPath string) string {
	dir := triedCacheDir(cfg)
	if dir == "" || keyPath == "" {
		return ""
	}
	ppid := getParentPID(cfg)
	if ppid <= 1 {
		return ""
	}
	sum := sha256.Sum256([]byte(sshkeyring.CleanKeyPath(keyPath)))
	name := fmt.Sprintf("%d-%s-%s", ppid, procStartTicks(ppid), hex.EncodeToString(sum[:8]))
	return filepath.Join(dir, name)
}

func alreadyTriedCache(cfg envConfig, keyPath string) bool {
	p := triedCachePath(cfg, keyPath)
	if p == "" {
		return false
	}
	_, err := os.Stat(p)
	return err == nil
}

func markTriedCache(cfg envConfig, keyPath string) error {
	p := triedCachePath(cfg, keyPath)
	if p == "" {
		return nil
	}
	dir := filepath.Dir(p)
	if err := os.MkdirAll(dir, 0o700); err != nil {
		return err
	}
	pruneTriedCache(dir)
	return os.WriteFile(p, nil, 0o600)
}

// pruneTriedCache removes stale marker files whose calling process has exited
// or that are older than an hour so $XDG_RUNTIME_DIR doesn't accumulate them.
func pruneTriedCache(dir string) {
	entries, err := os.ReadDir(dir)
	if err != nil {
		return
	}
	cutoff := time.Now().Add(-time.Hour)
	for _, e := range entries {
		name := e.Name()
		parts := strings.SplitN(name, "-", 3)
		stale := false
		if len(parts) == 3 {
			if pid, err := strconv.Atoi(parts[0]); err == nil && pid > 1 {
				if err := syscall.Kill(pid, 0); errors.Is(err, syscall.ESRCH) {
					stale = true
				} else if ticks := procStartTicks(pid); ticks != "0" && parts[1] != "0" && ticks != parts[1] {
					stale = true
				}
			}
		}
		if !stale {
			if fi, err := e.Info(); err == nil && fi.ModTime().Before(cutoff) {
				stale = true
			}
		}
		if stale {
			_ = os.Remove(filepath.Join(dir, name))
		}
	}
}

func writeCapture(path, secret string) error {
	f, err := os.OpenFile(path, os.O_WRONLY|os.O_TRUNC, 0o600)
	if err != nil {
		return fmt.Errorf("couldn't open capture file: %w", err)
	}
	defer f.Close()
	if _, err := io.WriteString(f, secret+"\n"); err != nil {
		return fmt.Errorf("couldn't write capture file: %w", err)
	}
	return nil
}

type shellRequest struct {
	Reply       string `json:"reply"`
	Mode        string `json:"mode"`
	Title       string `json:"title"`
	Message     string `json:"message"`
	CanRemember bool   `json:"canRemember"`
	Caller      string `json:"caller,omitempty"`
	Command     string `json:"command,omitempty"`
	Directory   string `json:"directory,omitempty"`
	Unit        string `json:"unit,omitempty"`
}

type shellAnswer struct {
	OK       bool   `json:"ok"`
	Secret   string `json:"secret"`
	Remember bool   `json:"remember"`
}

var (
	errInterrupted = errors.New("interrupted")
	errTimeout     = errors.New("timeout")
)

func makeReplyFIFO(runtimeDir string) (string, error) {
	if runtimeDir == "" {
		return "", errors.New("XDG_RUNTIME_DIR isn't set, so tide's shell can't answer")
	}
	fi, err := os.Stat(runtimeDir)
	if err != nil || !fi.IsDir() {
		return "", fmt.Errorf("XDG_RUNTIME_DIR (%s) isn't a directory", runtimeDir)
	}
	var b [8]byte
	if _, err := rand.Read(b[:]); err != nil {
		return "", fmt.Errorf("couldn't name a reply pipe: %w", err)
	}
	path := filepath.Join(runtimeDir, "tide-ssh-askpass."+hex.EncodeToString(b[:]))
	if err := syscall.Mkfifo(path, 0o600); err != nil {
		return "", fmt.Errorf("couldn't make reply pipe %s: %w", path, err)
	}
	return path, nil
}

func askShell(req shellRequest, stderr io.Writer, cfg envConfig) (shellAnswer, error) {
	replyPath, err := makeReplyFIFO(cfg.runtimeDir)
	if err != nil {
		return shellAnswer{}, err
	}
	defer func() { _ = os.Remove(replyPath) }()
	req.Reply = replyPath

	payload, err := json.Marshal(req)
	if err != nil {
		return shellAnswer{}, fmt.Errorf("couldn't encode prompt request: %w", err)
	}

	cancelPrompt := func() {
		ctx, cancel := context.WithTimeout(context.Background(), 3*time.Second)
		defer cancel()
		out, err := exec.CommandContext(ctx, cfg.qsBin, "-c", "tide", "ipc", "call", "sshprompt", "cancel", replyPath).CombinedOutput()
		if err != nil {
			fmt.Fprintf(stderr, "tide-ssh-askpass: couldn't close prompt: %s\n", strings.TrimSpace(string(out)))
		}
	}

	// Open the FIFO in read-write mode in a goroutine or open O_RDONLY so the
	// shell's write unblocks immediately once submitted. Using O_RDONLY|O_NONBLOCK
	// avoided, instead a goroutine blocks on open(O_RDONLY) while we select on
	// timeout and signals.
	type readResult struct {
		line string
		err  error
	}
	ch := make(chan readResult, 1)
	go func() {
		f, err := os.Open(replyPath)
		if err != nil {
			ch <- readResult{err: err}
			return
		}
		defer f.Close()
		r := bufio.NewReader(f)
		line, err := r.ReadString('\n')
		if err != nil && !errors.Is(err, io.EOF) {
			ch <- readResult{err: err}
			return
		}
		ch <- readResult{line: strings.TrimRight(line, "\r\n")}
	}()

	unblock := func() {
		// Best-effort wake for the reader goroutine; ENXIO is expected if the
		// reader already exited before we got here.
		if wf, err := os.OpenFile(replyPath, os.O_WRONLY|syscall.O_NONBLOCK, 0); err == nil {
			_ = wf.Close()
		}
	}

	ctx, cancel := context.WithTimeout(context.Background(), 10*time.Second)
	out, err := exec.CommandContext(ctx, cfg.qsBin, "-c", "tide", "ipc", "call", "sshprompt", "ask", string(payload)).CombinedOutput()
	cancel()
	if err != nil {
		unblock()
		return shellAnswer{}, fmt.Errorf("tide's shell couldn't show the prompt: %s", strings.TrimSpace(string(out)))
	}
	if got := strings.TrimSpace(string(out)); got != "shown" {
		unblock()
		return shellAnswer{}, fmt.Errorf("tide's shell didn't show the prompt: %s", got)
	}

	sigCh := make(chan os.Signal, 1)
	signal.Notify(sigCh, syscall.SIGINT, syscall.SIGTERM, syscall.SIGHUP)
	defer signal.Stop(sigCh)

	timer := time.NewTimer(cfg.timeout)
	defer timer.Stop()

	select {
	case res := <-ch:
		if res.err != nil {
			return shellAnswer{}, fmt.Errorf("couldn't read prompt answer: %w", res.err)
		}
		if res.line == "" {
			return shellAnswer{OK: false}, nil
		}
		var ans shellAnswer
		if err := json.Unmarshal([]byte(res.line), &ans); err != nil {
			return shellAnswer{}, errors.New("prompt returned malformed answer")
		}
		return ans, nil
	case <-timer.C:
		cancelPrompt()
		unblock()
		return shellAnswer{}, fmt.Errorf("no answer from the prompt in %s: %w", cfg.timeout, errTimeout)
	case <-sigCh:
		cancelPrompt()
		unblock()
		return shellAnswer{}, errInterrupted
	}
}

// readTTYPassphrase reads a passphrase directly from /dev/tty with echo off.
func readTTYPassphrase(prompt string, out io.Writer) (string, error) {
	tty, err := os.OpenFile("/dev/tty", os.O_RDWR, 0)
	if err != nil {
		return "", fmt.Errorf("couldn't open /dev/tty: %w", err)
	}
	defer tty.Close()

	sttyOff := exec.Command("stty", "-echo")
	sttyOff.Stdin = tty
	if err := sttyOff.Run(); err != nil {
		return "", fmt.Errorf("couldn't disable terminal echo: %w", err)
	}
	restore := func() {
		sttyOn := exec.Command("stty", "echo")
		sttyOn.Stdin = tty
		_ = sttyOn.Run()
	}
	defer restore()

	sigCh := make(chan os.Signal, 1)
	signal.Notify(sigCh, syscall.SIGINT, syscall.SIGTERM, syscall.SIGHUP)
	defer signal.Stop(sigCh)
	go func() {
		if _, ok := <-sigCh; ok {
			restore()
			_, _ = io.WriteString(tty, "\n")
			os.Exit(130)
		}
	}()

	if !strings.HasSuffix(prompt, " ") {
		prompt += " "
	}
	_, _ = io.WriteString(tty, prompt)
	r := bufio.NewReader(tty)
	line, err := r.ReadString('\n')
	_, _ = io.WriteString(tty, "\n")
	if err != nil && !errors.Is(err, io.EOF) {
		return "", fmt.Errorf("couldn't read passphrase: %w", err)
	}
	return strings.TrimRight(line, "\r\n"), nil
}
