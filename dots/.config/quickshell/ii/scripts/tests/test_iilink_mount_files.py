import json
import sys
import tempfile
import unittest
from pathlib import Path
from unittest import mock

TESTS_DIR = Path(__file__).resolve().parent
IILINK_DIR = TESTS_DIR.parent / "iiLink"
if str(IILINK_DIR) not in sys.path:
    sys.path.insert(0, str(IILINK_DIR))

import mount_files  # noqa: E402


class MountFilesTests(unittest.TestCase):
    def test_tailscale_candidates_prioritizes_matching_android_peer(self) -> None:
        ts_payload = {
            "BackendState": "Running",
            "Peer": {
                "other_linux": {
                    "HostName": "tinapple-server",
                    "DNSName": "tinapple-server.tail.ts.net.",
                    "OS": "linux",
                    "Online": True,
                    "TailscaleIPs": ["100.67.207.60", "fd7a:115c::1"],
                },
                "other_android": {
                    "HostName": "Living room TV",
                    "DNSName": "living-room-tv.tail.ts.net.",
                    "OS": "android",
                    "Online": True,
                    "TailscaleIPs": ["100.115.105.26"],
                },
                "offline_pixel": {
                    "HostName": "Pixel 10a",
                    "DNSName": "pixel-10a-old.tail.ts.net.",
                    "OS": "android",
                    "Online": False,
                    "TailscaleIPs": ["100.99.99.99"],
                },
                "phone": {
                    "HostName": "Pixel 10a",
                    "DNSName": "pixel-10a.tail.ts.net.",
                    "OS": "android",
                    "Online": True,
                    "TailscaleIPs": ["100.111.180.87", "fd7a:115c::2"],
                },
            },
        }
        proc = mock.Mock(returncode=0, stdout=json.dumps(ts_payload))
        with (
            mock.patch("mount_files.shutil.which", return_value="/usr/bin/tailscale"),
            mock.patch("mount_files.subprocess.run", return_value=proc),
        ):
            cands = mount_files._tailscale_candidates("Pixel 10a", exclude={"192.168.1.103"})

        self.assertEqual(cands, ["100.111.180.87", "100.115.105.26"])

    def test_falls_back_to_tailscale_when_primary_addr_refuses_tcp(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            mnt = str(Path(tmp) / "Pixel 10a")
            kh = str(Path(tmp) / "files_known_hosts")

            def fake_probe(host: str, port: int, timeout: float = 1.5) -> str | None:
                return "Connection refused" if host == "192.168.1.103" else None

            attempted: list[str] = []

            def fake_sshfs(**kwargs) -> tuple[bool, str]:
                attempted.append(kwargs["host"])
                return True, ""

            with (
                mock.patch("mount_files.shutil.which", return_value="/usr/bin/sshfs"),
                mock.patch("mount_files.subprocess.run"),
                mock.patch("mount_files._probe_tcp", side_effect=fake_probe),
                mock.patch("mount_files._tailscale_candidates", return_value=["100.111.180.87"]),
                mock.patch("mount_files._try_sshfs", side_effect=fake_sshfs),
            ):
                rc, err = mount_files.mount_phone_files(
                    mount_dir=mnt,
                    addr="192.168.1.103",
                    port=1739,
                    host_key="ecdsa-sha2-nistp256 AAAA",
                    known_hosts=kh,
                    user="iitools",
                    device_name="Pixel 10a",
                    password="pw",
                )

            self.assertEqual(rc, 0)
            self.assertEqual(err, "")
            self.assertEqual(attempted, ["100.111.180.87"])

    def test_missing_sshfs_returns_127(self) -> None:
        with mock.patch("mount_files.shutil.which", return_value=None):
            rc, err = mount_files.mount_phone_files(
                mount_dir="/tmp/unused",
                addr="192.168.1.16",
                port=1739,
                host_key="ecdsa-sha2-nistp256 AAAA",
                known_hosts="/tmp/kh",
                user="iitools",
                device_name="Pixel 10a",
                password="pw",
            )
        self.assertEqual(rc, 127)
        self.assertIn("sshfs: command not found", err)

    def test_surfaces_ssh_log_instead_of_generic_sshfs_reset(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            mnt = str(Path(tmp) / "Pixel 10a")
            kh = str(Path(tmp) / "files_known_hosts")

            def fake_run(cmd, **kwargs):
                if cmd[0] == "sshfs":
                    ssh_log = Path(kwargs["env"]["II_SSH_LOG"])
                    ssh_log.write_text(
                        "ssh: connect to host 192.168.1.103 port 1739: Connection refused\n"
                        "** WARNING: connection is not using a post-quantum key exchange algorithm.\n"
                    )
                    return mock.Mock(returncode=1, stderr="read: Connection reset by peer\n")
                return mock.Mock(returncode=0, stderr="")

            with (
                mock.patch("mount_files.shutil.which", return_value="/usr/bin/sshfs"),
                mock.patch("mount_files.subprocess.run", side_effect=fake_run),
                mock.patch("mount_files._probe_tcp", return_value=None),
                mock.patch("mount_files._tailscale_candidates", return_value=[]),
            ):
                rc, err = mount_files.mount_phone_files(
                    mount_dir=mnt,
                    addr="192.168.1.103",
                    port=1739,
                    host_key="ecdsa-sha2-nistp256 AAAA",
                    known_hosts=kh,
                    user="iitools",
                    device_name="Pixel 10a",
                    password="pw",
                )

            self.assertNotEqual(rc, 0)
            self.assertIn("Connection refused", err)
            self.assertNotIn("WARNING", err)
            self.assertNotIn("Connection reset by peer", err)

    def test_iilink_service_disables_ssh_askpass_with_mount_helper(self) -> None:
        svc = (TESTS_DIR.parents[1] / "services/IiLinkService.qml").read_text(encoding="utf-8")
        self.assertIn('SSH_ASKPASS_REQUIRE: "never"', svc)
        self.assertIn("iiLink/mount_files.py", svc)


if __name__ == "__main__":
    unittest.main()
