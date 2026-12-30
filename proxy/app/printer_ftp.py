"""Implicit-FTPS upload to a Bambu printer in LAN mode (port 990, user bblp)."""
import ftplib
import hashlib
import ssl
from pathlib import Path


class _ImplicitFTPTLS(ftplib.FTP_TLS):
    def connect(self, *a, **kw):
        r = super().connect(*a, **kw)
        self.sock = self.context.wrap_socket(self.sock, server_hostname=self.host)
        self.file = self.sock.makefile("r", encoding=self.encoding)
        return r

    def ntransfercmd(self, cmd, rest=None):
        conn, size = ftplib.FTP.ntransfercmd(self, cmd, rest)
        if self._prot_p:
            conn = self.context.wrap_socket(conn, server_hostname=self.host, session=self.sock.session)
        return conn, size


def upload(ip: str, access_code: str, local: Path, remote_name: str) -> str:
    ctx = ssl.create_default_context()
    ctx.check_hostname = False
    ctx.verify_mode = ssl.CERT_NONE  # printer uses a self-signed cert
    ftp = _ImplicitFTPTLS(context=ctx)
    ftp.connect(ip, 990, timeout=30)
    ftp.login("bblp", access_code)
    ftp.prot_p()
    try:
        with local.open("rb") as f:
            ftp.storbinary(f"STOR /cache/{remote_name}", f)
    finally:
        try:
            ftp.quit()
        except Exception:
            pass
    return remote_name


def md5(path: Path) -> str:
    h = hashlib.md5()
    with path.open("rb") as f:
        for chunk in iter(lambda: f.read(1 << 20), b""):
            h.update(chunk)
    return h.hexdigest().upper()
