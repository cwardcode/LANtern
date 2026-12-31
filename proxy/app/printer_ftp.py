"""Implicit-FTPS access to a Bambu printer in LAN mode (port 990, user bblp).

The printer presents a self-signed certificate, so instead of disabling checks we pin its
SHA-256 fingerprint on first use (trust-on-first-use) and refuse any later change.
"""
import ftplib
import hashlib
import json
import socket
import ssl
import threading
from pathlib import Path
import re

from . import config

_PIN_LOCK = threading.Lock()


class CertificateChanged(RuntimeError):
    pass


def _pins_file() -> Path:
    return config.DATA_DIR / "printer_pins.json"


def _check_pin(host: str, der: bytes) -> None:
    fp = hashlib.sha256(der).hexdigest()
    with _PIN_LOCK:
        pins = json.loads(_pins_file().read_text()) if _pins_file().exists() else {}
        known = pins.get(host)
        if known is None:
            pins[host] = fp
            tmp = _pins_file().with_suffix(".tmp")
            tmp.write_text(json.dumps(pins)); tmp.replace(_pins_file())
        elif known != fp:
            raise CertificateChanged(
                f"Printer certificate for {host} changed; delete its entry in printer_pins.json if this is expected"
            )


class _ImplicitFTPTLS(ftplib.FTP_TLS):
    def connect(self, host="", port=0, timeout=-999, source_address=None):
        if host:
            self.host = host
        if port > 0:
            self.port = port
        if timeout != -999:
            self.timeout = timeout
        if self.timeout is not None and not self.timeout:
            raise ValueError("Non-blocking socket (timeout=0) is not supported")
        if source_address is not None:
            self.source_address = source_address
        raw = socket.create_connection((self.host, self.port), self.timeout, self.source_address)
        try:
            self.sock = self.context.wrap_socket(raw, server_hostname=self.host)
            _check_pin(self.host, self.sock.getpeercert(binary_form=True))
            self.af = self.sock.family
            self.file = self.sock.makefile("r", encoding=self.encoding)
            self.welcome = self.getresp()
            return self.welcome
        except BaseException:
            self.close()
            raw.close()
            raise

    def ntransfercmd(self, cmd, rest=None):
        conn, size = ftplib.FTP.ntransfercmd(self, cmd, rest)
        if self._prot_p:
            conn = self.context.wrap_socket(conn, server_hostname=self.host, session=self.sock.session)
        return conn, size


def _open(ip: str, access_code: str) -> _ImplicitFTPTLS:
    ctx = ssl.SSLContext(ssl.PROTOCOL_TLS_CLIENT)
    ctx.check_hostname = False
    ctx.verify_mode = ssl.CERT_NONE  # identity is enforced by fingerprint pinning in _check_pin
    ftp = _ImplicitFTPTLS(context=ctx)
    try:
        ftp.connect(ip, 990, timeout=30)
        ftp.login("bblp", access_code)
        ftp.prot_p()
    except Exception:
        ftp.close()
        raise
    return ftp


def _close(ftp: ftplib.FTP) -> None:
    try:
        ftp.quit()
    except Exception:
        pass


def upload(ip: str, access_code: str, local: Path, remote_name: str) -> str:
    ftp = _open(ip, access_code)
    try:
        with local.open("rb") as f:
            ftp.storbinary(f"STOR /{remote_name}", f)  # X1C has no /cache: it answers 553
    finally:
        _close(ftp)
    return remote_name


def _parse_list_line(line: str) -> dict | None:
    parts = line.split(maxsplit=8)
    if len(parts) < 9 or parts[0][0] not in "-d" or parts[8] in (".", ".."):
        return None
    return {
        "name": parts[8],
        "is_dir": parts[0][0] == "d",
        "size": int(parts[4]) if parts[4].isdigit() else 0,
        "modified": " ".join(parts[5:8]),
    }


def listdir(ip: str, access_code: str, path: str = "/") -> list[dict]:
    ftp = _open(ip, access_code)
    try:
        # The printer's FTP server rejects MLSD (501), so parse the Unix-style LIST output.
        lines: list[str] = []
        ftp.cwd(path)
        ftp.retrlines("LIST", lines.append)
        out = [e for e in map(_parse_list_line, lines) if e]
        return sorted(out, key=lambda e: (not e["is_dir"], e["name"].lower()))
    finally:
        _close(ftp)


def download(ip: str, access_code: str, remote_path: str, dest: Path) -> Path:
    ftp = _open(ip, access_code)
    try:
        with dest.open("wb") as f:
            ftp.retrbinary(f"RETR {remote_path}", f.write)
    finally:
        _close(ftp)
    return dest


def safe_path(path: str) -> str:
    if not path.startswith("/") or any(p in (".", "..") for p in path.split("/")) or any(ord(c) < 32 for c in path):
        raise ValueError("Use an absolute printer path without dot segments or control characters.")
    return path


def manage(ip: str, access_code: str, action: str, path: str, name: str = "") -> None:
    path = safe_path(path)
    if action not in ("mkdir", "rename", "delete"):
        raise ValueError("Unsupported file operation.")
    if path == "/" and action != "mkdir":
        raise ValueError("The storage root cannot be deleted or renamed.")
    if action == "mkdir" and not path.endswith("/"):
        path += "/"
    if action in ("rename", "mkdir"):
        if not name or name in (".", "..") or "/" in name or "\\" in name or not re.fullmatch(r"[\w .()\-]{1,100}", name):
            raise ValueError("Enter a valid file or folder name.")
    ftp = _open(ip, access_code)
    try:
        if action == "mkdir": ftp.mkd(path + name)
        elif action == "rename": ftp.rename(path, path.rsplit("/", 1)[0] + "/" + name)
        else:
            try: ftp.delete(path)
            except ftplib.error_perm as e:
                if "550" not in str(e): raise
                ftp.rmd(path)
    finally:
        _close(ftp)


def md5(path: Path) -> str:
    h = hashlib.md5()
    with path.open("rb") as f:
        for chunk in iter(lambda: f.read(1 << 20), b""):
            h.update(chunk)
    return h.hexdigest().upper()
