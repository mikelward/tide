package main

import (
	"bytes"
	"os"
	"path/filepath"
	"strconv"
	"strings"
)

const (
	maxCallerDepth  = 16
	maxCommandRunes = 160
)

// callerInfo identifies the process hierarchy that invoked tide-ssh-askpass.
type callerInfo struct {
	Chain     string
	Command   string
	Directory string
	Unit      string
}

type procEntry struct {
	pid  int
	comm string
	argv []string
}

// inspectCaller walks /proc from startPID upward to identify who triggered
// tide-ssh-askpass, along with the immediate caller's sanitized command line,
// working directory, and systemd unit/scope when available.
func inspectCaller(procDir string, startPID int, homeDir string) callerInfo {
	if procDir == "" || startPID <= 1 {
		return callerInfo{}
	}
	seen := make(map[int]bool, maxCallerDepth)
	var ancestors []procEntry
	pid := startPID
	for len(ancestors) < maxCallerDepth && pid > 1 && !seen[pid] {
		seen[pid] = true
		pidDir := filepath.Join(procDir, strconv.Itoa(pid))
		statData, err := os.ReadFile(filepath.Join(pidDir, "stat"))
		if err != nil {
			break
		}
		comm, ppid, ok := parseProcStat(string(statData))
		if !ok {
			break
		}
		argv := readProcCmdline(filepath.Join(pidDir, "cmdline"))
		if len(argv) == 0 && comm != "" {
			argv = []string{comm}
		}
		prog := cleanProgName(argv, comm)
		if len(ancestors) > 0 && isSessionRoot(prog, comm) {
			break
		}
		ancestors = append(ancestors, procEntry{pid: pid, comm: comm, argv: argv})
		if isSessionRoot(prog, comm) {
			break
		}
		pid = ppid
	}
	if len(ancestors) == 0 {
		return callerInfo{}
	}

	labels := make([]string, 0, len(ancestors))
	for i := len(ancestors) - 1; i >= 0; i-- {
		if lbl := shortProcLabel(ancestors[i].argv, ancestors[i].comm); lbl != "" {
			labels = append(labels, lbl)
		}
	}

	startDir := filepath.Join(procDir, strconv.Itoa(startPID))
	cwd := ""
	if target, err := os.Readlink(filepath.Join(startDir, "cwd")); err == nil {
		cwd = truncateMiddleRunes(sanitizeText(shortenHome(target, homeDir)), maxCommandRunes)
	}
	unit := ""
	if cg, err := os.ReadFile(filepath.Join(startDir, "cgroup")); err == nil {
		unit = truncateRunes(parseCgroupUnit(string(cg)), maxCommandRunes)
	}

	return callerInfo{
		Chain:     truncateRunes(strings.Join(labels, " → "), maxCommandRunes),
		Command:   formatCommand(ancestors[0].argv, ancestors[0].comm, homeDir),
		Directory: cwd,
		Unit:      unit,
	}
}

// parseProcStat extracts comm (field 2) and ppid (field 4) from /proc/<pid>/stat.
func parseProcStat(stat string) (comm string, ppid int, ok bool) {
	open := strings.IndexByte(stat, '(')
	close := strings.LastIndexByte(stat, ')')
	if open < 0 || close <= open || close+2 >= len(stat) {
		return "", 0, false
	}
	comm = stat[open+1 : close]
	fields := strings.Fields(stat[close+2:])
	// fields[0] is field 3 (state); fields[1] is field 4 (ppid).
	if len(fields) < 2 {
		return "", 0, false
	}
	p, err := strconv.Atoi(fields[1])
	if err != nil {
		return "", 0, false
	}
	return comm, p, true
}

func readProcCmdline(path string) []string {
	raw, err := os.ReadFile(path)
	if err != nil || len(raw) == 0 {
		return nil
	}
	parts := bytes.Split(raw, []byte{0})
	for len(parts) > 0 && len(parts[len(parts)-1]) == 0 {
		parts = parts[:len(parts)-1]
	}
	if len(parts) == 0 {
		return nil
	}
	out := make([]string, 0, len(parts))
	for _, p := range parts {
		out = append(out, string(p))
	}
	return out
}

func cleanProgName(argv []string, comm string) string {
	raw := comm
	if len(argv) > 0 && argv[0] != "" {
		raw = argv[0]
	}
	// Login shells prefix argv[0] with '-' (e.g. "-bash", "-zsh").
	raw = strings.TrimLeft(raw, "-")
	if raw == "" {
		raw = comm
	}
	base := filepath.Base(raw)
	if base == "." || base == "/" {
		base = comm
	}
	return sanitizeText(base)
}

func isSessionRoot(prog, comm string) bool {
	for _, name := range []string{prog, comm} {
		switch name {
		case "systemd", "init", "uwsm", "sshd", "login", "greetd", "sddm-helper", "gdm-session-worker":
			return true
		}
	}
	return false
}

func shortProcLabel(argv []string, comm string) string {
	prog := cleanProgName(argv, comm)
	if prog == "" {
		return ""
	}
	if sub := subcommandOf(prog, argv); sub != "" {
		return prog + " " + sub
	}
	return prog
}

func subcommandOf(prog string, argv []string) string {
	if len(argv) < 2 {
		return ""
	}
	switch prog {
	case "git":
		for i := 1; i < len(argv); i++ {
			a := argv[i]
			if a == "--" {
				return ""
			}
			switch a {
			case "-C", "-c", "--git-dir", "--work-tree", "--namespace", "--super-prefix", "--config-env", "--list-cmds":
				i++
				continue
			}
			if strings.HasPrefix(a, "-") {
				continue
			}
			return cleanSubcommand(a)
		}
	case "vcs", "gh", "jj", "hg", "cargo", "npm":
		for i := 1; i < len(argv); i++ {
			a := argv[i]
			if a == "--" {
				return ""
			}
			if strings.HasPrefix(a, "-") {
				continue
			}
			return cleanSubcommand(a)
		}
	}
	return ""
}

func cleanSubcommand(s string) string {
	s = sanitizeText(s)
	if s == "" || len(s) > 32 || strings.ContainsAny(s, "/\\ \t") {
		return ""
	}
	return s
}

// formatCommand produces an allowlisted, secret-free summary of the immediate
// caller's invocation so arbitrary remote commands or inline credentials (for
// example `ssh host TOKEN=secret ...` or `git -c http.extraHeader=...`) are
// never displayed or written to persistent logs.
func formatCommand(argv []string, comm, homeDir string) string {
	prog := cleanProgName(argv, comm)
	if prog == "" {
		return ""
	}
	var out string
	switch {
	case prog == "ssh":
		out = formatSSHCommand(argv, homeDir)
	case prog == "git":
		if sub := subcommandOf("git", argv); sub != "" {
			out = "git " + sub
		} else {
			out = "git"
		}
	case strings.HasPrefix(prog, "git-remote-"):
		out = formatGitRemoteCommand(prog, argv, homeDir)
	case prog == "ssh-add":
		out = formatSSHAddCommand(argv, homeDir)
	default:
		out = prog
	}
	return truncateRunes(out, maxCommandRunes)
}

func formatSSHCommand(argv []string, homeDir string) string {
	var port, user, identity, dest string
	var remoteArgs []string
	afterDoubleDash := false

	for i := 1; i < len(argv); i++ {
		a := argv[i]
		if dest != "" {
			remoteArgs = argv[i:]
			break
		}
		if !afterDoubleDash && a == "--" {
			afterDoubleDash = true
			continue
		}
		if !afterDoubleDash && strings.HasPrefix(a, "-") && len(a) > 1 {
			for j := 1; j < len(a); j++ {
				ch := a[j]
				if strings.IndexByte("BbcDEeFIiJLlmOoPpQRSWw", ch) >= 0 {
					var val string
					if j+1 < len(a) {
						val = a[j+1:]
					} else if i+1 < len(argv) {
						i++
						val = argv[i]
					}
					switch ch {
					case 'p':
						port = sanitizeText(val)
					case 'l':
						user = sanitizeText(val)
					case 'i':
						identity = sanitizeText(shortenHome(val, homeDir))
					}
					break
				}
			}
			continue
		}
		dest = sanitizeText(redactURLSecret(a))
	}

	parts := []string{"ssh"}
	if port != "" {
		parts = append(parts, "-p", port)
	}
	if identity != "" {
		parts = append(parts, "-i", identity)
	}
	if dest != "" {
		if user != "" && !strings.Contains(dest, "@") && !strings.Contains(dest, "://") {
			dest = user + "@" + dest
		}
		parts = append(parts, dest)
	}
	if gitOp := safeGitRemoteOp(remoteArgs); gitOp != "" {
		parts = append(parts, gitOp)
	}
	return strings.Join(parts, " ")
}

// safeGitRemoteOp preserves only plain two-token git transport commands
// (git-upload-pack / git-receive-pack / git-upload-archive <repo>) and omits
// any arbitrary remote command or shell expression.
func safeGitRemoteOp(remoteArgs []string) string {
	if len(remoteArgs) == 0 {
		return ""
	}
	var op, target string
	switch len(remoteArgs) {
	case 1:
		fields := strings.Fields(remoteArgs[0])
		if len(fields) != 2 {
			return ""
		}
		op, target = fields[0], fields[1]
	case 2:
		op, target = remoteArgs[0], remoteArgs[1]
	default:
		return ""
	}
	switch op {
	case "git-upload-pack", "git-receive-pack", "git-upload-archive":
	default:
		return ""
	}
	target = sanitizeText(redactURLSecret(target))
	if target == "" || strings.ContainsAny(target, ";|&`$()<>=") {
		return ""
	}
	return op + " " + target
}

func formatGitRemoteCommand(prog string, argv []string, homeDir string) string {
	parts := []string{prog}
	var first string
	if len(argv) >= 2 {
		if name := sanitizeText(shortenHome(redactURLSecret(argv[1]), homeDir)); name != "" && !strings.Contains(name, "=") {
			first = name
			parts = append(parts, name)
		}
	}
	if len(argv) >= 3 {
		if url := sanitizeText(shortenHome(redactURLSecret(argv[2]), homeDir)); url != "" && url != first {
			parts = append(parts, url)
		}
	}
	return strings.Join(parts, " ")
}

func formatSSHAddCommand(argv []string, homeDir string) string {
	parts := []string{"ssh-add"}
	afterDoubleDash := false
	for i := 1; i < len(argv); i++ {
		a := argv[i]
		if !afterDoubleDash && a == "--" {
			afterDoubleDash = true
			continue
		}
		if !afterDoubleDash && strings.HasPrefix(a, "-") && len(a) > 1 {
			// Skip value arguments for options that take one (-t, -h, -S, -e, -s).
			last := a[len(a)-1]
			if strings.IndexByte("thSes", last) >= 0 && len(a) == 2 && i+1 < len(argv) {
				i++
			}
			continue
		}
		if p := sanitizeText(shortenHome(a, homeDir)); p != "" {
			parts = append(parts, p)
		}
	}
	return strings.Join(parts, " ")
}

// redactURLSecret hides all URL userinfo (except plain "git@") and strips
// query/fragment parameters so tokens in either username, password, or query
// strings are never persisted, while preserving plain git@host destinations.
func redactURLSecret(arg string) string {
	schemeIdx := strings.Index(arg, "://")
	if schemeIdx <= 0 {
		return arg
	}
	restStart := schemeIdx + 3
	rest := arg[restStart:]
	if q := strings.IndexAny(rest, "?#"); q >= 0 {
		rest = rest[:q]
	}
	authEnd := strings.IndexByte(rest, '/')
	auth := rest
	if authEnd >= 0 {
		auth = rest[:authEnd]
	}
	at := strings.LastIndexByte(auth, '@')
	if at < 0 {
		return arg[:restStart] + rest
	}
	userinfo := auth[:at]
	if userinfo == "git" {
		return arg[:restStart] + rest
	}
	return arg[:restStart] + "***" + rest[at:]
}

func shortenHome(p, homeDir string) string {
	if homeDir == "" || p == "" {
		return p
	}
	cleanHome := strings.TrimRight(homeDir, "/")
	if cleanHome == "" {
		return p
	}
	if p == cleanHome {
		return "~"
	}
	if strings.HasPrefix(p, cleanHome+"/") {
		return "~" + p[len(cleanHome):]
	}
	return p
}

// parseCgroupUnit extracts a meaningful systemd service/timer/app scope name
// from /proc/<pid>/cgroup, ignoring generic slice/session/user-manager scopes.
func parseCgroupUnit(content string) string {
	var best string
	for _, line := range strings.Split(content, "\n") {
		line = strings.TrimSpace(line)
		if line == "" {
			continue
		}
		parts := strings.SplitN(line, ":", 3)
		if len(parts) != 3 {
			continue
		}
		cgPath := strings.TrimRight(parts[2], "/")
		if cgPath == "" || cgPath == "/" {
			continue
		}
		seg := cgPath
		if idx := strings.LastIndexByte(cgPath, '/'); idx >= 0 {
			seg = cgPath[idx+1:]
		}
		seg = sanitizeText(seg)
		if !isUsefulUnit(seg) {
			continue
		}
		// Prefer unified cgroup v2 ("0::/...").
		if parts[0] == "0" && parts[1] == "" {
			return seg
		}
		if best == "" {
			best = seg
		}
	}
	return best
}

func isUsefulUnit(seg string) bool {
	if seg == "" || seg == "init.scope" || strings.HasSuffix(seg, ".slice") {
		return false
	}
	if strings.HasPrefix(seg, "session-") && strings.HasSuffix(seg, ".scope") {
		return false
	}
	if strings.HasPrefix(seg, "user@") && strings.HasSuffix(seg, ".service") {
		return false
	}
	return strings.HasSuffix(seg, ".service") ||
		strings.HasSuffix(seg, ".timer") ||
		strings.HasSuffix(seg, ".socket") ||
		strings.HasSuffix(seg, ".scope")
}

func sanitizeText(s string) string {
	var b strings.Builder
	b.Grow(len(s))
	lastSpace := false
	for _, r := range s {
		switch {
		case r == '\n' || r == '\r' || r == '\t':
			if !lastSpace {
				b.WriteByte(' ')
				lastSpace = true
			}
		case r < 0x20 || r == 0x7f:
			continue
		default:
			b.WriteRune(r)
			lastSpace = false
		}
	}
	return strings.TrimSpace(b.String())
}

func truncateRunes(s string, max int) string {
	if max <= 0 {
		return ""
	}
	runes := []rune(s)
	if len(runes) <= max {
		return s
	}
	return string(runes[:max-1]) + "…"
}

func truncateMiddleRunes(s string, max int) string {
	if max <= 0 {
		return ""
	}
	runes := []rune(s)
	if len(runes) <= max {
		return s
	}
	if max <= 3 {
		return string(runes[:max])
	}
	head := (max - 1) / 2
	tail := max - 1 - head
	return string(runes[:head]) + "…" + string(runes[len(runes)-tail:])
}
