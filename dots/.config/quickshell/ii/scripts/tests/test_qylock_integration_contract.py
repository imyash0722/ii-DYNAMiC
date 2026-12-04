#!/usr/bin/env python3
"""Contract and functional tests for Qylock SDDM integration without touching in-session lockscreen."""

import json
import os
import subprocess
import tempfile
import unittest
from pathlib import Path

TESTS_DIR = Path(__file__).resolve().parent
DOTS_II = TESTS_DIR.parents[1]
REPO_ROOT = DOTS_II.parents[3]
QYLOCK_SH = DOTS_II / "scripts" / "lock" / "qylock.sh"
SETUP_SH = REPO_ROOT / "setup-ii-p3drovfx.sh"


def make_fake_qylock_repo(repo_dir: Path) -> None:
    (repo_dir / "themes" / "material-you-dark").mkdir(parents=True)
    (repo_dir / "themes" / "material-you-dark" / "Main.qml").write_text("import QtQuick\nItem {}\n")
    (repo_dir / "themes" / "material-you-dark" / "preview.jpg").write_bytes(b"jpg")
    (repo_dir / "themes" / "material-you-dark" / "metadata.desktop").write_text(
        "[SddmGreeterTheme]\nDescription=Material You Dark theme\n"
    )
    (repo_dir / "themes" / "clockwork" / "orbital").mkdir(parents=True)
    (repo_dir / "themes" / "clockwork" / "orbital" / "Main.qml").write_text("import QtQuick\nItem {}\n")
    (repo_dir / "themes" / "clockwork" / "orbital" / "bg.mp4").write_bytes(b"mp4")
    (repo_dir / "themes" / "clockwork" / "orbital" / "font").mkdir(parents=True)
    (repo_dir / "themes" / "clockwork" / "orbital" / "font" / "Display.ttf").write_bytes(b"ttf")


class QylockSddmContractTests(unittest.TestCase):
    def test_in_session_lockscreen_remains_builtin_ii(self):
        session = (DOTS_II / "modules" / "common" / "functions" / "Session.qml").read_text()
        self.assertNotIn("qylock", session.lower())
        self.assertIn("GlobalStates.screenLocked = true", session)

        lock_screen = (DOTS_II / "modules" / "common" / "panels" / "lock" / "LockScreen.qml").read_text()
        self.assertNotIn("qylock", lock_screen.lower())
        self.assertIn("GlobalStates.screenLocked = true", lock_screen)

        hypridle = (REPO_ROOT / "dots" / ".config" / "hypr" / "hypridle.conf").read_text()
        self.assertNotIn("qylock", hypridle.lower())

    def test_setup_script_integrates_qylock_sddm_in_install_update_and_cli(self):
        setup = SETUP_SH.read_text()
        self.assertIn("install_qylock_step", setup)
        self.assertIn("cmd_qylock()", setup)
        self.assertIn("--qylock-preset", setup)
        self.assertIn("--no-qylock", setup)
        self.assertIn('QYLOCK_DEFAULT_PRESET="material-you-dark"', setup)

    def test_qylock_script_sync_list_and_status_for_sddm(self):
        with tempfile.TemporaryDirectory() as tmp:
            tmp_path = Path(tmp)
            fake_repo = tmp_path / "qylock"
            sddm_dir = tmp_path / "sddm_themes"
            conf_dir = tmp_path / "sddm.conf.d"
            sddm_dir.mkdir()
            conf_dir.mkdir()
            (sddm_dir / "orbital").mkdir()
            (sddm_dir / "orbital" / "Main.qml").write_text("import QtQuick\nItem {}\n")
            (conf_dir / "99-qylock.conf").write_text("[Theme]\nCurrent=orbital\n")
            make_fake_qylock_repo(fake_repo)
            env = {
                **os.environ,
                "QYLOCK_REPO": str(fake_repo),
                "SDDM_THEMES_DIR": str(sddm_dir),
                "SDDM_CONF_DIR": str(conf_dir),
                "SDDM_MAIN_CONF": str(tmp_path / "sddm.conf"),
            }

            r_sync = subprocess.run(["bash", str(QYLOCK_SH), "sync-repo", "--quiet"], env=env, capture_output=True, text=True)
            self.assertEqual(r_sync.returncode, 0, r_sync.stderr)

            r_list = subprocess.run(["bash", str(QYLOCK_SH), "list"], env=env, capture_output=True, text=True)
            self.assertEqual(r_list.returncode, 0)
            self.assertEqual(r_list.stdout.splitlines(), ["clockwork/orbital", "material-you-dark"])

            r_status = subprocess.run(["bash", str(QYLOCK_SH), "--status"], env=env, capture_output=True, text=True)
            self.assertEqual(r_status.returncode, 0, r_status.stderr)
            status = json.loads(r_status.stdout)
            self.assertTrue(status["repoReady"])
            self.assertEqual(status["sddmPreset"], "clockwork/orbital")
            self.assertEqual(status["presets"], ["clockwork/orbital", "material-you-dark"])
            details = {item["id"]: item for item in status["presetDetails"]}
            self.assertEqual(sorted(details.keys()), ["clockwork/orbital", "material-you-dark"])
            self.assertTrue(details["clockwork/orbital"]["isVideo"])
            self.assertTrue(details["clockwork/orbital"]["hasFont"])
            self.assertEqual(details["clockwork/orbital"]["group"], "clockwork")
            self.assertFalse(details["material-you-dark"]["isVideo"])
            self.assertEqual(details["material-you-dark"]["description"], "Material You Dark theme")
            self.assertTrue(details["material-you-dark"]["preview"].endswith("preview.jpg"))
            self.assertNotIn("lockPreset", status)
            self.assertNotIn("lockscreenReady", status)

    def test_settings_login_screen_tab_uses_qylock_sddm(self):
        registry = (DOTS_II / "modules" / "common" / "SettingsPageRegistry.qml").read_text(encoding="utf-8")
        self.assertIn('"id": "loginScreen"', registry)
        self.assertIn("modules/settings/configs/LoginScreenConfig.qml", registry)
        login_cfg = (DOTS_II / "modules" / "settings" / "configs" / "LoginScreenConfig.qml").read_text(encoding="utf-8")
        self.assertIn("scripts/lock/qylock.sh", login_cfg)
        self.assertIn("presetDetails", login_cfg)
        self.assertIn("install-sddm", login_cfg)
        self.assertIn('pageId: "lockScreen"', login_cfg)


if __name__ == "__main__":
    unittest.main()
