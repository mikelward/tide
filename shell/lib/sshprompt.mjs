// Pure logic for tide's SSH askpass prompt (SPEC.md §5.7): validates requests
// from tide-ssh-askpass, chooses buttons and icons, formats answers, and builds
// the stdin-fed FIFO reply command so passphrases never appear in argv.

const MODES = ["passphrase", "confirm", "notice"];

// Whether `path` is a reply pipe tide-ssh-askpass created under runtimeDir,
// so the shell never writes anywhere else.
export function validReply(path, runtimeDir) {
    if (!runtimeDir) {
        return false;
    }
    const prefix = `${String(runtimeDir).replace(/\/+$/, "")}/tide-ssh-askpass.`;
    const p = String(path ?? "");
    return p.startsWith(prefix) && /^[A-Za-z0-9]+$/.test(p.slice(prefix.length));
}

function optionalString(value) {
    return typeof value === "string" ? value.trim() : "";
}

// Parses a JSON request string from `qs -c tide ipc call sshprompt ask JSON`.
// Returns {request} or {error}.
export function parseRequest(text, runtimeDir) {
    let raw = null;
    try {
        raw = JSON.parse(String(text ?? ""));
    } catch (e) {
        return { error: "refused: request isn't JSON" };
    }
    if (!raw || typeof raw !== "object") {
        return { error: "refused: request must be a JSON object" };
    }
    if (!validReply(raw.reply, runtimeDir)) {
        return { error: `refused: ${raw.reply} isn't a tide-ssh-askpass pipe` };
    }
    if (MODES.indexOf(raw.mode) < 0) {
        return { error: `refused: unknown mode ${raw.mode}` };
    }
    if (typeof raw.title !== "string" || typeof raw.message !== "string") {
        return { error: "refused: title and message must be strings" };
    }
    for (const key of ["caller", "command", "directory", "unit"]) {
        if (raw[key] !== undefined && typeof raw[key] !== "string") {
            return { error: `refused: ${key} must be a string` };
        }
    }
    return {
        request: {
            reply: raw.reply,
            mode: raw.mode,
            title: raw.title,
            message: raw.message,
            canRemember: raw.mode === "passphrase" && raw.canRemember === true,
            caller: optionalString(raw.caller),
            command: optionalString(raw.command),
            directory: optionalString(raw.directory),
            unit: optionalString(raw.unit)
        }
    };
}

const MAX_DETAIL_CHARS = 200;

function boundDetail(value, middle) {
    if (value.length <= MAX_DETAIL_CHARS) {
        return value;
    }
    if (middle) {
        const head = Math.floor((MAX_DETAIL_CHARS - 1) / 2);
        const tail = MAX_DETAIL_CHARS - 1 - head;
        return value.slice(0, head) + "…" + value.slice(value.length - tail);
    }
    return value.slice(0, MAX_DETAIL_CHARS - 1) + "…";
}

// Returns labeled caller-detail rows to show in SshPrompt.qml.
export function details(request) {
    if (!request) {
        return [];
    }
    const rows = [];
    const caller = optionalString(request.caller);
    const command = optionalString(request.command);
    const directory = optionalString(request.directory);
    const unit = optionalString(request.unit);
    if (caller !== "") {
        rows.push({ label: "Caller", value: boundDetail(caller, false), mono: false });
    }
    if (command !== "" && command !== caller) {
        rows.push({ label: "Command", value: boundDetail(command, false), mono: true });
    }
    if (directory !== "") {
        rows.push({ label: "Directory", value: boundDetail(directory, true), mono: true });
    }
    if (unit !== "") {
        rows.push({ label: "Unit", value: boundDetail(unit, false), mono: true });
    }
    return rows;
}

export function icon(request) {
    if (!request) {
        return "dialog-password-symbolic";
    }
    return request.mode === "passphrase" ? "dialog-password-symbolic" : "security-high-symbolic";
}

export function buttons(request) {
    if (!request) {
        return [];
    }
    if (request.mode === "confirm") {
        return [
            { label: "Deny", answer: "cancel", primary: false },
            { label: "Allow", answer: "submit", primary: true }
        ];
    }
    if (request.mode === "notice") {
        return [
            { label: "Close", answer: "cancel", primary: true }
        ];
    }
    return [
        { label: "Cancel", answer: "cancel", primary: false },
        { label: "Unlock", answer: "submit", primary: true }
    ];
}

// Formats the single-line JSON answer written to the reply pipe via stdin.
export function answerLine(ok, secret, remember) {
    if (!ok) {
        return JSON.stringify({ ok: false }) + "\n";
    }
    if (secret !== undefined && secret !== null) {
        return JSON.stringify({ ok: true, secret: String(secret), remember: !!remember }) + "\n";
    }
    return JSON.stringify({ ok: true }) + "\n";
}

// Command that reads one answer line from stdin and writes it to `reply`
// without creating a regular file if the pipe is already gone. The answer
// travels over stdin, never argv.
export function answerCommand(reply) {
    return [
        "timeout",
        "5",
        "sh",
        "-c",
        'test -p "$1" && IFS= read -r line && printf "%s\\n" "$line" | dd of="$1" conv=nocreat status=none',
        "sh",
        reply
    ];
}

export function enqueue(queue, request) {
    return (queue || []).concat([request]);
}

export function removeByReply(queue, reply) {
    return (queue || []).filter(r => r.reply !== reply);
}
