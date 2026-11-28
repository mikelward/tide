// Writing a settings file another program reads, and having it read it
// (SPEC.md §16.1), as pure state the QML drives. A write or an apply that
// fails stays pending: the caller reports it and tries again, rather than
// taking it as done.
//
// Each function returns the new state, and those that move it on also
// what to do now, if anything.

// The file another program reads, and the command that has it read it
// again (an apply).
//   wanted: what the file should say (null until the settings are in).
//   onDisk: what it says, as last read or written (null: no file).
//   applied: what the program last read.
//   known: whether the file has been read yet. Until it has, nothing is
//     written over it.
//   step: "", "writing" or "applying".
//   writing: the text being written.
//   applying: the text being applied.
//   failure: why the last write or apply failed, or "".
export const TARGET = Object.freeze({ wanted: null, onDisk: null, applied: null, known: false, step: "", writing: null, applying: null, failure: "" });

// The next write or apply, if one is due and none is in flight: a write
// when the file says something else, then an apply when the program
// hasn't read what it says. With nothing left to do, nothing has failed.
function nextStep(state) {
    if (!state.known || state.step !== "" || state.wanted === null) {
        return { state, action: null };
    }
    if (state.wanted !== state.onDisk) {
        return { state: Object.assign({}, state, { step: "writing", writing: state.wanted }), action: { write: state.wanted } };
    }
    if (state.wanted !== state.applied) {
        return { state: Object.assign({}, state, { step: "applying", applying: state.onDisk }), action: { apply: true } };
    }
    return { state: state.failure === "" ? state : Object.assign({}, state, { failure: "" }), action: null };
}

// The file was read. The first time, `applied` is what the program has:
// by default what the file says, since it read it as it started, so a
// shell start that wants the same leaves the program alone. Null says it
// has none of it, so the shell applies what's wanted as it starts: for a
// program that outlives the shell and costs nothing to apply again, in
// case the shell before died with an apply still to retry. And it has
// none if the file couldn't be read before this (the only failure there
// can be until it is), since then the program couldn't either.
export function readTarget(state, text, applied = text) {
    const first = state.known ? {} : { applied: state.failure === "" ? applied : null, known: true };
    return { state: Object.assign({}, state, { onDisk: text }, first) };
}

// For a program that outlives the shell, and that an apply costs
// something (a restart), what it has the first time the file is read: what
// this session's record of the last apply says (`record`: its text, "" for
// no file, or null when there's no record yet), else the file itself, as
// it read it when it started. Returns {applied, record}: what to pass
// readTarget, and the record to write now, or null when there's one.
// Without the record, a shell that died with an apply still to retry
// would leave its successor taking the file for what the program has.
export function firstApplied(text, record) {
    if (record === null) {
        return { applied: text, record: recordOf(text) };
    }
    return { applied: record === "" ? null : record, record: null };
}

// What to pass readTarget once firstApplied's record, if it asked for one,
// has been written (`recorded`) or couldn't be: its `applied`, or none,
// since with no record a shell after this one would take the file for what
// the program has.
export function afterRecord(first, recorded) {
    return first.record === null || recorded ? first.applied : null;
}

// The record of `applied`, what the program has: "" for no file.
export function recordOf(applied) {
    return applied === null ? "" : applied;
}

// The file couldn't be read (permissions, say). Nothing is written over
// it until it's read; the caller reads it again on its retry.
export function targetUnreadable(state, error) {
    return { state: Object.assign({}, state, { failure: error }), action: null };
}

// The settings say the file should be `text`.
export function wantTarget(state, text) {
    return nextStep(Object.assign({}, state, { wanted: text }));
}

// The write is done (`error` "") or failed. A failed one leaves the file
// as it was, and waits for the caller's retry or a change.
export function targetWritten(state, error) {
    if (error) {
        return { state: Object.assign({}, state, { step: "", writing: null, failure: error }), action: null };
    }
    return nextStep(Object.assign({}, state, { step: "", onDisk: state.writing, writing: null }));
}

// The apply is done (`error` "") or failed, as targetWritten.
export function targetApplied(state, error) {
    if (error) {
        return { state: Object.assign({}, state, { step: "", applying: null, failure: error }), action: null };
    }
    return nextStep(Object.assign({}, state, { step: "", applied: state.applying, applying: null }));
}

// `tide-msg --if-current`'s exit status when it didn't send the command:
// the tidewm running isn't the one installed, as after a setup run that
// built a newer one, and may not read the config the new one does.
export const NOT_CURRENT = 3;

// Whether an apply that exited `code` was left undone for that, on tidewm
// (`tidewm`): the file stays written, for the tidewm the next login runs,
// and the apply isn't tried again, since the one running stays as it is.
export function applyDeferred(tidewm, code) {
    return tidewm && code === NOT_CURRENT;
}
