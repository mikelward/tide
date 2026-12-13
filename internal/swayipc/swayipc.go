// Package swayipc speaks sway's IPC, which tidewm answers on the socket
// named in SWAYSOCK (SPEC.md §5.3): a command, a query, and the focused
// workspace, and the events tidewm sends.
// It's i3's protocol: a message is "i3-ipc", its payload's length and its
// type, both 32 bits in this machine's byte order, then the payload.
package swayipc

import (
	"bytes"
	"encoding/binary"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net"
	"os"
	"path/filepath"
	"strconv"
	"strings"
	"time"
)

// The message types tide sends.
const (
	RunCommand    = 0
	GetWorkspaces = 1
	// Subscribe asks for events, which come on the same connection.
	SubscribeType = 2
	GetOutputs    = 3
	GetTree       = 4
	GetVersion    = 7
	GetConfig     = 9
	GetInputs     = 100
	GetSeats      = 101
	// GetBindings is tidewm's own: the config file's bindings.
	GetBindings = 200
	// GetNamedBindings is tidewm's own: the bindings the config names,
	// with their default keys and their keys now.
	GetNamedBindings = 201
)

// Queries are the queries by the names swaymsg gives them.
var Queries = map[string]uint32{
	"get_workspaces":     GetWorkspaces,
	"get_outputs":        GetOutputs,
	"get_tree":           GetTree,
	"get_version":        GetVersion,
	"get_config":         GetConfig,
	"get_inputs":         GetInputs,
	"get_seats":          GetSeats,
	"get_bindings":       GetBindings,
	"get_named_bindings": GetNamedBindings,
}

var magic = []byte("i3-ipc")

// Timeout bounds a whole exchange, so a compositor that stops answering
// can't hang a launch or a shell's prompt.
var Timeout = 5 * time.Second

// ErrNoSocket is SWAYSOCK unset: no tidewm to ask.
var ErrNoSocket = errors.New("SWAYSOCK isn't set, so there's no tidewm to ask")

// Socket is the socket SWAYSOCK names in env, the last setting winning.
func Socket(env []string) (string, error) {
	for i := len(env) - 1; i >= 0; i-- {
		if v, ok := strings.CutPrefix(env[i], "SWAYSOCK="); ok {
			if v == "" {
				break
			}
			return v, nil
		}
	}
	return "", ErrNoSocket
}

// Send sends one message of type kind and returns its reply's payload.
func Send(socket string, kind uint32, payload []byte) ([]byte, error) {
	conn, err := net.DialTimeout("unix", socket, Timeout)
	if err != nil {
		return nil, err
	}
	defer conn.Close()
	if err := conn.SetDeadline(time.Now().Add(Timeout)); err != nil {
		return nil, err
	}
	return exchange(conn, kind, payload)
}

// exchange sends one message of type kind on conn and returns its reply's
// payload.
func exchange(conn net.Conn, kind uint32, payload []byte) ([]byte, error) {
	msg := make([]byte, 0, len(magic)+8+len(payload))
	msg = append(msg, magic...)
	msg = binary.NativeEndian.AppendUint32(msg, uint32(len(payload)))
	msg = binary.NativeEndian.AppendUint32(msg, kind)
	msg = append(msg, payload...)
	if _, err := conn.Write(msg); err != nil {
		return nil, err
	}
	got, reply, err := read(conn)
	if err != nil {
		return nil, err
	}
	if got != kind {
		return nil, fmt.Errorf("the reply is type %d, not %d", got, kind)
	}
	return reply, nil
}

// read reads one message from conn: its type and payload. Its error says
// "no reply" when none came, wrapping io.EOF when conn closed first.
func read(conn net.Conn) (uint32, []byte, error) {
	header := make([]byte, len(magic)+8)
	if _, err := io.ReadFull(conn, header); err != nil {
		return 0, nil, fmt.Errorf("no reply: %w", err)
	}
	if string(header[:len(magic)]) != string(magic) {
		return 0, nil, errors.New("the reply isn't sway's IPC")
	}
	n := binary.NativeEndian.Uint32(header[len(magic):])
	kind := binary.NativeEndian.Uint32(header[len(magic)+4:])
	payload := make([]byte, n)
	if _, err := io.ReadFull(conn, payload); err != nil {
		// None of a payload after its header is still cut short, not
		// the clean close between messages that io.EOF means here.
		if errors.Is(err, io.EOF) {
			err = io.ErrUnexpectedEOF
		}
		return 0, nil, fmt.Errorf("the reply was cut short: %w", err)
	}
	return kind, payload, nil
}

// Subscribe asks for the events named, such as "input", and calls each
// with every one's payload as it comes. It returns nil once tidewm closes
// the connection, as when it exits, or each's error, or why the events
// stopped coming.
func Subscribe(socket string, events []string, each func(payload []byte) error) error {
	conn, err := net.DialTimeout("unix", socket, Timeout)
	if err != nil {
		return err
	}
	defer conn.Close()
	// Only the subscription has a deadline: the events come when they do.
	if err := conn.SetDeadline(time.Now().Add(Timeout)); err != nil {
		return err
	}
	names, err := json.Marshal(events)
	if err != nil {
		return err
	}
	reply, err := exchange(conn, SubscribeType, names)
	if err != nil {
		return err
	}
	var result struct {
		Success bool   `json:"success"`
		Error   string `json:"error"`
	}
	if err := json.Unmarshal(reply, &result); err != nil {
		return fmt.Errorf("couldn't read the reply %q: %w", reply, err)
	}
	if !result.Success {
		if result.Error == "" {
			result.Error = "tidewm refused the subscription"
		}
		return Refused{result.Error}
	}
	if err := conn.SetDeadline(time.Time{}); err != nil {
		return err
	}
	for {
		kind, payload, err := read(conn)
		if errors.Is(err, io.EOF) {
			return nil
		}
		if err != nil {
			return err
		}
		// An event's type has the high bit set; anything else isn't one.
		if kind&0x80000000 == 0 {
			continue
		}
		if err := each(payload); err != nil {
			return err
		}
	}
}

// Refused is tidewm's answer that commands failed: each one's error.
type Refused []string

func (r Refused) Error() string { return strings.Join(r, "; ") }

// Command runs cmd, one or more commands separated by ";". Its error is a
// Refused when tidewm ran them and one or more failed.
func Command(socket, cmd string) error {
	reply, err := Send(socket, RunCommand, []byte(cmd))
	if err != nil {
		return err
	}
	var results []struct {
		Success bool   `json:"success"`
		Error   string `json:"error"`
	}
	if err := json.Unmarshal(reply, &results); err != nil {
		return fmt.Errorf("couldn't read the reply %q: %w", reply, err)
	}
	if len(results) == 0 {
		return errors.New("no command ran")
	}
	var failed []string
	for _, r := range results {
		if !r.Success {
			failed = append(failed, r.Error)
		}
	}
	if len(failed) > 0 {
		return Refused(failed)
	}
	return nil
}

// FocusedWorkspace is the focused workspace's name.
func FocusedWorkspace(socket string) (string, error) {
	reply, err := Send(socket, GetWorkspaces, nil)
	if err != nil {
		return "", err
	}
	var workspaces []struct {
		Name    string `json:"name"`
		Focused bool   `json:"focused"`
	}
	if err := json.Unmarshal(reply, &workspaces); err != nil {
		return "", fmt.Errorf("couldn't read the workspaces %q: %w", reply, err)
	}
	for _, w := range workspaces {
		if w.Focused {
			return w.Name, nil
		}
	}
	return "", errors.New("no workspace is focused")
}

// PromptMayFocus is whether a polkit prompt opening now may take the
// keyboard, by tidewm's focus guard (GET_SEATS's prompt_may_focus). A
// tidewm too old to say is an error.
func PromptMayFocus(socket string) (bool, error) {
	reply, err := Send(socket, GetSeats, nil)
	if err != nil {
		return false, err
	}
	var seats []struct {
		PromptMayFocus *bool `json:"prompt_may_focus"`
	}
	if err := json.Unmarshal(reply, &seats); err != nil {
		return false, fmt.Errorf("couldn't read the seats %q: %w", reply, err)
	}
	if len(seats) == 0 || seats[0].PromptMayFocus == nil {
		return false, errors.New("tidewm doesn't say whether a prompt may take the keyboard: update tidewm")
	}
	return *seats[0].PromptMayFocus, nil
}

// procDir is where process parent PIDs are read from; tests override it.
var procDir = "/proc"

// promptInputMaxAgeMS is SPEC.md §14.1's 2 s window between your last key
// or click in the focused window and a polkit prompt taking focus.
const promptInputMaxAgeMS = 2000

// PromptMayFocusFor checks SPEC.md §14.1 in full for a polkit request from
// requesterPID: your last input (key or button) went to the currently
// focused window within 2 s, and requesterPID equals or descends from that
// window's process. It fails closed on missing input, stale input, a
// window without a PID, or an exited/unrelated requester, returning an
// error only when requesterPID is invalid or the compositor can't be read.
func PromptMayFocusFor(socket string, requesterPID int) (bool, error) {
	if requesterPID <= 1 {
		return false, fmt.Errorf("expected a requester pid > 1, got %d", requesterPID)
	}
	seatsReply, err := Send(socket, GetSeats, nil)
	if err != nil {
		return false, err
	}
	var seats []struct {
		LastInput json.RawMessage `json:"last_input"`
	}
	if err := json.Unmarshal(seatsReply, &seats); err != nil {
		return false, fmt.Errorf("couldn't read the seats %q: %w", seatsReply, err)
	}
	if len(seats) == 0 || len(seats[0].LastInput) == 0 {
		return false, errors.New("tidewm doesn't report last_input: update tidewm")
	}
	if bytes.Equal(bytes.TrimSpace(seats[0].LastInput), []byte("null")) {
		return false, nil
	}
	var last struct {
		Type    string `json:"type"`
		Window  *int64 `json:"window"`
		MsecAgo *int64 `json:"msec_ago"`
	}
	if err := json.Unmarshal(seats[0].LastInput, &last); err != nil {
		return false, fmt.Errorf("couldn't read last_input %q: %w", seats[0].LastInput, err)
	}
	if (last.Type != "key" && last.Type != "button") || last.Window == nil || *last.Window <= 0 ||
		last.MsecAgo == nil || *last.MsecAgo < 0 || *last.MsecAgo > promptInputMaxAgeMS {
		return false, nil
	}
	treeReply, err := Send(socket, GetTree, nil)
	if err != nil {
		return false, err
	}
	var root treeNode
	if err := json.Unmarshal(treeReply, &root); err != nil {
		return false, fmt.Errorf("couldn't read the tree %q: %w", treeReply, err)
	}
	focused := findFocusedWindow(&root)
	if focused == nil || focused.ID != *last.Window || focused.PID == nil || *focused.PID <= 1 {
		return false, nil
	}
	return descendsFrom(requesterPID, *focused.PID), nil
}

type treeNode struct {
	ID            int64      `json:"id"`
	PID           *int       `json:"pid"`
	Focused       bool       `json:"focused"`
	Nodes         []treeNode `json:"nodes"`
	FloatingNodes []treeNode `json:"floating_nodes"`
}

// findFocusedWindow returns the focused window node in GET_TREE, searching
// both tiled and floating children. Outputs and workspaces can also carry
// focused=true, so only nodes with a positive PID count as windows.
func findFocusedWindow(n *treeNode) *treeNode {
	if n.Focused && n.PID != nil && *n.PID > 0 {
		return n
	}
	for i := range n.Nodes {
		if found := findFocusedWindow(&n.Nodes[i]); found != nil {
			return found
		}
	}
	for i := range n.FloatingNodes {
		if found := findFocusedWindow(&n.FloatingNodes[i]); found != nil {
			return found
		}
	}
	return nil
}

// parentPID reads pid's parent from /proc/<pid>/stat, returning (0, false)
// if the process has exited, can't be read, or has no valid parent > 1.
func parentPID(pid int) (int, bool) {
	data, err := os.ReadFile(filepath.Join(procDir, strconv.Itoa(pid), "stat"))
	if err != nil {
		// A process that has exited or isn't readable has no parent to walk.
		return 0, false
	}
	s := string(data)
	// The comm field in parentheses may contain spaces and ')'; read after the last ')'.
	closeParen := strings.LastIndexByte(s, ')')
	if closeParen < 0 || closeParen+1 >= len(s) {
		return 0, false
	}
	fields := strings.Fields(s[closeParen+1:])
	// fields[0] is state, fields[1] is ppid.
	if len(fields) < 2 {
		return 0, false
	}
	ppid, err := strconv.Atoi(fields[1])
	if err != nil || ppid <= 1 || ppid == pid {
		return 0, false
	}
	return ppid, true
}

// descendsFrom reports whether pid equals ancestor or descends from it
// within 64 parent steps.
func descendsFrom(pid, ancestor int) bool {
	if pid <= 1 || ancestor <= 1 {
		return false
	}
	if pid == ancestor {
		return true
	}
	for i := 0; i < 64; i++ {
		next, ok := parentPID(pid)
		if !ok {
			return false
		}
		if next == ancestor {
			return true
		}
		pid = next
	}
	return false
}

// Word makes s one argument of a command, as tidewm reads one: as it is,
// or in double quotes when it has a space, a tab or a ";". tidewm's
// quotes take no escapes, so s can't have a double quote, and it can't be
// empty or have a line break or other control character.
func Word(s string) (string, error) {
	if s == "" || strings.ContainsFunc(s, func(r rune) bool { return r == '"' || (r < 0x20 && r != '\t') || r == 0x7f }) {
		return "", fmt.Errorf("%q can't be one word of a tidewm command", s)
	}
	if strings.ContainsAny(s, " \t;") {
		return `"` + s + `"`, nil
	}
	return s, nil
}
