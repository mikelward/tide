import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import "lib/sshprompt.mjs" as SshPromptLib

// The SSH askpass prompt (SPEC.md §5.7), driven over IPC by tide-ssh-askpass:
// passphrase entry (with an optional "Remember in login keyring" toggle),
// ssh-add -c confirmations, and FIDO/security-key touch notices.
//
// Passphrases travel over stdin to a short-lived pipe writer (never in argv)
// and are cleared from the input field as soon as the prompt closes.
PanelWindow {
    id: root

    property var queue: []
    property var current: null
    property bool remember: false
    readonly property bool wanted: root.current !== null
    readonly property var buttons: SshPromptLib.buttons(root.current)
    readonly property var details: SshPromptLib.details(root.current)

    function openNext() {
        if (root.current !== null || root.queue.length === 0) {
            return;
        }
        const next = root.queue[0];
        root.queue = root.queue.slice(1);
        root.remember = false;
        field.text = "";
        root.current = next;
        const focused = Compositor.focusedScreen;
        if (focused) {
            screen = focused;
        }
        visible = true;
        Qt.callLater(() => {
            if (root.current && root.current.mode === "passphrase") {
                field.forceActiveFocus();
            } else {
                keys.forceActiveFocus();
            }
        });
    }

    function sendReply(replyPath, payload) {
        writer.createObject(root, {
            command: SshPromptLib.answerCommand(replyPath),
            payload: payload
        });
    }

    function finish() {
        field.text = "";
        root.remember = false;
        root.current = null;
        visible = false;
        root.openNext();
    }

    function submit() {
        if (!root.current) {
            return;
        }
        const req = root.current;
        let payload = "";
        if (req.mode === "passphrase") {
            const secret = field.text;
            const save = req.canRemember && root.remember;
            field.text = "";
            payload = SshPromptLib.answerLine(true, secret, save);
        } else {
            payload = SshPromptLib.answerLine(true);
        }
        root.sendReply(req.reply, payload);
        root.finish();
    }

    function cancel() {
        if (!root.current) {
            return;
        }
        const req = root.current;
        field.text = "";
        const ok = req.mode === "notice";
        root.sendReply(req.reply, SshPromptLib.answerLine(ok));
        root.finish();
    }

    function press(button) {
        if (!button) {
            return;
        }
        if (button.answer === "submit") {
            root.submit();
        } else {
            root.cancel();
        }
    }

    visible: false
    anchors {
        top: true
        bottom: true
        left: true
        right: true
    }
    exclusionMode: ExclusionMode.Ignore
    WlrLayershell.namespace: "tide-ssh-prompt"
    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.keyboardFocus: WlrKeyboardFocus.Exclusive
    color: Qt.rgba(0, 0, 0, 0.35)

    // `qs -c tide ipc call sshprompt ask JSON` queues a prompt and returns
    // "shown" (or "refused: ..."); `cancel REPLY` closes or drops it without
    // writing to the pipe.
    IpcHandler {
        target: "sshprompt"

        function ask(request: string): string {
            const parsed = SshPromptLib.parseRequest(request, Quickshell.env("XDG_RUNTIME_DIR"));
            if (parsed.error) {
                return parsed.error;
            }
            root.queue = SshPromptLib.enqueue(root.queue, parsed.request);
            root.openNext();
            return "shown";
        }

        function cancel(reply: string): void {
            if (root.current && root.current.reply === reply) {
                root.finish();
                return;
            }
            root.queue = SshPromptLib.removeByReply(root.queue, reply);
        }

        function shown(): string {
            return root.current ? root.current.mode : "";
        }
    }

    // Writes one JSON line via stdin to the FIFO, then destroys itself.
    Component {
        id: writer

        Process {
            id: write

            property string payload: ""
            property bool started: false

            stdinEnabled: true
            Component.onCompleted: running = true
            onStarted: {
                write.started = true;
                const text = write.payload;
                write.payload = "";
                write.write(text);
            }
            stderr: SplitParser {
                onRead: line => console.warn(`ssh prompt: answering tide-ssh-askpass: ${line}`)
            }
            onExited: (code, status) => {
                if (code !== 0) {
                    console.warn(`ssh prompt: answering tide-ssh-askpass failed (exit ${code})`);
                }
                write.destroy();
            }
            onRunningChanged: {
                if (!running && !write.started) {
                    write.payload = "";
                    console.warn("ssh prompt: couldn't start reply writer for tide-ssh-askpass");
                    write.destroy();
                }
            }
        }
    }

    MouseArea {
        anchors.fill: parent
    }

    Rectangle {
        x: Math.round((parent.width - width) / 2)
        y: Math.round((parent.height - height) / 3)
        width: 480
        height: column.implicitHeight + 40
        radius: 12
        color: Theme.surface
        border.color: Theme.edge

        MouseArea {
            anchors.fill: parent
            onClicked: {
                if (root.current && root.current.mode === "passphrase") {
                    field.forceActiveFocus();
                } else {
                    keys.forceActiveFocus();
                }
            }
        }

        Item {
            id: keys

            Keys.onReturnPressed: {
                if (root.current && root.current.mode === "confirm") {
                    root.submit();
                } else if (root.current && root.current.mode === "notice") {
                    root.cancel();
                }
            }
            Keys.onEnterPressed: {
                if (root.current && root.current.mode === "confirm") {
                    root.submit();
                } else if (root.current && root.current.mode === "notice") {
                    root.cancel();
                }
            }
            Keys.onEscapePressed: root.cancel()
        }

        Column {
            id: column

            x: 20
            y: 20
            width: parent.width - 40
            spacing: 12

            Row {
                spacing: 10

                SymbolicIcon {
                    anchors.verticalCenter: parent.verticalCenter
                    implicitWidth: 22
                    implicitHeight: 22
                    name: SshPromptLib.icon(root.current)
                    color: Theme.accent
                }

                Text {
                    anchors.verticalCenter: parent.verticalCenter
                    textFormat: Text.PlainText
                    text: root.current?.title ?? ""
                    color: Theme.fg
                    font.family: Theme.font
                    font.pixelSize: 16
                    font.weight: Font.Bold
                }
            }

            Text {
                width: parent.width
                wrapMode: Text.WordWrap
                textFormat: Text.PlainText
                text: root.current?.message ?? ""
                color: Theme.fg
                font.family: Theme.font
                font.pixelSize: 13
            }

            Rectangle {
                visible: root.details.length > 0
                width: parent.width
                height: detailsColumn.implicitHeight + 16
                radius: 8
                color: Theme.surface2

                Column {
                    id: detailsColumn

                    x: 12
                    y: 8
                    width: parent.width - 24
                    spacing: 4

                    Repeater {
                        model: root.details

                        Row {
                            id: detailRow

                            required property var modelData

                            width: detailsColumn.width
                            spacing: 8

                            Text {
                                width: 64
                                textFormat: Text.PlainText
                                text: detailRow.modelData.label
                                color: Theme.fgDim
                                font.family: Theme.font
                                font.pixelSize: 12
                            }

                            Text {
                                width: Math.max(0, detailsColumn.width - 72)
                                wrapMode: Text.WrapAnywhere
                                maximumLineCount: 3
                                elide: Text.ElideRight
                                textFormat: Text.PlainText
                                text: detailRow.modelData.value
                                color: Theme.fg
                                font.family: detailRow.modelData.mono ? Theme.monoFont : Theme.font
                                font.pixelSize: 12
                            }
                        }
                    }
                }
            }

            Rectangle {
                visible: root.current !== null && root.current.mode === "passphrase"
                width: parent.width
                height: 40
                radius: 10
                color: Theme.surface2
                border.color: field.activeFocus ? Theme.accent : "transparent"

                TextInput {
                    id: field

                    anchors.left: parent.left
                    anchors.leftMargin: 12
                    anchors.right: parent.right
                    anchors.rightMargin: 12
                    anchors.verticalCenter: parent.verticalCenter
                    clip: true
                    echoMode: TextInput.Password
                    color: Theme.fg
                    selectionColor: Theme.accentBg
                    font.family: Theme.font
                    font.pixelSize: 15

                    Keys.onReturnPressed: root.submit()
                    Keys.onEnterPressed: root.submit()
                    Keys.onEscapePressed: root.cancel()
                }
            }

            Row {
                visible: root.current !== null && root.current.canRemember === true
                spacing: 8

                Rectangle {
                    anchors.verticalCenter: parent.verticalCenter
                    width: 18
                    height: 18
                    radius: 5
                    color: root.remember ? Theme.accentBg : "transparent"
                    border.color: root.remember ? "transparent" : Theme.edge

                    SymbolicIcon {
                        visible: root.remember
                        anchors.centerIn: parent
                        implicitWidth: 14
                        implicitHeight: 14
                        name: "object-select-symbolic"
                        color: Theme.accentFg
                    }
                }

                Text {
                    anchors.verticalCenter: parent.verticalCenter
                    textFormat: Text.PlainText
                    text: "Remember passphrase in login keyring"
                    color: Theme.fg
                    font.family: Theme.font
                    font.pixelSize: 13
                }

                TapHandler {
                    onTapped: root.remember = !root.remember
                }
            }

            Row {
                anchors.right: parent.right
                spacing: 8

                Repeater {
                    model: root.buttons

                    Rectangle {
                        required property var modelData

                        width: buttonLabel.implicitWidth + 28
                        height: 32
                        radius: 8
                        color: modelData.primary ? Theme.accentBg : hover.hovered ? Theme.surface2 : "transparent"
                        border.color: modelData.primary ? "transparent" : Theme.edge

                        HoverHandler {
                            id: hover
                        }

                        TapHandler {
                            onTapped: root.press(parent.modelData)
                        }

                        Text {
                            id: buttonLabel

                            anchors.centerIn: parent
                            textFormat: Text.PlainText
                            text: parent.modelData.label
                            color: parent.modelData.primary ? Theme.accentFg : Theme.fg
                            font.family: Theme.font
                            font.pixelSize: 13
                            font.weight: Font.DemiBold
                        }
                    }
                }
            }
        }
    }
}
