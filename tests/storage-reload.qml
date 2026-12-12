import QtQuick
import Quickshell
import Quickshell.Io
import "./plugin" as Seed
ShellRoot {
    id: root
    property var widget: null
    property var popout: null
    property int phase: 0
    property string result: ""
    property int code: 0
    function load(revision) {
        const c = Qt.createComponent(Quickshell.env("PLUGIN_URL") + "/" + (revision === 1 ? "StorageMonitorWidget.qml" : Quickshell.env("NEW_COMPONENT")) + "?revision=" + revision);
        if (c.status !== Component.Ready) throw new Error(c.errorString());
        widget = c.createObject(root);
        if (!widget) throw new Error("widget failed");
        popout = widget.popoutContent.createObject(root, {visible: false});
        if (!popout) throw new Error("popout failed");
    }
    Process {
        id: swap
        command: ["ln", "-sfn", Quickshell.env("NEW_SOURCE"), Quickshell.env("LINK_PATH")]
        onExited: {
            try { root.load(2); root.phase = 2; }
            catch (e) { root.result = "FAIL: " + e; root.code = 1; report.running = true; }
        }
    }
    Process {
        id: report
        command: ["sh", "-c", 'printf "%s" "$1" > "$2"', "report", root.result, Quickshell.env("RESULT_PATH")]
        onExited: Qt.exit(root.code)
    }
    Component.onCompleted: {
        // Exercise plugin reload in this engine, without a full shell auto-reload.
        Quickshell.watchFiles = false;
        try { load(1); phase = 1; }
        catch (e) { result = "FAIL: " + e; code = 1; report.running = true; }
    }
    Timer {
        interval: 500
        repeat: true
        running: true
        onTriggered: {
            if (root.phase === 1) {
                root.popout.destroy(); root.widget.destroy();
                root.phase = 0; swap.running = true;
            } else if (root.phase === 2) {
                if (root.widget.storage.probing) return;
                if (!root.popout || !root.widget) throw new Error("missing instance");
                const same = root.popout.storage === root.widget.storage;
                const modern = root.popout.pendingVerb !== undefined;
                const parts = root.popout.storage.partitions;
                const roots = parts.filter(p => p.name === "system-root");
                const safe = roots.length === 1 && roots[0].mounted && !roots[0].manageable && !roots[0].canPowerOff;
                const visible = root.popout.storage.visiblePartitions.filter(p => root.popout.storage.showUnmounted || p.mounted);
                const groups = new Set(visible.filter(p => p.canPowerOff).map(p => p.physicalGroup));
                const buttons = visible.filter(p => root.popout.isPowerOffRepresentative(p));
                const grouped = buttons.length === ((Quickshell.env("EXPECT_ACTIONS") === "1") ? groups.size : 0);
                const ok = same && modern && safe && grouped && root.popout.storage.actionsAvailable === (Quickshell.env("EXPECT_ACTIONS") === "1");
                root.result = JSON.stringify({ok: ok, sameSingleton: same, modernPopout: modern, safeRoot: safe, powerOffButtons: buttons.length, grouped: grouped, partitions: parts.map(p => ({name:p.name, mounted:p.mounted, manageable:p.manageable, canPowerOff:p.canPowerOff}))});
                root.code = ok ? 0 : 1;
                root.phase = 3; report.running = true;
            }
        }
    }
}
