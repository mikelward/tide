package swayipc

import (
	"encoding/binary"
	"errors"
	"fmt"
	"io"
	"net"
	"os"
	"path/filepath"
	"strconv"
	"strings"
	"testing"
	"time"

	"github.com/mikelward/tide/internal/swayipc/swayipctest"
)

// serve answers one message on a socket in a temporary directory with
// reply, as type replyKind, and sends what it got on the channel.
type message struct {
	kind    uint32
	payload string
}

func serve(t *testing.T, replyKind uint32, reply string) (string, <-chan message) {
	t.Helper()
	path := filepath.Join(t.TempDir(), "ipc.sock")
	ln, err := net.Listen("unix", path)
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { ln.Close() })
	got := make(chan message, 1)
	go func() {
		conn, err := ln.Accept()
		if err != nil {
			return
		}
		defer conn.Close()
		header := make([]byte, 14)
		if _, err := io.ReadFull(conn, header); err != nil || string(header[:6]) != "i3-ipc" {
			return
		}
		payload := make([]byte, binary.NativeEndian.Uint32(header[6:]))
		if _, err := io.ReadFull(conn, payload); err != nil {
			return
		}
		got <- message{binary.NativeEndian.Uint32(header[10:]), string(payload)}
		out := append([]byte("i3-ipc"), binary.NativeEndian.AppendUint32(nil, uint32(len(reply)))...)
		out = binary.NativeEndian.AppendUint32(out, replyKind)
		conn.Write(append(out, reply...))
	}()
	return path, got
}

func TestCommandSendsItAndSucceeds(t *testing.T) {
	socket, got := serve(t, RunCommand, `[{"success":true},{"success":true}]`)
	if err := Command(socket, `grant --workspace "a b" foot; nop`); err != nil {
		t.Fatal(err)
	}
	m := <-got
	if m.kind != RunCommand || m.payload != `grant --workspace "a b" foot; nop` {
		t.Fatalf("sent %d %q", m.kind, m.payload)
	}
}

func TestCommandSaysWhatFailed(t *testing.T) {
	socket, _ := serve(t, RunCommand, `[{"success":true},{"success":false,"error":"grant: expected app ids","parse_error":true}]`)
	err := Command(socket, "nop; grant")
	var refused Refused
	if !errors.As(err, &refused) || err.Error() != "grant: expected app ids" {
		t.Fatalf("got %v", err)
	}
}

func TestCommandWithNoResultsFails(t *testing.T) {
	socket, _ := serve(t, RunCommand, `[]`)
	if err := Command(socket, ""); err == nil {
		t.Fatal("no results counted as success")
	}
}

func TestFocusedWorkspace(t *testing.T) {
	socket, got := serve(t, GetWorkspaces,
		`[{"name":"in","focused":false},{"name":"PR 12","focused":true,"visible":true}]`)
	name, err := FocusedWorkspace(socket)
	if err != nil || name != "PR 12" {
		t.Fatalf("got %q, %v", name, err)
	}
	if m := <-got; m.kind != GetWorkspaces || m.payload != "" {
		t.Fatalf("sent %d %q", m.kind, m.payload)
	}
}

func TestNoFocusedWorkspaceIsAnError(t *testing.T) {
	socket, _ := serve(t, GetWorkspaces, `[{"name":"in","focused":false}]`)
	if _, err := FocusedWorkspace(socket); err == nil {
		t.Fatal("no error")
	}
}

func TestAReplyOfAnotherTypeIsAnError(t *testing.T) {
	socket, _ := serve(t, GetWorkspaces, `[]`)
	err := Command(socket, "nop")
	var refused Refused
	if err == nil || errors.As(err, &refused) || !strings.Contains(err.Error(), "type 1, not 0") {
		t.Fatalf("got %v", err)
	}
}

func TestNoReplyTimesOut(t *testing.T) {
	path := filepath.Join(t.TempDir(), "ipc.sock")
	ln, err := net.Listen("unix", path)
	if err != nil {
		t.Fatal(err)
	}
	defer ln.Close()
	done := make(chan struct{})
	defer close(done)
	go func() {
		if conn, err := ln.Accept(); err == nil {
			<-done
			conn.Close()
		}
	}()
	saved := Timeout
	Timeout = 50 * time.Millisecond
	defer func() { Timeout = saved }()
	if err := Command(path, "nop"); err == nil || !strings.Contains(err.Error(), "no reply") {
		t.Fatalf("got %v", err)
	}
}

func TestNothingListeningIsAnError(t *testing.T) {
	if err := Command(filepath.Join(t.TempDir(), "none.sock"), "nop"); err == nil {
		t.Fatal("no error")
	}
}

func TestSocketIsSwaysock(t *testing.T) {
	if s, err := Socket([]string{"SWAYSOCK=/a", "HOME=/h", "SWAYSOCK=/b"}); err != nil || s != "/b" {
		t.Fatalf("got %q, %v", s, err)
	}
	for _, env := range [][]string{nil, {"SWAYSOCK="}, {"HOME=/h"}} {
		if _, err := Socket(env); err != ErrNoSocket {
			t.Fatalf("%v: got %v", env, err)
		}
	}
}

func TestWord(t *testing.T) {
	for in, want := range map[string]string{
		"foot": "foot", "org.gnome.Nautilus": "org.gnome.Nautilus", "*": "*",
		"Bob's tasks": `"Bob's tasks"`, "a;b": `"a;b"`, "a\tb": "\"a\tb\"",
	} {
		if got, err := Word(in); err != nil || got != want {
			t.Errorf("Word(%q) = %q, %v; want %q", in, got, err, want)
		}
	}
	for _, in := range []string{"", `say "hi"`, "two\nlines", "bell\a"} {
		if _, err := Word(in); err == nil {
			t.Errorf("Word(%q) took it", in)
		}
	}
}

func TestSubscribeGivesEachEventUntilTidewmCloses(t *testing.T) {
	tidewm := swayipctest.New(t, `{"success":true}`)
	tidewm.Events(0x80000015, `{"change":"added"}`, `{"change":"removed"}`)
	var got []string
	err := Subscribe(tidewm.Socket, []string{"input"}, func(p []byte) error {
		got = append(got, string(p))
		return nil
	})
	if err != nil {
		t.Fatal(err)
	}
	if want := []string{`{"change":"added"}`, `{"change":"removed"}`}; strings.Join(got, " ") != strings.Join(want, " ") {
		t.Fatalf("got %q", got)
	}
	if sent := tidewm.Sent(); len(sent) != 1 || sent[0].Type != SubscribeType || sent[0].Payload != `["input"]` {
		t.Fatalf("sent %v", sent)
	}
}

func TestARefusedSubscriptionSaysWhy(t *testing.T) {
	tidewm := swayipctest.New(t, `{"success":false,"error":"no such event"}`)
	err := Subscribe(tidewm.Socket, []string{"nope"}, func([]byte) error { return nil })
	var refused Refused
	if !errors.As(err, &refused) || err.Error() != "no such event" {
		t.Fatalf("got %v", err)
	}
}

func TestSubscribeStopsAtEachsError(t *testing.T) {
	tidewm := swayipctest.New(t, `{"success":true}`)
	tidewm.Events(0x80000015, `{"change":"added"}`, `{"change":"removed"}`)
	stop := errors.New("stop")
	n := 0
	err := Subscribe(tidewm.Socket, []string{"input"}, func([]byte) error {
		n++
		return stop
	})
	if err != stop || n != 1 {
		t.Fatalf("got %v after %d", err, n)
	}
}

// An event whose header came but whose payload didn't is cut short, not
// tidewm closing the connection between events.
func TestSubscribeSaysAnEventWasCutShort(t *testing.T) {
	path := filepath.Join(t.TempDir(), "ipc.sock")
	ln, err := net.Listen("unix", path)
	if err != nil {
		t.Fatal(err)
	}
	defer ln.Close()
	go func() {
		conn, err := ln.Accept()
		if err != nil {
			return
		}
		defer conn.Close()
		header := make([]byte, 14)
		if _, err := io.ReadFull(conn, header); err != nil {
			return
		}
		if _, err := io.ReadFull(conn, make([]byte, binary.NativeEndian.Uint32(header[6:]))); err != nil {
			return
		}
		reply := `{"success":true}`
		out := append([]byte("i3-ipc"), binary.NativeEndian.AppendUint32(nil, uint32(len(reply)))...)
		out = binary.NativeEndian.AppendUint32(out, SubscribeType)
		out = append(out, reply...)
		// An event's header, saying 20 bytes follow, and then none.
		out = append(out, "i3-ipc"...)
		out = binary.NativeEndian.AppendUint32(out, 20)
		out = binary.NativeEndian.AppendUint32(out, 0x80000015)
		conn.Write(out)
	}()
	err = Subscribe(path, []string{"input"}, func([]byte) error { return nil })
	if err == nil || !strings.Contains(err.Error(), "cut short") {
		t.Fatalf("got %v, want the event cut short", err)
	}
}

func fakeProc(t *testing.T, parents map[int]int) {
	t.Helper()
	dir := t.TempDir()
	for pid, ppid := range parents {
		pdir := filepath.Join(dir, strconv.Itoa(pid))
		if err := os.MkdirAll(pdir, 0o755); err != nil {
			t.Fatal(err)
		}
		// Include spaces and ')' in the comm field to verify LastIndexByte(')').
		stat := fmt.Sprintf("%d (my (app) x) S %d 1 1 0\n", pid, ppid)
		if err := os.WriteFile(filepath.Join(pdir, "stat"), []byte(stat), 0o644); err != nil {
			t.Fatal(err)
		}
	}
	saved := procDir
	procDir = dir
	t.Cleanup(func() { procDir = saved })
}

func TestPromptMayFocusFor(t *testing.T) {
	fakeProc(t, map[int]int{300: 200, 200: 100, 999: 1, 700: 701, 701: 700})
	tiledTree := `{"id":1,"focused":false,"nodes":[{"id":2,"focused":true,"nodes":[{"id":10,"focused":true,"pid":100,"nodes":[],"floating_nodes":[]},{"id":11,"focused":false,"pid":500,"nodes":[],"floating_nodes":[]}],"floating_nodes":[]}],"floating_nodes":[]}`
	floatingTree := `{"id":1,"focused":false,"nodes":[{"id":2,"focused":true,"nodes":[],"floating_nodes":[{"id":20,"focused":true,"pid":100,"nodes":[],"floating_nodes":[]}]}],"floating_nodes":[]}`

	cases := []struct {
		name    string
		seats   string
		tree    string
		pid     int
		want    bool
		wantErr bool
	}{
		{
			name:  "key_descendant",
			seats: `[{"name":"seat0","last_input":{"type":"key","window":10,"msec_ago":150},"prompt_may_focus":true}]`,
			tree:  tiledTree,
			pid:   300,
			want:  true,
		},
		{
			name:  "key_self_at_limit",
			seats: `[{"name":"seat0","last_input":{"type":"key","window":10,"msec_ago":2000},"prompt_may_focus":true}]`,
			tree:  tiledTree,
			pid:   100,
			want:  true,
		},
		{
			name:  "click_floating",
			seats: `[{"name":"seat0","last_input":{"type":"button","window":20,"msec_ago":400},"prompt_may_focus":false}]`,
			tree:  floatingTree,
			pid:   300,
			want:  true,
		},
		{
			name:  "unrelated_pid",
			seats: `[{"name":"seat0","last_input":{"type":"key","window":10,"msec_ago":100},"prompt_may_focus":true}]`,
			tree:  tiledTree,
			pid:   999,
			want:  false,
		},
		{
			name:  "exited_pid",
			seats: `[{"name":"seat0","last_input":{"type":"key","window":10,"msec_ago":100},"prompt_may_focus":true}]`,
			tree:  tiledTree,
			pid:   888,
			want:  false,
		},
		{
			name:  "parent_cycle",
			seats: `[{"name":"seat0","last_input":{"type":"key","window":10,"msec_ago":100},"prompt_may_focus":true}]`,
			tree:  tiledTree,
			pid:   700,
			want:  false,
		},
		{
			name:  "focus_moved",
			seats: `[{"name":"seat0","last_input":{"type":"key","window":11,"msec_ago":100},"prompt_may_focus":true}]`,
			tree:  tiledTree,
			pid:   300,
			want:  false,
		},
		{
			name:  "stale_input",
			seats: `[{"name":"seat0","last_input":{"type":"key","window":10,"msec_ago":2001},"prompt_may_focus":false}]`,
			pid:   300,
			want:  false,
		},
		{
			name:  "negative_age",
			seats: `[{"name":"seat0","last_input":{"type":"key","window":10,"msec_ago":-1},"prompt_may_focus":false}]`,
			pid:   300,
			want:  false,
		},
		{
			name:  "null_last_input",
			seats: `[{"name":"seat0","last_input":null,"prompt_may_focus":false}]`,
			pid:   300,
			want:  false,
		},
		{
			name:  "null_window",
			seats: `[{"name":"seat0","last_input":{"type":"key","window":null,"msec_ago":50},"prompt_may_focus":true}]`,
			pid:   300,
			want:  false,
		},
		{
			name:  "unknown_type",
			seats: `[{"name":"seat0","last_input":{"type":"touch","window":10,"msec_ago":50},"prompt_may_focus":false}]`,
			pid:   300,
			want:  false,
		},
		{
			name:    "missing_last_input",
			seats:   `[{"name":"seat0","prompt_may_focus":true}]`,
			pid:     300,
			wantErr: true,
		},
		{
			name:    "invalid_pid",
			seats:   `[{"name":"seat0","last_input":null}]`,
			pid:     1,
			wantErr: true,
		},
	}

	for _, tc := range cases {
		t.Run(tc.name, func(t *testing.T) {
			replies := []string{tc.seats}
			if tc.tree != "" {
				replies = append(replies, tc.tree)
			}
			tidewm := swayipctest.New(t, replies...)
			got, err := PromptMayFocusFor(tidewm.Socket, tc.pid)
			if tc.wantErr {
				if err == nil {
					t.Fatalf("got %v, nil; want error", got)
				}
				return
			}
			if err != nil {
				t.Fatalf("unexpected error: %v", err)
			}
			if got != tc.want {
				t.Fatalf("got %v, want %v", got, tc.want)
			}
		})
	}
}
