pragma Singleton
pragma ComponentBehavior: Bound

import QtQuick
import Quickshell
import qs.modules.common

/**
 * Slim SoundService for standalone apps: supports file and theme sound previews
 * without scanning system sound themes or keeping QtMultimedia resident.
 */
Singleton {
    id: root

    readonly property var _extensions: ["oga", "ogg", "wav"]

    function _playPath(path: string): void {
        const clean = String(path ?? "").replace(/^file:\/\//, "").trim();
        if (!clean)
            return;
        Quickshell.execDetached([
            "sh", "-c",
            'command -v pw-play >/dev/null 2>&1 && exec pw-play "$1"; command -v paplay >/dev/null 2>&1 && exec paplay "$1"',
            "--", clean
        ]);
    }

    function previewFile(path): void {
        root._playPath(path);
    }

    function preview(themeId, events): void {
        const names = typeof events === "string" ? [events] : Array.from(events ?? []);
        const theme = String(themeId ?? Config.options?.sounds?.theme ?? "freedesktop").trim() || "freedesktop";
        const themes = theme === "freedesktop" ? [theme] : [theme, "freedesktop"];
        const candidates = [];
        for (const t of themes) {
            for (const name of names) {
                for (const ext of root._extensions)
                    candidates.push(`/usr/share/sounds/${t}/stereo/${name}.${ext}`);
            }
        }
        if (candidates.length === 0)
            return;
        Quickshell.execDetached([
            "sh", "-c",
            'for p in "$@"; do [ -r "$p" ] && { command -v pw-play >/dev/null 2>&1 && exec pw-play "$p"; command -v paplay >/dev/null 2>&1 && exec paplay "$p"; break; }; done',
            "--", ...candidates
        ]);
    }
}
