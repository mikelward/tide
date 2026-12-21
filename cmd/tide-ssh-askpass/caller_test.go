package main

import (
	"bytes"
	"fmt"
	"os"
	"path/filepath"
	"strconv"
	"strings"
	"testing"
	"time"
)

type fakeProc struct {
	pid    int
	ppid   int
	comm   string
	argv   []string
	cwd    string
	cgroup string
}

func writeFakeProc(t *testing.T, procs []fakeProc) string {
	t.Helper()
	root := t.TempDir()
	for _, p := range procs {
		dir := filepath.Join(root, strconv.Itoa(p.pid))
		if err := os.MkdirAll(dir, 0o755); err != nil {
			t.Fatal(err)
		}
		stat := fmt.Sprintf("%d (%s) S %d 1 1 0 -1 0 0 0 0 0 0 0 0 0 20 0 1 0 12345 0 0\n", p.pid, p.comm, p.ppid)
		if err := os.WriteFile(filepath.Join(dir, "stat"), []byte(stat), 0o644); err != nil {
			t.Fatal(err)
		}
		if len(p.argv) > 0 {
			raw := strings.Join(p.argv, "\x00") + "\x00"
			if err := os.WriteFile(filepath.Join(dir, "cmdline"), []byte(raw), 0o644); err != nil {
				t.Fatal(err)
			}
		}
		if p.cwd != "" {
			if err := os.Symlink(p.cwd, filepath.Join(dir, "cwd")); err != nil {
				t.Fatal(err)
			}
		}
		if p.cgroup != "" {
			if err := os.WriteFile(filepath.Join(dir, "cgroup"), []byte(p.cgroup), 0o644); err != nil {
				t.Fatal(err)
			}
		}
	}
	return root
}

func TestInspectCallerChainCommandCwdUnit(t *testing.T) {
	home := "/home/user"
	procDir := writeFakeProc(t, []fakeProc{
		{
			pid:  100,
			ppid: 1,
			comm: "systemd",
			argv: []string{"/usr/lib/systemd/systemd", "--user"},
		},
		{
			pid:  200,
			ppid: 100,
			comm: "claude",
			argv: []string{"/usr/local/bin/claude"},
		},
		{
			pid:  300,
			ppid: 200,
			comm: "git",
			argv: []string{"git", "-C", "/home/user/src/repo", "-c", "color.ui=false", "fetch", "--quiet"},
		},
		{
			pid:    400,
			ppid:   300,
			comm:   "ssh",
			argv:   []string{"/usr/bin/ssh", "-o", "SendEnv=GIT_PROTOCOL", "git@github.com", "git-upload-pack", "'example/repo.git'"},
			cwd:    "/home/user/src/repo",
			cgroup: "0::/user.slice/user-1000.slice/user@1000.service/app.slice/app-claude-200.scope\n",
		},
	})

	got := inspectCaller(procDir, 400, home)
	if got.Chain != "claude → git fetch → ssh" {
		t.Errorf("Chain = %q, want %q", got.Chain, "claude → git fetch → ssh")
	}
	wantCmd := "ssh git@github.com git-upload-pack 'example/repo.git'"
	if got.Command != wantCmd {
		t.Errorf("Command = %q, want %q", got.Command, wantCmd)
	}
	if got.Directory != "~/src/repo" {
		t.Errorf("Directory = %q, want %q", got.Directory, "~/src/repo")
	}
	if got.Unit != "app-claude-200.scope" {
		t.Errorf("Unit = %q, want %q", got.Unit, "app-claude-200.scope")
	}
}

func TestFormatCommandAllowlistOmitsSecrets(t *testing.T) {
	home := "/home/user"
	cases := []struct {
		name string
		argv []string
		comm string
		want string
	}{
		{
			name: "ssh arbitrary remote command with secret omitted",
			argv: []string{"/usr/bin/ssh", "deploy@example.com", "TOKEN=supersecret", "./deploy.sh"},
			comm: "ssh",
			want: "ssh deploy@example.com",
		},
		{
			name: "ssh flags port user identity and remote command",
			argv: []string{"ssh", "-vp", "2222", "-l", "alice", "-i", "/home/user/.ssh/work", "host.example.com", "PASS=123 env"},
			comm: "ssh",
			want: "ssh -p 2222 -i ~/.ssh/work alice@host.example.com",
		},
		{
			name: "ssh combined git transport command kept",
			argv: []string{"ssh", "git@github.com", "git-receive-pack 'org/repo.git'"},
			comm: "ssh",
			want: "ssh git@github.com git-receive-pack 'org/repo.git'",
		},
		{
			name: "ssh git transport with shell metacharacters dropped",
			argv: []string{"ssh", "git@github.com", "git-upload-pack 'org/repo.git';TOKEN=secret"},
			comm: "ssh",
			want: "ssh git@github.com",
		},
		{
			name: "git config secrets omitted",
			argv: []string{"git", "-C", "/home/user/repo", "-c", "http.extraHeader=Authorization: Bearer secret", "fetch", "origin"},
			comm: "git",
			want: "git fetch",
		},
		{
			name: "git-remote-https redacts full url userinfo including token username",
			argv: []string{"git-remote-https", "origin", "https://ghp_token123:x-oauth-basic@github.com/org/repo.git?token=abc"},
			comm: "git-remote-https",
			want: "git-remote-https origin https://***@github.com/org/repo.git",
		},
		{
			name: "git-remote-https direct url arg redacts both args without duplicating",
			argv: []string{"git-remote-https", "https://ghp_token123:x-oauth-basic@github.com/org/repo.git", "https://ghp_token123:x-oauth-basic@github.com/org/repo.git"},
			comm: "git-remote-https",
			want: "git-remote-https https://***@github.com/org/repo.git",
		},
		{
			name: "ssh-add keeps key paths only",
			argv: []string{"ssh-add", "-t", "3600", "/home/user/.ssh/id_ed25519"},
			comm: "ssh-add",
			want: "ssh-add ~/.ssh/id_ed25519",
		},
		{
			name: "unknown program omits arbitrary args",
			argv: []string{"/usr/local/bin/custom-tool", "--token=hunter2", "push"},
			comm: "custom-tool",
			want: "custom-tool",
		},
	}
	for _, tc := range cases {
		t.Run(tc.name, func(t *testing.T) {
			got := formatCommand(tc.argv, tc.comm, home)
			if got != tc.want {
				t.Errorf("formatCommand(%q) = %q, want %q", tc.argv, got, tc.want)
			}
			for _, secret := range []string{"supersecret", "PASS=123", "TOKEN=secret", "Bearer secret", "ghp_token123", "x-oauth-basic", "token=abc", "hunter2"} {
				if strings.Contains(got, secret) {
					t.Errorf("formatCommand leaked %q in %q", secret, got)
				}
			}
		})
	}
}

func TestInspectCallerEdgeCases(t *testing.T) {
	// Comm containing spaces and parentheses, generic cgroup ignored, login shell dash stripped.
	procDir := writeFakeProc(t, []fakeProc{
		{
			pid:  10,
			ppid: 1,
			comm: "zsh",
			argv: []string{"-zsh"},
		},
		{
			pid:    20,
			ppid:   10,
			comm:   "my (weird) helper",
			argv:   nil, // falls back to comm
			cwd:    "/home/user",
			cgroup: "0::/user.slice/user-1000.slice/session-2.scope\n",
		},
	})
	got := inspectCaller(procDir, 20, "/home/user")
	if got.Chain != "zsh → my (weird) helper" {
		t.Errorf("Chain = %q, want %q", got.Chain, "zsh → my (weird) helper")
	}
	if got.Directory != "~" {
		t.Errorf("Directory = %q, want ~", got.Directory)
	}
	if got.Unit != "" {
		t.Errorf("Unit = %q, want empty for generic session scope", got.Unit)
	}

	// Cycle in ppid terminates cleanly.
	cycleDir := writeFakeProc(t, []fakeProc{
		{pid: 50, ppid: 51, comm: "a", argv: []string{"a"}},
		{pid: 51, ppid: 50, comm: "b", argv: []string{"b"}},
	})
	cycleGot := inspectCaller(cycleDir, 50, "")
	if cycleGot.Chain != "b → a" {
		t.Errorf("cycle Chain = %q, want %q", cycleGot.Chain, "b → a")
	}

	// Deeply nested cwd is bounded and keeps both the ~/ prefix and leaf repo name.
	deepPath := "/home/user/" + strings.Repeat("nested-dir/", 30) + "leaf-repo"
	deepDir := writeFakeProc(t, []fakeProc{
		{pid: 60, ppid: 1, comm: "ssh", argv: []string{"ssh", "git@github.com"}, cwd: deepPath},
	})
	deepGot := inspectCaller(deepDir, 60, "/home/user")
	if len([]rune(deepGot.Directory)) > maxCommandRunes {
		t.Errorf("deep Directory len = %d, want <= %d", len([]rune(deepGot.Directory)), maxCommandRunes)
	}
	if !strings.HasPrefix(deepGot.Directory, "~/") || !strings.HasSuffix(deepGot.Directory, "/leaf-repo") || !strings.Contains(deepGot.Directory, "…") {
		t.Errorf("deep Directory = %q, want ~/...….../leaf-repo", deepGot.Directory)
	}

	// Missing procDir returns zero value.
	if empty := inspectCaller("", 400, ""); empty != (callerInfo{}) {
		t.Errorf("empty procDir returned %+v", empty)
	}
}

func TestRedactURLSecret(t *testing.T) {
	cases := []struct {
		in   string
		want string
	}{
		{"https://alice:s3cr3t@github.com/org/repo.git", "https://***@github.com/org/repo.git"},
		{"https://ghp_token123:x-oauth-basic@github.com/org/repo.git", "https://***@github.com/org/repo.git"},
		{"https://ghp_token123@github.com/org/repo.git", "https://***@github.com/org/repo.git"},
		{"https://github.com/org/repo.git?access_token=secret", "https://github.com/org/repo.git"},
		{"ssh://git@github.com/org/repo.git", "ssh://git@github.com/org/repo.git"},
		{"git@github.com", "git@github.com"},
		{"https://github.com/org/repo.git", "https://github.com/org/repo.git"},
	}
	for _, tc := range cases {
		if got := redactURLSecret(tc.in); got != tc.want {
			t.Errorf("redactURLSecret(%q) = %q, want %q", tc.in, got, tc.want)
		}
	}
}

func TestParseCgroupUnit(t *testing.T) {
	cases := []struct {
		in   string
		want string
	}{
		{"0::/user.slice/user-1000.slice/user@1000.service/app.slice/tide-ssh-agent.service\n", "tide-ssh-agent.service"},
		{"0::/user.slice/user-1000.slice/user@1000.service/app.slice/app-code-123.scope\n", "app-code-123.scope"},
		{"0::/user.slice/user-1000.slice/user@1000.service\n", ""},
		{"0::/user.slice/user-1000.slice/session-4.scope\n", ""},
		{"0::/init.scope\n", ""},
		{"0::/user.slice/user-1000.slice/user@1000.service/background.slice\n", ""},
	}
	for _, tc := range cases {
		if got := parseCgroupUnit(tc.in); got != tc.want {
			t.Errorf("parseCgroupUnit(%q) = %q, want %q", tc.in, got, tc.want)
		}
	}
}

func TestAskpassForwardsCallerAndLogsWithoutSecret(t *testing.T) {
	addr, _ := startFakeKeyring(t)
	home := t.TempDir()
	procDir := writeFakeProc(t, []fakeProc{
		{
			pid:  200,
			ppid: 1,
			comm: "git",
			argv: []string{"git", "fetch"},
		},
		{
			pid:    201,
			ppid:   200,
			comm:   "ssh",
			argv:   []string{"ssh", "git@github.com", "git-upload-pack", "'org/repo.git'"},
			cwd:    filepath.Join(home, "src", "repo"),
			cgroup: "0::/user.slice/user-1000.slice/user@1000.service/app.slice/app-terminal-99.scope\n",
		},
	})

	qsLogPath := filepath.Join(t.TempDir(), "qs.log")
	stateDir := t.TempDir()
	fixedNow := func() time.Time { return time.Date(2026, 12, 21, 12, 0, 0, 0, time.UTC) }

	cfg := testConfig(t, addr, writeFakeQS(t, `{"ok":true,"secret":"super-secret-passphrase"}`, qsLogPath), nil)
	cfg.homeDir = home
	cfg.procDir = procDir
	cfg.stateDir = stateDir
	cfg.parentPID = func() int { return 201 }
	cfg.now = fixedNow

	var stdout, stderr bytes.Buffer
	code := run([]string{"git@github.com's password:"}, &stdout, &stderr, cfg)
	if code != 0 {
		t.Fatalf("code=%d stderr=%q", code, stderr.String())
	}
	if stdout.String() != "super-secret-passphrase\n" {
		t.Fatalf("stdout = %q", stdout.String())
	}

	qsData, err := os.ReadFile(qsLogPath)
	if err != nil {
		t.Fatalf("read qs.log: %v", err)
	}
	qsText := string(qsData)
	for _, want := range []string{
		`"caller":"git fetch → ssh"`,
		`"command":"ssh git@github.com git-upload-pack 'org/repo.git'"`,
		`"directory":"~/src/repo"`,
		`"unit":"app-terminal-99.scope"`,
	} {
		if !strings.Contains(qsText, want) {
			t.Errorf("qs request missing %s; got:\n%s", want, qsText)
		}
	}

	askpassLogPath := filepath.Join(stateDir, "tide", "ssh-askpass.log")
	fi, err := os.Stat(askpassLogPath)
	if err != nil {
		t.Fatalf("ssh-askpass.log missing: %v", err)
	}
	if perm := fi.Mode().Perm(); perm != 0o600 {
		t.Errorf("ssh-askpass.log perm = %o, want 0600", perm)
	}
	logBytes, err := os.ReadFile(askpassLogPath)
	if err != nil {
		t.Fatal(err)
	}
	logText := string(logBytes)
	for _, want := range []string{
		"2026-12-21T12:00:00Z",
		"event=start",
		`caller="git fetch → ssh"`,
		`cmd="ssh git@github.com git-upload-pack 'org/repo.git'"`,
		"cwd=~/src/repo",
		"unit=app-terminal-99.scope",
		"event=end",
		"exit=0",
		"outcome=answered",
	} {
		if !strings.Contains(logText, want) {
			t.Errorf("ssh-askpass.log missing %s; got:\n%s", want, logText)
		}
	}
	if strings.Contains(logText, "super-secret-passphrase") {
		t.Fatalf("ssh-askpass.log leaked passphrase:\n%s", logText)
	}

	// Token-bearing HTTPS prompt text (e.g. Git asking for a token username's
	// password) must never be written to the persistent log.
	stdout.Reset()
	stderr.Reset()
	cfgToken := testConfig(t, addr, writeFakeQS(t, `{"ok":false}`, qsLogPath), nil)
	cfgToken.homeDir = home
	cfgToken.procDir = procDir
	cfgToken.stateDir = stateDir
	cfgToken.parentPID = func() int { return 201 }
	cfgToken.now = fixedNow
	_ = run([]string{"Password for 'https://ghp_example_token@github.com':"}, &stdout, &stderr, cfgToken)
	logAfter, err := os.ReadFile(askpassLogPath)
	if err != nil {
		t.Fatal(err)
	}
	if strings.Contains(string(logAfter), "ghp_example_token") {
		t.Fatalf("ssh-askpass.log leaked prompt token:\n%s", logAfter)
	}
}

func TestAskpassLogRotationAndErrorReporting(t *testing.T) {
	stateDir := t.TempDir()
	logDir := filepath.Join(stateDir, "tide")
	if err := os.MkdirAll(logDir, 0o700); err != nil {
		t.Fatal(err)
	}
	logPath := filepath.Join(logDir, "ssh-askpass.log")
	if err := os.WriteFile(logPath, make([]byte, maxAskpassLogBytes), 0o600); err != nil {
		t.Fatal(err)
	}

	var stderr bytes.Buffer
	l := newAskpassLogger(envConfig{stateDir: stateDir}, &stderr)
	l.log("start", logField{"mode", "passphrase"})
	if stderr.Len() != 0 {
		t.Fatalf("unexpected stderr on rotation: %q", stderr.String())
	}
	if _, err := os.Stat(logPath + ".1"); err != nil {
		t.Fatalf("expected rotated log .1: %v", err)
	}
	cur, err := os.ReadFile(logPath)
	if err != nil || !strings.Contains(string(cur), "event=start") {
		t.Fatalf("new log after rotation = %q (err=%v)", string(cur), err)
	}

	// Unwritable path (file where directory is expected) reports error to stderr.
	blocker := filepath.Join(t.TempDir(), "not-a-dir")
	if err := os.WriteFile(blocker, []byte("x"), 0o600); err != nil {
		t.Fatal(err)
	}
	stderr.Reset()
	bad := newAskpassLogger(envConfig{stateDir: blocker}, &stderr)
	bad.log("start", logField{"mode", "passphrase"})
	if !strings.Contains(stderr.String(), "couldn't write log") {
		t.Fatalf("expected stderr error when log can't be written, got %q", stderr.String())
	}
}
