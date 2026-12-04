#!/usr/bin/env python3
"""Mount paired phone SFTP storage via sshfs with Tailscale fallback and real SSH diagnostics."""

from __future__ import annotations

import argparse
import json
import os
import re
import shutil
import socket
import subprocess
import sys
from pathlib import Path


def _slug(value: str) -> str:
    return re.sub(r"[^a-z0-9]+", "-", (value or "").lower()).strip("-")


def _probe_tcp(host: str, port: int, timeout: float = 1.5) -> str | None:
    """Return None when host:port accepts TCP, otherwise a concise error string."""
    try:
        with socket.create_connection((host, port), timeout=timeout):
            return None
    except OSError as exc:
        return exc.strerror or str(exc)


def _tailscale_candidates(device_name: str, exclude: set[str]) -> list[str]:
    """Return IPv4 Tailscale addresses for online Android peers, device-name matches first."""
    ts_bin = shutil.which("tailscale")
    if not ts_bin:
        return []
    try:
        proc = subprocess.run(
            [ts_bin, "status", "--json"],
            capture_output=True,
            text=True,
            timeout=2.0,
            check=False,
        )
    except (OSError, subprocess.SubprocessError):
        return []
    if proc.returncode != 0 or not proc.stdout.strip():
        return []
    try:
        data = json.loads(proc.stdout)
    except json.JSONDecodeError:
        return []
    if data.get("BackendState") != "Running":
        return []

    target_slug = _slug(device_name)
    peers = (data.get("Peer") or {}).values()
    ranked: list[tuple[int, str]] = []
    seen = set(exclude)

    for peer in peers:
        if not isinstance(peer, dict) or not peer.get("Online"):
            continue
        if str(peer.get("OS") or "").lower() != "android":
            continue
        host_slug = _slug(str(peer.get("HostName") or ""))
        dns_label = str(peer.get("DNSName") or "").split(".", 1)[0]
        dns_slug = _slug(dns_label)
        prio = 0 if (target_slug and target_slug in (host_slug, dns_slug)) else 1
        for ip in peer.get("TailscaleIPs") or []:
            ip_str = str(ip or "").strip()
            if "." in ip_str and ip_str not in seen:
                seen.add(ip_str)
                ranked.append((prio, ip_str))

    ranked.sort(key=lambda item: item[0])
    return [ip for _, ip in ranked]


def _read_nonempty_lines(path: str) -> list[str]:
    try:
        text = Path(path).read_text(encoding="utf-8", errors="replace")
    except OSError:
        return []
    return [
        line.strip()
        for line in text.splitlines()
        if line.strip() and not line.lstrip().startswith("** ")
    ]


def _write_known_hosts(known_hosts: str, host: str, port: int, host_key: str) -> None:
    parent = os.path.dirname(known_hosts)
    if parent:
        os.makedirs(parent, mode=0o700, exist_ok=True)
    fd = os.open(known_hosts, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
    with os.fdopen(fd, "w", encoding="utf-8") as handle:
        handle.write(f"[{host}]:{port} {host_key}\n")


def _try_sshfs(
    host: str,
    port: int,
    user: str,
    host_key: str,
    known_hosts: str,
    mount_dir: str,
    password: str,
    ssh_wrap: str,
    ssh_log: str,
) -> tuple[bool, str]:
    """Attempt one sshfs mount; return (succeeded, diagnostic_message)."""
    _write_known_hosts(known_hosts, host, port, host_key)
    try:
        Path(ssh_log).write_text("", encoding="utf-8")
    except OSError:
        pass

    opts = [
        "password_stdin",
        "reconnect",
        "ServerAliveInterval=15",
        "ServerAliveCountMax=3",
        f"UserKnownHostsFile={known_hosts}",
        "StrictHostKeyChecking=yes",
        "PubkeyAuthentication=no",
        "idmap=user",
        f"uid={os.getuid()}",
        f"gid={os.getgid()}",
        "follow_symlinks",
        "fsname=ii-tools",
    ]
    if os.access(ssh_wrap, os.X_OK) and " " not in ssh_wrap and "," not in ssh_wrap:
        opts.append(f"ssh_command={ssh_wrap}")

    env = os.environ.copy()
    env["II_SSH_LOG"] = ssh_log

    proc = subprocess.run(
        ["sshfs", "-p", str(port), "-o", ",".join(opts), f"{user}@{host}:/", mount_dir],
        input=password,
        capture_output=True,
        text=True,
        env=env,
        timeout=20,
        check=False,
    )
    if proc.returncode == 0:
        return True, ""

    ssh_lines = _read_nonempty_lines(ssh_log)
    if ssh_lines:
        return False, "; ".join(ssh_lines[-2:])
    stderr_lines = [line.strip() for line in (proc.stderr or "").splitlines() if line.strip()]
    return False, "; ".join(stderr_lines) if stderr_lines else f"sshfs exited with code {proc.returncode}"


def mount_phone_files(
    *,
    mount_dir: str,
    addr: str,
    port: int,
    host_key: str,
    known_hosts: str,
    user: str,
    device_name: str,
    password: str,
) -> tuple[int, str]:
    """Try primary address then Tailscale Android fallbacks. Returns (exit_code, error_text)."""
    if not shutil.which("sshfs"):
        return 127, "sshfs: command not found"

    subprocess.run(
        ["fusermount3", "-uz", "--", mount_dir],
        stdout=subprocess.DEVNULL,
        stderr=subprocess.DEVNULL,
        check=False,
    )
    os.makedirs(mount_dir, mode=0o700, exist_ok=True)
    os.chmod(mount_dir, 0o700)

    script_dir = os.path.dirname(os.path.abspath(__file__))
    ssh_wrap = os.path.join(script_dir, "ssh_with_log.sh")
    runtime_parent = os.path.dirname(mount_dir.rstrip("/")) or "/tmp"
    ssh_log = os.path.join(runtime_parent, "ssh.log")

    errors: list[str] = []
    candidates = [addr]
    tried_fallback = False

    idx = 0
    while idx < len(candidates):
        host = candidates[idx]
        idx += 1

        tcp_err = _probe_tcp(host, port)
        if tcp_err is not None:
            errors.append(f"{host}:{port} ({tcp_err})")
        else:
            ok, msg = _try_sshfs(
                host=host,
                port=port,
                user=user,
                host_key=host_key,
                known_hosts=known_hosts,
                mount_dir=mount_dir,
                password=password,
                ssh_wrap=ssh_wrap,
                ssh_log=ssh_log,
            )
            if ok:
                return 0, ""
            errors.append(f"{host}:{port} ({msg})")

        if not tried_fallback:
            tried_fallback = True
            for ts_ip in _tailscale_candidates(device_name, exclude={addr}):
                if ts_ip not in candidates:
                    candidates.append(ts_ip)

    return 1, " | ".join(errors) if errors else "sshfs failed"


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description="Mount phone SFTP storage for ii tools.")
    parser.add_argument("--dir", required=True)
    parser.add_argument("--addr", required=True)
    parser.add_argument("--port", required=True, type=int)
    parser.add_argument("--host-key", required=True)
    parser.add_argument("--known-hosts", required=True)
    parser.add_argument("--user", default="iitools")
    parser.add_argument("--device-name", default="")
    args = parser.parse_args(argv)

    password = os.environ.get("IILINK_PW", "")
    rc, err = mount_phone_files(
        mount_dir=args.dir,
        addr=args.addr,
        port=args.port,
        host_key=args.host_key,
        known_hosts=args.known_hosts,
        user=args.user,
        device_name=args.device_name,
        password=password,
    )
    if rc != 0 and err:
        sys.stderr.write(err + "\n")
    return rc


if __name__ == "__main__":
    raise SystemExit(main())
