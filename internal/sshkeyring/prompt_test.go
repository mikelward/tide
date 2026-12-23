package sshkeyring

import (
	"net"
	"os"
	"path/filepath"
	"testing"
)

func TestParsePrompt(t *testing.T) {
	cases := []struct {
		prompt string
		want   PromptInfo
	}{
		{
			prompt: "Enter passphrase for /home/user/.ssh/id_ed25519: ",
			want:   PromptInfo{Kind: KindPassphrase, KeyPath: "/home/user/.ssh/id_ed25519"},
		},
		{
			prompt: "Enter passphrase for key '/home/user/.ssh/id_mldsa44_ed25519': ",
			want:   PromptInfo{Kind: KindPassphrase, KeyPath: "/home/user/.ssh/id_mldsa44_ed25519"},
		},
		{
			prompt: "Bad passphrase, try again for /home/user/.ssh/id_ed25519: ",
			want:   PromptInfo{Kind: KindPassphrase, KeyPath: "/home/user/.ssh/id_ed25519", Retry: true},
		},
		{
			prompt: "Enter passphrase for /home/user/.ssh/my key/id_ed25519: ",
			want:   PromptInfo{Kind: KindPassphrase, KeyPath: "/home/user/.ssh/my key/id_ed25519"},
		},
		{
			prompt: "Enter passphrase for /home/user/.ssh/id_ed25519 (will confirm each use): ",
			want:   PromptInfo{Kind: KindPassphrase, KeyPath: "/home/user/.ssh/id_ed25519"},
		},
		{
			prompt: "Bad passphrase, try again for /home/user/.ssh/id_ed25519 (will confirm each use): ",
			want:   PromptInfo{Kind: KindPassphrase, KeyPath: "/home/user/.ssh/id_ed25519", Retry: true},
		},
		{
			prompt: "Enter passphrase for PKCS#11: ",
			want:   PromptInfo{Kind: KindPIN},
		},
		{
			prompt: "Enter PIN for ED25519-SK key /home/user/.ssh/id_ed25519_sk: ",
			want:   PromptInfo{Kind: KindPIN},
		},
		{
			prompt: "user@example.com's password: ",
			want:   PromptInfo{Kind: KindOther},
		},
		{
			prompt: "Allow use of key /home/user/.ssh/id_ed25519?",
			want:   PromptInfo{Kind: KindOther},
		},
	}
	for _, tc := range cases {
		got := ParsePrompt(tc.prompt)
		if got != tc.want {
			t.Errorf("ParsePrompt(%q) = %+v, want %+v", tc.prompt, got, tc.want)
		}
	}
}

func TestExistingExternalAgent(t *testing.T) {
	runDir := t.TempDir()
	tideSock := SocketPath(runDir)
	if err := os.MkdirAll(filepath.Dir(tideSock), 0o700); err != nil {
		t.Fatal(err)
	}
	lTide, err := net.Listen("unix", tideSock)
	if err != nil {
		t.Fatal(err)
	}
	defer lTide.Close()

	extSock := filepath.Join(t.TempDir(), "corp.sock")
	lExt, err := net.Listen("unix", extSock)
	if err != nil {
		t.Fatal(err)
	}
	defer lExt.Close()

	staleSock := filepath.Join(t.TempDir(), "stale.sock")
	lStale, err := net.ListenUnix("unix", &net.UnixAddr{Name: staleSock, Net: "unix"})
	if err != nil {
		t.Fatal(err)
	}
	lStale.SetUnlinkOnClose(false)
	_ = lStale.Close()
	if fi, err := os.Stat(staleSock); err != nil || fi.Mode()&os.ModeSocket == 0 {
		t.Fatalf("expected stale socket file to remain on disk: %v", err)
	}

	regFile := filepath.Join(t.TempDir(), "not-a-sock")
	if err := os.WriteFile(regFile, nil, 0o600); err != nil {
		t.Fatal(err)
	}

	if _, ok := ExistingExternalAgent("", runDir); ok {
		t.Error("empty SSH_AUTH_SOCK should not count as external agent")
	}
	if _, ok := ExistingExternalAgent(tideSock, runDir); ok {
		t.Error("tide's own socket should not count as external agent")
	}
	if _, ok := ExistingExternalAgent(filepath.Join(runDir, "missing.sock"), runDir); ok {
		t.Error("missing socket path should not count as external agent")
	}
	if _, ok := ExistingExternalAgent(staleSock, runDir); ok {
		t.Error("stale disconnected socket file should not count as external agent")
	}
	if IsLiveSocket(staleSock) {
		t.Error("IsLiveSocket should return false for a stale disconnected socket")
	}
	if !IsLiveSocket(extSock) {
		t.Error("IsLiveSocket should return true for a listening socket")
	}
	if _, ok := ExistingExternalAgent(regFile, runDir); ok {
		t.Error("regular file should not count as external agent")
	}
	got, ok := ExistingExternalAgent(extSock, runDir)
	if !ok || got != extSock {
		t.Errorf("ExistingExternalAgent(live external) = (%q, %v), want (%q, true)", got, ok, extSock)
	}
}

func TestIsDistroAskpass(t *testing.T) {
	distro := []string{
		"/usr/bin/ksshaskpass",
		"/usr/libexec/openssh/gnome-ssh-askpass",
		"/usr/lib/ssh/gnome-ssh-askpass",
		"/usr/lib/openssh/gnome-ssh-askpass2",
		"/usr/lib/openssh/gnome-ssh-askpass3",
		"/usr/bin/lxqt-openssh-askpass",
		"/usr/lib/ssh/x11-ssh-askpass",
		"/usr/bin/ssh-askpass",
		"/bin/ssh-askpass",
		"/usr/lib/seahorse/seahorse-ssh-askpass",
		"ksshaskpass",
		"gnome-ssh-askpass",
		"ssh-askpass",
	}
	for _, p := range distro {
		if !IsDistroAskpass(p) {
			t.Errorf("IsDistroAskpass(%q) = false, want true", p)
		}
	}

	custom := []string{
		"",
		"tide-ssh-askpass",
		"/usr/local/bin/tide-ssh-askpass",
		"/usr/local/bin/ksshaskpass",
		"/usr/bin/custom-askpass",
		"/opt/corp/bin/ssh-askpass",
		"/home/user/bin/ksshaskpass",
		"/usr/bin/../local/bin/ksshaskpass",
		"my-askpass",
	}
	for _, p := range custom {
		if IsDistroAskpass(p) {
			t.Errorf("IsDistroAskpass(%q) = true, want false", p)
		}
	}
}

func TestDefaultKeyPaths(t *testing.T) {
	if got := DefaultKeyPaths(""); len(got) != 0 {
		t.Errorf("DefaultKeyPaths(\"\") = %v, want empty", got)
	}
	home := t.TempDir()
	if got := DefaultKeyPaths(home); len(got) != 0 {
		t.Errorf("DefaultKeyPaths(empty home) = %v, want empty", got)
	}
	sshDir := filepath.Join(home, ".ssh")
	if err := os.MkdirAll(sshDir, 0o700); err != nil {
		t.Fatal(err)
	}
	rsaPath := filepath.Join(sshDir, "id_rsa")
	edPath := filepath.Join(sshDir, "id_ed25519")
	otherPath := filepath.Join(sshDir, "id_custom")
	dirPath := filepath.Join(sshDir, "id_ecdsa")
	for _, p := range []string{rsaPath, edPath, otherPath} {
		if err := os.WriteFile(p, []byte("key"), 0o600); err != nil {
			t.Fatal(err)
		}
	}
	if err := os.Mkdir(dirPath, 0o700); err != nil {
		t.Fatal(err)
	}
	got := DefaultKeyPaths(home)
	if len(got) != 2 || got[0] != edPath || got[1] != rsaPath {
		t.Fatalf("DefaultKeyPaths = %v, want [%s %s]", got, edPath, rsaPath)
	}
}
