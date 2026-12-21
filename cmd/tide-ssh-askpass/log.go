package main

import (
	"errors"
	"fmt"
	"io"
	"os"
	"path/filepath"
	"strconv"
	"strings"
	"time"
)

const maxAskpassLogBytes = 1 << 20 // 1 MiB before rotating to .1

type logField struct {
	key string
	val string
}

// askpassLogger appends one-line structured records of tide-ssh-askpass
// invocations and outcomes to $XDG_STATE_HOME/tide/ssh-askpass.log (mode 0600).
// Secrets and passphrases are never passed to or written by this logger.
type askpassLogger struct {
	path   string
	pid    int
	now    func() time.Time
	stderr io.Writer
}

func newAskpassLogger(cfg envConfig, stderr io.Writer) *askpassLogger {
	nowFn := cfg.now
	if nowFn == nil {
		nowFn = time.Now
	}
	path := ""
	if cfg.stateDir != "" {
		path = filepath.Join(cfg.stateDir, "tide", "ssh-askpass.log")
	}
	return &askpassLogger{
		path:   path,
		pid:    os.Getpid(),
		now:    nowFn,
		stderr: stderr,
	}
}

func (l *askpassLogger) log(event string, fields ...logField) {
	if l == nil || l.path == "" {
		return
	}
	dir := filepath.Dir(l.path)
	if err := os.MkdirAll(dir, 0o700); err != nil {
		l.reportErr(err)
		return
	}
	if fi, err := os.Stat(l.path); err == nil && fi.Size() >= maxAskpassLogBytes {
		if rerr := os.Rename(l.path, l.path+".1"); rerr != nil && !errors.Is(rerr, os.ErrNotExist) {
			l.reportErr(rerr)
		}
	}
	f, err := os.OpenFile(l.path, os.O_CREATE|os.O_WRONLY|os.O_APPEND, 0o600)
	if err != nil {
		l.reportErr(err)
		return
	}
	defer func() {
		if cerr := f.Close(); cerr != nil {
			l.reportErr(cerr)
		}
	}()

	var b strings.Builder
	b.WriteString(l.now().UTC().Format(time.RFC3339))
	b.WriteString(" pid=")
	b.WriteString(strconv.Itoa(l.pid))
	b.WriteString(" event=")
	b.WriteString(event)
	for _, field := range fields {
		if field.val == "" {
			continue
		}
		b.WriteByte(' ')
		b.WriteString(field.key)
		b.WriteByte('=')
		b.WriteString(formatLogValue(field.val))
	}
	b.WriteByte('\n')
	if _, err := io.WriteString(f, b.String()); err != nil {
		l.reportErr(err)
	}
}

func (l *askpassLogger) reportErr(err error) {
	if l.stderr != nil {
		fmt.Fprintf(l.stderr, "tide-ssh-askpass: couldn't write log %s: %v\n", l.path, err)
	}
}

func formatLogValue(v string) string {
	clean := sanitizeText(v)
	if clean == "" {
		return `""`
	}
	needsQuote := false
	for _, r := range clean {
		if r == ' ' || r == '"' || r == '=' || r == '\\' || r < 0x20 || r > 0x7e {
			needsQuote = true
			break
		}
	}
	if needsQuote {
		return strconv.Quote(clean)
	}
	return clean
}
