import unittest
from pathlib import Path

DOTS_II = Path(__file__).resolve().parents[2]
MODS = DOTS_II / "modules"


class LazyModuleAndTrayUiContractTests(unittest.TestCase):
    def test_lazy_loaded_widget_and_dialog_subdirs_have_qmldir(self):
        required_dirs = [
            MODS / "common" / "quickToggles" / "androidStyle" / "battery",
            MODS / "common" / "quickToggles" / "androidStyle" / "calendar",
            MODS / "common" / "quickToggles" / "androidStyle" / "media",
            MODS / "common" / "quickToggles" / "androidStyle" / "resources",
            MODS / "common" / "quickToggles" / "androidStyle" / "sports",
            MODS / "common" / "quickToggles" / "androidStyle" / "weather",
            MODS / "common" / "quickToggleDialogs" / "bluetoothDevices",
            MODS / "common" / "quickToggleDialogs" / "kdeConnect",
            MODS / "common" / "quickToggleDialogs" / "screenShader",
            MODS / "common" / "quickToggleDialogs" / "tailscale",
            MODS / "common" / "quickToggleDialogs" / "volumeMixer",
            MODS / "common" / "quickToggleDialogs" / "vpn",
            MODS / "common" / "quickToggleDialogs" / "wifiNetworks",
            MODS / "ii" / "dynamicIsland" / "activities" / "teleprompter",
        ]
        for d in required_dirs:
            qmldir = d / "qmldir"
            self.assertTrue(qmldir.is_file(), f"Missing qmldir in {d}")
            txt = qmldir.read_text(encoding="utf-8")
            rel_mod = "qs." + ".".join(d.relative_to(DOTS_II).parts)
            self.assertIn(f"module {rel_mod}", txt)
            for qml in d.glob("*.qml"):
                self.assertIn(f"{qml.stem} 1.0 {qml.name}", txt)

    def test_system_tray_pill_shows_overlapping_icons_instead_of_chevron(self):
        pill = (MODS / "common" / "widgets" / "SystemTrayPill.qml").read_text(encoding="utf-8")
        self.assertNotIn('"chevron_right"', pill)
        self.assertIn("pill.visibleTrayItems", pill)
        self.assertIn("-pill.iconOverlap", pill)
        self.assertIn("badgeCutoutColor", pill)
        self.assertIn("pill.overflowCount", pill)

    def test_tablet_tray_menu_uses_expressive_grouped_pills(self):
        dialog = (MODS / "tablet" / "sidebarDashboard" / "TabletTrayDialog.qml").read_text(encoding="utf-8")
        self.assertIn("expressive: true", dialog)
        menu = (MODS / "common" / "tray" / "SysTrayMenu.qml").read_text(encoding="utf-8")
        self.assertIn("property bool expressive: false", menu)
        self.assertIn("EditPanelRow", menu)
        self.assertIn("expressiveGroups", menu)
        self.assertIn("amoledBackground", menu)
        self.assertIn("expressiveCardColor", menu)
        self.assertIn("expressiveRowHighlightColor", menu)
        self.assertIn("expressiveRowPressedColor", menu)
        self.assertIn("border.width: (root.expressive || root.dense) ? 0 : 1", menu)
        self.assertIn("idleColor: root.expressiveRowColor", menu)
        self.assertIn("expressiveIcon: true", menu)
        self.assertIn("expressiveSymbolFor", menu)
        row = (MODS / "ii" / "editMode" / "EditPanelRow.qml").read_text(encoding="utf-8")
        self.assertIn("MaterialShape {", row)
        self.assertIn("property bool expressiveIcon: false", row)
        self.assertIn("expressiveBadgeShape.pivotX", row)

        sym = (MODS / "common" / "widgets" / "MaterialSymbol.qml").read_text(encoding="utf-8")
        self.assertIn("verticalAlignment: Text.AlignVCenter", sym)

    def test_qylock_sddm_replaces_greetd_and_keeps_builtin_lockscreen(self):
        for rel in ("ii/lock", "common/panels/lock"):
            qmldir = MODS / rel / "qmldir"
            self.assertTrue(qmldir.is_file(), f"Missing qmldir in {rel}")
        lock_cfg = (MODS / "settings" / "configs" / "LockScreenConfig.qml").read_text(encoding="utf-8")
        self.assertNotIn("LoginScreenCard {", lock_cfg)
        self.assertNotIn("useQylock", lock_cfg)
        self.assertIn('pageId: "loginScreen"', lock_cfg)
        self.assertFalse((MODS / "settings" / "configs" / "lockscreen" / "LoginScreenCard.qml").exists())

        registry = (MODS / "common" / "SettingsPageRegistry.qml").read_text(encoding="utf-8")
        self.assertIn('"id": "loginScreen"', registry)
        self.assertIn("modules/settings/configs/LoginScreenConfig.qml", registry)

        login_cfg = (MODS / "settings" / "configs" / "LoginScreenConfig.qml").read_text(encoding="utf-8")
        self.assertIn("scripts/lock/qylock.sh", login_cfg)
        self.assertIn("presetDetails", login_cfg)
        self.assertIn("install-sddm", login_cfg)
        self.assertNotIn("set-lock", login_cfg)
        self.assertNotIn("sync-greeter.sh", login_cfg)

        cfg = (MODS / "common" / "Config.qml").read_text(encoding="utf-8")
        self.assertNotIn("property bool useQylock", cfg)
        self.assertNotIn("greeterSyncTimer", cfg)
        self.assertNotIn("property JsonObject loginScreen:", cfg)

        switchwall = (DOTS_II / "scripts" / "colors" / "switchwall.sh").read_text(encoding="utf-8")
        self.assertNotIn("sync-greeter.sh", switchwall)

        qylock_sh = (DOTS_II / "scripts" / "lock" / "qylock.sh").read_text(encoding="utf-8")
        self.assertIn("Darkkal44/qylock.git", qylock_sh)
        self.assertIn("material-you-dark", qylock_sh)
        self.assertIn("systemctl enable sddm.service", qylock_sh)
        self.assertNotIn("quickshell-lockscreen", qylock_sh.split("#!/usr/bin/env bash")[1].replace("Does not alter the in-session lockscreen", ""))


if __name__ == "__main__":
    unittest.main()
