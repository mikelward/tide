import { describe, it } from "node:test";
import assert from "node:assert/strict";
import {
    validReply,
    parseRequest,
    details,
    icon,
    buttons,
    answerLine,
    answerCommand,
    enqueue,
    removeByReply
} from "./sshprompt.mjs";

describe("sshprompt", () => {
    const rt = "/run/user/1000";

    it("validReply accepts only tide-ssh-askpass pipes inside XDG_RUNTIME_DIR", () => {
        assert.equal(validReply("/run/user/1000/tide-ssh-askpass.abcd1234", rt), true);
        assert.equal(validReply("/run/user/1000/tide-ssh-askpass.abcd1234", rt + "/"), true);
        assert.equal(validReply("/run/user/1000/tide-ssh-askpass.", rt), false);
        assert.equal(validReply("/run/user/1000/tide-ssh-askpass.ab/cd", rt), false);
        assert.equal(validReply("/run/user/1000/tide-ssh-askpass.../../etc/passwd", rt), false);
        assert.equal(validReply("/tmp/tide-ssh-askpass.abcd", rt), false);
        assert.equal(validReply("/run/user/1000/tide-ssh-askpass.abcd", ""), false);
    });

    it("parseRequest validates JSON, mode, reply path, remember flag and caller metadata", () => {
        const ok = parseRequest(JSON.stringify({
            reply: "/run/user/1000/tide-ssh-askpass.01ab",
            mode: "passphrase",
            title: "SSH key passphrase",
            message: "Enter passphrase for /home/user/.ssh/id_ed25519:",
            canRemember: true
        }), rt);
        assert.equal(ok.error, undefined);
        assert.deepEqual(ok.request, {
            reply: "/run/user/1000/tide-ssh-askpass.01ab",
            mode: "passphrase",
            title: "SSH key passphrase",
            message: "Enter passphrase for /home/user/.ssh/id_ed25519:",
            canRemember: true,
            caller: "",
            command: "",
            directory: "",
            unit: ""
        });

        const withCaller = parseRequest(JSON.stringify({
            reply: "/run/user/1000/tide-ssh-askpass.01ab",
            mode: "passphrase",
            title: "SSH authentication",
            message: "git@github.com's password:",
            caller: "git fetch → ssh",
            command: "ssh git@github.com",
            directory: "~/src/repo",
            unit: "app-term.scope"
        }), rt);
        assert.equal(withCaller.error, undefined);
        assert.equal(withCaller.request.caller, "git fetch → ssh");
        assert.equal(withCaller.request.command, "ssh git@github.com");
        assert.equal(withCaller.request.directory, "~/src/repo");
        assert.equal(withCaller.request.unit, "app-term.scope");

        // confirm mode forces canRemember off even if caller sent true.
        const confirm = parseRequest(JSON.stringify({
            reply: "/run/user/1000/tide-ssh-askpass.01ab",
            mode: "confirm",
            title: "SSH confirmation",
            message: "Allow use of key?",
            canRemember: true
        }), rt);
        assert.equal(confirm.request.canRemember, false);

        assert.match(parseRequest("not json", rt).error, /JSON/);
        assert.match(parseRequest(JSON.stringify({
            reply: "/tmp/evil",
            mode: "passphrase",
            title: "t",
            message: "m"
        }), rt).error, /tide-ssh-askpass pipe/);
        assert.match(parseRequest(JSON.stringify({
            reply: "/run/user/1000/tide-ssh-askpass.01ab",
            mode: "bogus",
            title: "t",
            message: "m"
        }), rt).error, /unknown mode/);
        assert.match(parseRequest(JSON.stringify({
            reply: "/run/user/1000/tide-ssh-askpass.01ab",
            mode: "passphrase",
            title: "t",
            message: "m",
            caller: 42
        }), rt).error, /caller must be a string/);
    });

    it("details formats non-empty caller rows and omits redundant command", () => {
        assert.deepEqual(details(null), []);
        assert.deepEqual(details({ caller: "", command: "", directory: "", unit: "" }), []);
        assert.deepEqual(details({
            caller: "git fetch → ssh",
            command: "ssh git@github.com",
            directory: "~/src/repo",
            unit: "app-term.scope"
        }), [
            { label: "Caller", value: "git fetch → ssh", mono: false },
            { label: "Command", value: "ssh git@github.com", mono: true },
            { label: "Directory", value: "~/src/repo", mono: true },
            { label: "Unit", value: "app-term.scope", mono: true }
        ]);
        assert.deepEqual(details({
            caller: "ssh",
            command: "ssh",
            directory: "",
            unit: ""
        }), [
            { label: "Caller", value: "ssh", mono: false }
        ]);

        const deepDir = "~/" + "subdir/".repeat(60) + "leaf-repo";
        const bounded = details({
            caller: "a".repeat(300),
            command: "",
            directory: deepDir,
            unit: ""
        });
        assert.equal(bounded[0].value.length, 200);
        assert.ok(bounded[0].value.endsWith("…"));
        assert.equal(bounded[1].value.length, 200);
        assert.ok(bounded[1].value.startsWith("~/"));
        assert.ok(bounded[1].value.includes("…"));
        assert.ok(bounded[1].value.endsWith("/leaf-repo"));
    });

    it("picks icons and buttons per mode", () => {
        assert.equal(icon({ mode: "passphrase" }), "dialog-password-symbolic");
        assert.equal(icon({ mode: "confirm" }), "security-high-symbolic");
        assert.equal(icon({ mode: "notice" }), "security-high-symbolic");

        assert.deepEqual(buttons({ mode: "passphrase" }).map(b => b.label), ["Cancel", "Unlock"]);
        assert.deepEqual(buttons({ mode: "confirm" }).map(b => b.label), ["Deny", "Allow"]);
        assert.deepEqual(buttons({ mode: "notice" }).map(b => b.label), ["Close"]);
    });

    it("formats answers and keeps secrets out of answerCommand argv", () => {
        assert.equal(answerLine(false), '{"ok":false}\n');
        assert.equal(answerLine(true), '{"ok":true}\n');
        assert.equal(answerLine(true, "pw", true), '{"ok":true,"secret":"pw","remember":true}\n');

        const cmd = answerCommand("/run/user/1000/tide-ssh-askpass.01ab");
        assert.equal(cmd[0], "timeout");
        assert.equal(cmd[cmd.length - 1], "/run/user/1000/tide-ssh-askpass.01ab");
        assert.ok(cmd.join(" ").includes("conv=nocreat"));
        assert.ok(cmd.join(" ").includes("test -p"));
    });

    it("queues and cancels requests by reply path", () => {
        const a = { reply: "/run/user/1000/tide-ssh-askpass.a" };
        const b = { reply: "/run/user/1000/tide-ssh-askpass.b" };
        let q = enqueue([], a);
        q = enqueue(q, b);
        assert.deepEqual(q, [a, b]);
        q = removeByReply(q, a.reply);
        assert.deepEqual(q, [b]);
    });
});
