pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Services.Notifications
import "lib/history.mjs" as History
import "lib/mute.mjs" as Mute
import "lib/notifications.mjs" as Notes
import "lib/presenter.mjs" as Presenter

// The notification server (SPEC.md §9), its popup queue, and each popup's
// countdown. The countdowns live here rather than in the popups, so there's
// one per notification whichever monitor draws it.
Singleton {
    id: root

    // The notifications with a popup, shown or waiting, oldest first.
    property var queue: []
    // The notifications whose popup has gone (timed out, or held for Do not
    // disturb or a share) but which stay live for the center (Notes.rest),
    // oldest first. A config reload carries them over as live ones, so
    // their ids are kept to tell them from popups: added as one rests and
    // dropped as one leaves, rather than copied from `resting`, which starts
    // empty after a reload while the carried ones are still arriving.
    property var resting: []

    // Kept as JSON text: PersistentProperties copies each
    // property from the old engine's object to the new one's, and a JS
    // object can't cross engines (Qt: "JSValue can't be reassigned to
    // another engine"), so it read undefined after a reload.
    PersistentProperties {
        id: restingState

        reloadableId: "tide-resting"

        property string idsJson: "[]"
    }

    // The resting notifications' ids, as kept across reloads.
    readonly property var restingIds: JSON.parse(restingState.idsJson)

    function setResting(next) {
        const gone = new Set(root.resting.filter(n => !next.includes(n)).map(n => n.id));
        const added = next.filter(n => !root.resting.includes(n)).map(n => n.id);
        restingState.idsJson = JSON.stringify([...root.restingIds.filter(id => !gone.has(id) && !added.includes(id)), ...added]);
        root.resting = next;
    }

    // A popup that goes rests rather than closing, and a resting one whose
    // center entry has already gone (a transient one has none) is released.
    function rest(notification) {
        const next = Notes.rest(root.queue, root.resting, notification);
        root.queue = next.queue;
        root.setResting(next.resting);
        root.release();
    }

    // Releases each resting notification the center has let go of
    // (Notes.unkept). Expiring, rather than dismissing, keeps its bar marks,
    // as its popup running out of time did. Closing takes it out of
    // `resting` (onNotification).
    function release() {
        for (const n of Notes.unkept(root.resting, HistoryData.entries.map(e => e.key), HistoryData.keyOf)) {
            n.expire();
        }
    }

    Connections {
        target: HistoryData

        function onEntriesChanged() {
            root.release();
        }
    }
    // Countdowns of the shown ones (shell/lib/notifications.mjs), by id.
    property var countdowns: ({})
    // Reply text being typed, by id, so it survives its popup moving to
    // another monitor as focus does.
    property var drafts: ({})

    // Do not disturb (§9), set from the center, the bell or IPC. While it's
    // on, a notification gets no popup unless it's a system sender's
    // critical one and the Notifications page lets those through
    // (Notes.passesDnd); it still goes to the history and
    // marks its app's windows. It's kept across config reloads. Presenter
    // mode holds it on too (PresenterData), over your own toggle (`ownDnd`).
    readonly property bool dnd: dndState.on || PresenterData.on
    readonly property bool ownDnd: dndState.on
    // Popups are held for Do not disturb, or while a screen is shared
    // (ShareData). The same rule decides what gets through either way.
    readonly property bool quiet: root.dnd || ShareData.holdingPopups

    onQuietChanged: root.holdForDnd()
    // Do not disturb starting during a share leaves `quiet` as it was, but
    // can hold a critical the share let through (criticalsBreakThrough).
    onDndChanged: root.holdForDnd()

    PersistentProperties {
        id: dndState

        reloadableId: "tide-dnd"

        property bool on: false
    }

    // Turning it off while presenting ends presenter mode
    // (Presenter.dndSet).
    function setDnd(on) {
        PresenterData.apply(Presenter.dndSet(PresenterData.parts(), on));
    }

    // Your own toggle, for PresenterData.apply. The schedule leaves one
    // you've set (NotificationSettingsData).
    function setOwnDnd(on) {
        const was = dndState.on;
        dndState.on = on;
        NotificationSettingsData.ownChanged(was, on);
    }

    // The Notifications page's schedule turning it on or off as a window
    // starts or ends (shell/lib/dnd.mjs).
    function setScheduledDnd(on) {
        dndState.on = on;
    }

    // Takes down every popup, shown or waiting, that Do not disturb or a
    // screen share holds as things stand (Notes.heldByDnd). It runs whenever
    // the answer could change: either starting, an arrival, an update. It
    // rests, as a popup timing out does, keeping its history entry, its
    // marks and its actions.
    function holdForDnd() {
        // "Critical alerts break through" is Do not disturb's; a share
        // holds by its own rule.
        const breakThrough = !root.dnd || NotificationSettingsData.settings.criticalsBreakThrough;
        const held = Notes.heldByDnd(root.queue, root.quiet, root.urgency, breakThrough);
        if (ShareData.holdingPopups) {
            ShareData.counted(held.length);
        }
        for (const n of held) {
            root.rest(n);
        }
    }

    readonly property var urgency: ({
            Low: NotificationUrgency.Low,
            Normal: NotificationUrgency.Normal,
            Critical: NotificationUrgency.Critical
        })
    readonly property var closeReason: ({
            Expired: NotificationCloseReason.Expired,
            Dismissed: NotificationCloseReason.Dismissed,
            CloseRequested: NotificationCloseReason.CloseRequested
        })

    // The shell owns org.freedesktop.Notifications by default (SPEC.md §9),
    // feeding popups, history, and workspace urgency marks. TIDE_NOTIFICATIONS=0
    // leaves the name to swaync.
    readonly property bool enabled: Quickshell.env("TIDE_NOTIFICATIONS") !== "0"

    // A popup's time starts when it shows, not when it's queued; one that
    // has gone loses its countdown.
    onQueueChanged: root.track()

    // Popups show only on the focused monitor (NotificationPopups), so
    // while there's none (at startup, or as monitors change) nothing is on
    // screen, and every countdown is held as "unseen" rather than running
    // out on a popup nobody saw.
    readonly property bool onScreen: Compositor.focusedMonitorName !== ""

    onOnScreenChanged: root.track()

    function track() {
        const now = Date.now();
        const next = {};
        for (const n of Notes.shown(root.queue)) {
            const c = root.countdowns[n.id] ?? Notes.countdown(Notes.timeoutFor(n.urgency, root.urgency), now);
            next[n.id] = root.onScreen ? Notes.release(c, "unseen", now) : Notes.hold(c, "unseen", now);
        }
        root.countdowns = next;
        root.schedule();
    }

    // Held by `source` ("popup" while hovered, "draft" while a reply is
    // unsent, "click" while a click's grant is recorded, "unseen" while no monitor can show
    // it); once every source lets go, it resumes.
    function hold(notification, source, held) {
        const c = root.countdowns[notification.id];
        if (!c) {
            return;
        }
        const now = Date.now();
        root.countdowns = Object.assign({}, root.countdowns, {
            [notification.id]: held ? Notes.hold(c, source, now) : Notes.release(c, source, now)
        });
        root.schedule();
    }

    // An update in place (replaces_id) gets its full time again, keeping
    // any hold.
    function restart(notification) {
        const c = root.countdowns[notification.id];
        if (!c) {
            return;
        }
        root.countdowns = Object.assign({}, root.countdowns, {
            [notification.id]: Notes.restarted(c, Notes.timeoutFor(notification.urgency, root.urgency), Date.now())
        });
        root.schedule();
    }

    // Runs an action after granting focus to the app that sent it, so the
    // window the app activates comes up (§9, §14.3). The click holds its
    // time only while the grant is recorded: a resident notification stays
    // after its action, and its time runs again. Here rather than in the
    // popup, which may be gone by the time the grant is.
    // Whether `notification`'s app or site is muted (SPEC.md §9, Muted
    // apps): it doesn't pop up, and marks nothing, but is kept in the
    // history all the same. A system sender's never is.
    function isMuted(notification) {
        return Mute.noteMuted(root.senderOf(notification), WorkspacesData.muted);
    }

    // What a notification is muted by, kept with its marks (MarkData).
    function senderOf(notification) {
        return Mute.noteOf(notification.desktopEntry, notification.appName, Notes.originText(notification));
    }

    // Muting an app takes down its popups, shown or still queued, as if
    // they'd timed out: they stay live, for the center.
    // A notification arriving (`update` false) or updated in place (`update`
    // true): Notes.ingest runs both through one path, in one fixed order,
    // with this as its hands. Its close cleanup is connected before this,
    // once, in onNotification.
    function ingest(notification, update) {
        Notes.ingest(notification, update, root.ingestDeps());
    }

    // What Notes.ingest and Notes.restMuted act through: the queue and
    // resting lists, the history, the marks, and resting by rest(), the
    // timed-out popup's path, which releases what the center doesn't keep.
    function ingestDeps() {
        return {
            queue: () => root.queue,
            resting: () => root.resting,
            setQueue: q => root.queue = q,
            setResting: r => root.setResting(r),
            isMuted: n => root.isMuted(n),
            // One that was resting before a config reload goes on resting,
            // rather than popping up again.
            wasResting: n => n.lastGeneration && root.restingIds.includes(n.id),
            // One carried over a config reload already marked its windows when
            // it first arrived; its standing marks persist in MarkData.
            wasCarried: n => n.lastGeneration === true,
            restart: n => root.restart(n),
            // One carried over a config reload is usually in the history
            // already.
            record: (n, replaced) => replaced === undefined
                ? HistoryData.record(n)
                : HistoryData.record(n, replaced?.id, n.lastGeneration),
            mark: (n, replaced) => {
                const target = Notes.targetWindows(n, MarkData.windows, TabsData.browsers);
                if (target) {
                    MarkData.notified(n.id, target.apps, replaced?.id, root.senderOf(n), target.addresses);
                }
            },
            rest: n => root.rest(n),
            holdForDnd: () => root.holdForDnd()
        };
    }

    function restMuted() {
        Notes.restMuted(root.ingestDeps());
    }

    Connections {
        target: WorkspacesData

        function onMutedChanged() {
            root.restMuted();
        }
    }

    function run(notification, action) {
        // Clicking it is attending to it, so its marks go now (§14.4),
        // whether or not a resident notification stays after its action.
        MarkData.dismissed(notification.id);
        const apps = Notes.targetApps(notification, MarkData.windows);
        if (!apps) {
            action.invoke();
            return;
        }
        root.hold(notification, "click", true);
        Launcher.grant(apps, () => {
            // It may have gone meanwhile: closed by its app, or replaced. A
            // resting one is still live (a click on its center entry).
            if (Notes.isLive(root.queue, root.resting, notification)) {
                root.hold(notification, "click", false);
                action.invoke();
            }
        });
    }

    // A click on an entry in the center (§9): while the notification is
    // still live, shown or resting, what a click on its popup does (its
    // default action, or a dismissal when it has none); otherwise the
    // browser window holding its site's tab or its app's most recent
    // window, through the focus guard (`tide focus`), since a notification
    // that has gone took its actions with it.
    function openEntry(entry) {
        const mine = n => HistoryData.keyOf(n.id) === entry.key;
        const live = root.queue.find(mine) ?? root.resting.find(mine) ?? null;
        const target = History.clickTarget(entry, live, Notes.defaultAction, MarkData.windows, TabsData.browsers);
        if (target?.action) {
            root.run(live, target.action);
        } else if (target?.dismiss) {
            live.dismiss();
        } else if (target?.address) {
            if (target.restoreTo !== null) {
                Compositor.moveWindowTo(target.address, target.restoreTo, "a notification center click");
            } else {
                Compositor.focusWindow(target.address, "a notification center click");
            }
        } else if (target?.apps) {
            Launcher.run(["tide", "focus"].concat(target.apps), null);
        } else {
            console.warn("tide: notification center: the entry names no app, so the click brings nothing up");
        }
    }

    // A reply being typed holds the countdown as "draft" until it's sent
    // or emptied, whichever monitor shows the popup and wherever the
    // pointer or keyboard focus has gone.
    function setDraft(notification, text) {
        if ((root.drafts[notification.id] ?? "") !== text) {
            root.drafts = Notes.withDraft(root.drafts, notification.id, text);
            root.hold(notification, "draft", text !== "");
        }
    }

    function schedule() {
        const next = Notes.nextDeadline(Object.values(root.countdowns));
        if (next === null) {
            tick.stop();
            return;
        }
        tick.interval = Math.max(1, next - Date.now());
        tick.restart();
    }

    Timer {
        id: tick

        onTriggered: {
            const now = Date.now();
            // Its popup goes, and the notification rests (Notes.rest).
            for (const n of Notes.shown(root.queue)) {
                const c = root.countdowns[n.id];
                if (c && Notes.due(c, now)) {
                    root.rest(n);
                }
            }
            root.schedule();
        }
    }

    LazyLoader {
        active: root.enabled

        NotificationServer {
            // What §9 advertises. Chrome sends native notifications only
            // with body and actions, and actions are off by default.
            // Persistence is real: a popup that times out leaves the
            // notification resting, still live, until the center lets its
            // entry go, so an app that leaves keeping its notifications to
            // the server finds them there.
            bodySupported: true
            bodyMarkupSupported: true
            actionsSupported: true
            imageSupported: true
            persistenceSupported: true
            inlineReplySupported: true
            // Chrome then names a web notification's site in a hint
            // rather than in its body, so a click and the bar's marks can
            // go to that site's `--app` window (§14.4, Notes.targetApps).
            extraHints: [Notes.ORIGIN_HINT]

            onNotification: notification => {
                notification.tracked = true;
                const id = notification.id;
                // However it goes (dismissed, expired, invoked, closed by
                // its app, or replaced), its popup goes with it. Connected
                // first, once, before ingest() can close it: a muted
                // transient one is released as it's ingested, since it has
                // no history entry (release()), and its close must still
                // clear it from `resting`. Its marks go too, unless it only
                // ran out of time.
                notification.closed.connect(reason => {
                    root.queue = Notes.leave(root.queue, notification);
                    root.setResting(Notes.leave(root.resting, notification));
                    root.drafts = Notes.withDraft(root.drafts, id, "");
                    if (Notes.clearsMarks(reason, root.closeReason)) {
                        MarkData.dismissed(id);
                    }
                });
                root.ingest(notification, false);
                // Quickshell has no signal for a replaces_id update as such,
                // only one per property that changed, so any of them counts.
                // (A resend identical to the last changes nothing it can see.)
                // An update is news, so it marks again.
                for (const changed of [notification.appNameChanged, notification.appIconChanged, notification.summaryChanged, notification.bodyChanged, notification.urgencyChanged, notification.actionsChanged, notification.imageChanged, notification.hintsChanged, notification.desktopEntryChanged, notification.expireTimeoutChanged]) {
                    changed.connect(() => root.ingest(notification, true));
                }
                // An update that takes the reply field away drops its draft,
                // and with it the draft's hold.
                notification.hasInlineReplyChanged.connect(() => root.setDraft(notification, Notes.replyDraft(root.drafts, notification.id, notification.hasInlineReply)));
            }
        }
    }
}
