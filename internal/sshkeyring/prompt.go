package sshkeyring

import (
	"net"
	"os"
	"path/filepath"
	"strings"
	"time"
)

// PromptKind classifies an OpenSSH askpass prompt string.
type PromptKind int

const (
	// KindOther is an unrecognized prompt (e.g., remote host password).
	KindOther PromptKind = iota
	// KindPassphrase is an SSH private key file passphrase prompt.
	KindPassphrase
	// KindPIN is a FIDO/security-key or smartcard PIN prompt.
	KindPIN
)

// PromptInfo describes a parsed OpenSSH askpass prompt.
type PromptInfo struct {
	Kind    PromptKind
	KeyPath string
	Retry   bool
}

// ParsePrompt classifies OpenSSH's askpass prompt text.
//
// Recognized OpenSSH prompts (OpenSSH 8.x–10.x, ssh-add.c / sshconnect2.c):
//   - "Enter passphrase for <path>[ (will confirm each use)]: "
//   - "Enter passphrase for key '<path>': "
//   - "Bad passphrase, try again for <path>[ (will confirm each use)]: "
//   - "Enter PIN for ..." / "Enter passphrase for PKCS#11: "
func ParsePrompt(prompt string) PromptInfo {
	s := strings.TrimSpace(prompt)
	if strings.HasPrefix(s, "Enter PIN for ") || s == "Enter passphrase for PKCS#11:" {
		return PromptInfo{Kind: KindPIN}
	}
	if p, ok := trimPromptPath(s, "Enter passphrase for key '", "':"); ok {
		return PromptInfo{Kind: KindPassphrase, KeyPath: CleanKeyPath(p)}
	}
	if p, ok := trimPromptPath(s, "Enter passphrase for ", ":"); ok {
		p = strings.TrimSuffix(p, " (will confirm each use)")
		return PromptInfo{Kind: KindPassphrase, KeyPath: CleanKeyPath(p)}
	}
	if p, ok := trimPromptPath(s, "Bad passphrase, try again for ", ":"); ok {
		p = strings.TrimSuffix(p, " (will confirm each use)")
		return PromptInfo{Kind: KindPassphrase, KeyPath: CleanKeyPath(p), Retry: true}
	}
	return PromptInfo{Kind: KindOther}
}

func trimPromptPath(s, prefix, suffix string) (string, bool) {
	if !strings.HasPrefix(s, prefix) || !strings.HasSuffix(s, suffix) {
		return "", false
	}
	inner := strings.TrimSuffix(strings.TrimPrefix(s, prefix), suffix)
	if inner == "" {
		return "", false
	}
	return inner, true
}

// CleanKeyPath normalizes a private key path, expanding a leading "~/" using
// $HOME when set and resolving relative paths when possible.
func CleanKeyPath(p string) string {
	if strings.HasPrefix(p, "~/") {
		if home := os.Getenv("HOME"); home != "" {
			p = filepath.Join(home, p[2:])
		}
	}
	if !filepath.IsAbs(p) {
		if abs, err := filepath.Abs(p); err == nil {
			p = abs
		}
	}
	return filepath.Clean(p)
}

// DefaultKeyPaths returns the existing default SSH private key files under
// $HOME/.ssh, in OpenSSH's preference order.
func DefaultKeyPaths(home string) []string {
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

// SocketPath returns tide's SSH agent socket path under runtimeDir.
func SocketPath(runtimeDir string) string {
	return filepath.Join(runtimeDir, "tide", "ssh-agent.sock")
}

// IsLiveSocket reports whether path is a Unix domain socket that accepts
// connections (not a stale socket file left behind by a crashed agent).
func IsLiveSocket(path string) bool {
	if path == "" {
		return false
	}
	fi, err := os.Stat(path)
	if err != nil || fi.Mode()&os.ModeSocket == 0 {
		return false
	}
	conn, err := net.DialTimeout("unix", path, 200*time.Millisecond)
	if err != nil {
		return false
	}
	_ = conn.Close()
	return true
}

// ExistingExternalAgent reports whether envSock points to a live Unix socket
// other than tide's own agent socket. When true, tide stands aside so a
// pre-configured agent (for example on a managed work machine) stays in charge.
func ExistingExternalAgent(envSock, runtimeDir string) (string, bool) {
	if envSock == "" {
		return "", false
	}
	if runtimeDir != "" && filepath.Clean(envSock) == filepath.Clean(SocketPath(runtimeDir)) {
		return "", false
	}
	if !IsLiveSocket(envSock) {
		return "", false
	}
	return envSock, true
}

// IsDistroAskpass reports whether askpass names one of the standard distro or
// other-desktop SSH askpass helpers commonly exported system-wide by
// /etc/profile.d (such as /usr/bin/ksshaskpass or
// /usr/libexec/openssh/gnome-ssh-askpass). Tide replaces these with
// tide-ssh-askpass inside tide sessions while leaving custom user or corporate
// SSH_ASKPASS values (including anything under /usr/local, /opt, or $HOME)
// untouched.
func IsDistroAskpass(askpass string) bool {
	s := strings.TrimSpace(askpass)
	if s == "" {
		return false
	}
	var name string
	if strings.ContainsRune(s, '/') {
		clean := filepath.Clean(s)
		if strings.HasPrefix(clean, "/usr/local/") {
			return false
		}
		if !strings.HasPrefix(clean, "/usr/") && !strings.HasPrefix(clean, "/bin/") {
			return false
		}
		name = filepath.Base(clean)
	} else {
		name = s
	}
	switch name {
	case "ksshaskpass",
		"gnome-ssh-askpass",
		"gnome-ssh-askpass2",
		"gnome-ssh-askpass3",
		"lxqt-openssh-askpass",
		"x11-ssh-askpass",
		"ssh-askpass",
		"ssh-askpass-fullscreen",
		"seahorse-ssh-askpass":
		return true
	default:
		return false
	}
}
