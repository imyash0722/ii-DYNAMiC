pragma Singleton
pragma ComponentBehavior: Bound

import QtQuick
import Quickshell
import qs.modules.common

/**
 * Slim DictationService IPC bridge for standalone apps.
 * Forwards voice dictation toggles to the main shell (`qs -c ii`).
 */
Singleton {
    id: root

    readonly property bool enabled: Config.options?.dictation?.enabled ?? false
    property bool recording: false
    property bool busy: false
    property bool available: true

    function toggle(): void {
        root.recording = !root.recording;
        Quickshell.execDetached(["qs", "-c", "ii", "ipc", "call", "notes", "toggleDictation"]);
    }
}
