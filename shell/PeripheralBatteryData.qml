pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Services.UPower
import "lib/peripherals.mjs" as Peripherals

// Battery-reporting peripherals from UPower (`UPower.devices`, SPEC.md §7.4,
// §16): exposes the normalized list for the bar, battery popover and Power
// settings page, and sends desktop notifications once per discharge cycle when
// a peripheral reaches 20% (normal) or 10% (critical).
Singleton {
    id: root

    // Normalized peripheral batteries, updated live as UPower adds, removes or
    // updates devices.
    readonly property var devices: Peripherals.peripheralDevices((UPower.devices?.values ?? []).map(d => ({
        nativePath: d.nativePath,
        model: d.model,
        type: d.type,
        powerSupply: d.powerSupply,
        percentage: d.percentage,
        state: d.state,
        ready: d.ready,
    })))

    property var alertState: Peripherals.NO_ALERTS
    // Waits until PersistentProperties.onLoaded restores persisted state
    // (Quickshell emits loaded() on both cold start and after copying
    // properties on reload, src/core/persistentprops.cpp), so a reload
    // doesn't repeat alerts already sent.
    property bool started: false

    // Names the singleton, so it's made as the shell starts (shell.qml).
    function load() {
    }

    // Delivered alerts survive a shell reload, kept as JSON text so Qt can
    // carry it across QML engines (shell/lib/persist_test.mjs).
    PersistentProperties {
        id: kept

        reloadableId: "tide-peripheral-battery"

        property string toldJson: "{}"

        onLoaded: {
            root.alertState = Peripherals.restore(root.alertState, kept.toldJson, m => console.warn(m));
            root.started = true;
            root.check();
        }
    }

    function check() {
        if (!root.started) {
            return;
        }
        const next = Peripherals.evaluate(root.alertState, root.devices);
        root.alertState = next.state;
        kept.toldJson = Peripherals.serializeTold(root.alertState.told);
        for (const alert of next.alerts) {
            root.notify(alert);
        }
        if (Peripherals.pending(root.alertState, root.devices)) {
            resend.start();
        }
    }

    function notify(alert) {
        Launcher.run(Peripherals.notifyCommand(alert), ok => {
            if (!ok) {
                console.warn(`tide: couldn't send low-battery alert for ${alert.device.name}; trying again in 30 s`);
            }
            root.alertState = Peripherals.sent(root.alertState, alert.id, alert.level, ok);
            if (ok) {
                kept.toldJson = Peripherals.serializeTold(root.alertState.told);
            }
            if (Peripherals.pending(root.alertState, root.devices)) {
                resend.start();
            }
        });
    }

    onDevicesChanged: root.check()

    // Retries an alert whose notify-send failed (e.g. at login, before the
    // notification server is up), for as long as the device stays low.
    Timer {
        id: resend

        interval: 30 * 1000
        onTriggered: root.check()
    }
}
