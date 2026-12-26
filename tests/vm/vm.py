#!/usr/bin/env python3
"""Drive the installer and the installed desktop in QEMU, like a person would.

The guest only ever sees sparse image files under --work and an ISO; host disks
are never attached. The keyboard and the screen go through QMP. Checks that
need text use a root shell on the serial port of the *live* system, or programs
typed into a terminal of the installed one.

See docs/TESTING.md for how to run it.
"""

import argparse
import http.server
import io
import json
import os
import re
import shutil
import socket
import struct
import subprocess
import sys
import tarfile
import threading
import time
import zlib
from pathlib import Path

REPO = Path(__file__).resolve().parents[2]
REV = "0123456789abcdef0123456789abcdef01234567"

KEYS = {
    " ": "spc", "\n": "ret", "\t": "tab", "-": "minus", "=": "equal", "/": "slash", ".": "dot",
    ",": "comma", ";": "semicolon", "'": "apostrophe", "\\": "backslash", "[": "bracket_left",
    "]": "bracket_right", "`": "grave_accent",
}
SHIFTED = {
    "_": "minus", "+": "equal", "?": "slash", ">": "dot", "<": "comma", ":": "semicolon", '"': "apostrophe",
    "|": "backslash", "{": "bracket_left", "}": "bracket_right", "~": "grave_accent", "!": "1", "@": "2",
    "#": "3", "$": "4", "%": "5", "^": "6", "&": "7", "*": "8", "(": "9", ")": "0",
}


def log(*args):
    print(time.strftime("%H:%M:%S"), *args, flush=True)


def source_tarball():
    """The working tree as GitHub would serve it for one commit."""
    out = io.BytesIO()
    files = subprocess.run(["git", "ls-files", "-co", "--exclude-standard"], cwd=REPO, check=True,
                           capture_output=True, text=True).stdout.split("\n")
    with tarfile.open(fileobj=out, mode="w:gz") as tar:
        for name in filter(None, files):
            if (REPO / name).exists():
                tar.add(REPO / name, f"nixos-installer-{REV}/{name}")
    return out.getvalue()


class Web:
    """Stands in for GitHub, and takes files the guest sends back."""

    def __init__(self, inbox):
        self.inbox, self.files = Path(inbox), {}
        self.inbox.mkdir(parents=True, exist_ok=True)
        web = self

        class Handler(http.server.BaseHTTPRequestHandler):
            def log_message(self, *args):
                pass

            def reply(self, body, code=200):
                self.send_response(code)
                self.send_header("Content-Length", str(len(body)))
                self.end_headers()
                self.wfile.write(body)

            def do_GET(self):
                if self.path == "/install.sh":
                    self.reply((REPO / "install.sh").read_bytes())
                elif self.path.endswith(f"/archive/{REV}.tar.gz"):
                    self.reply(source_tarball())
                elif "/commits/" in self.path:
                    self.reply(REV.encode())
                elif self.path in web.files:
                    self.reply(web.files[self.path])
                else:
                    self.reply(b"not found", 404)

            def do_PUT(self):
                if self.headers.get("Transfer-Encoding") == "chunked":
                    body = b""
                    while size := int(self.rfile.readline(), 16):
                        body += self.rfile.read(size)
                        self.rfile.readline()
                    self.rfile.readline()
                else:
                    body = self.rfile.read(int(self.headers["Content-Length"]))
                (web.inbox / os.path.basename(self.path)).write_bytes(body)
                self.reply(b"ok")

        self.server = http.server.ThreadingHTTPServer(("127.0.0.1", 0), Handler)
        self.port = self.server.server_address[1]
        self.url = f"http://10.0.2.2:{self.port}"
        threading.Thread(target=self.server.serve_forever, daemon=True).start()


class Screen:
    """Reads the picture over VNC: QEMU's own screendump cannot see a GL display."""

    def __init__(self, path):
        self.sock = socket.socket(socket.AF_UNIX)
        self.sock.settimeout(20)
        self.sock.connect(str(path))
        self.read(12)
        self.sock.sendall(b"RFB 003.008\n")
        self.read(self.read(1)[0])
        self.sock.sendall(b"\x01")  # no authentication on a private socket
        self.read(4)
        self.sock.sendall(b"\x01")
        self.width, self.height = struct.unpack(">HH", self.read(4))
        self.read(16)
        self.read(struct.unpack(">I", self.read(4))[0])
        # 32-bit little-endian BGRX, raw rectangles, and size changes.
        self.sock.sendall(struct.pack(">B3xBBBBHHHBBB3x", 0, 32, 24, 0, 1, 255, 255, 255, 16, 8, 0))
        self.sock.sendall(struct.pack(">BxHii", 2, 2, 0, -223))
        self.pixels = bytearray(self.width * self.height * 4)

    def read(self, n):
        data = bytearray()
        while len(data) < n:
            chunk = self.sock.recv(n - len(data))
            if not chunk:
                raise ConnectionError("the VNC display went away")
            data += chunk
        return bytes(data)

    def grab(self):
        """The whole picture as (width, height, BGRX bytes)."""
        self.sock.sendall(struct.pack(">BBHHHH", 3, 0, 0, 0, self.width, self.height))
        painted = False
        while not painted:
            kind = self.read(1)[0]
            if kind == 2:  # bell
                continue
            if kind == 3:  # clipboard
                self.read(3)
                self.read(struct.unpack(">I", self.read(4))[0])
                continue
            count = struct.unpack(">xH", self.read(3))[0]
            for _ in range(count):
                x, y, w, h, encoding = struct.unpack(">HHHHi", self.read(12))
                if encoding == -223:
                    self.width, self.height = w, h
                    self.pixels = bytearray(w * h * 4)
                    self.sock.sendall(struct.pack(">BBHHHH", 3, 0, 0, 0, w, h))
                    painted = False
                    continue
                data = self.read(w * h * 4)
                for row in range(h):
                    at = ((y + row) * self.width + x) * 4
                    self.pixels[at:at + w * 4] = data[row * w * 4:(row + 1) * w * 4]
                painted = True
        return self.width, self.height, bytes(self.pixels)


def png(width, height, bgrx):
    rows = bytearray()
    for y in range(height):
        line = bgrx[y * width * 4:(y + 1) * width * 4]
        rgb = bytearray(width * 3)
        rgb[0::3], rgb[1::3], rgb[2::3] = line[2::4], line[1::4], line[0::4]
        rows += b"\0" + rgb

    def chunk(kind, data):
        return struct.pack(">I", len(data)) + kind + data + struct.pack(">I", zlib.crc32(kind + data))

    return (b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", width, height, 8, 2, 0, 0, 0))
            + chunk(b"IDAT", zlib.compress(bytes(rows), 6)) + chunk(b"IEND", b""))


class VM:
    def __init__(self, work, name, disk_bus="virtio", firmware="uefi", memory=6144, cpus=6, iso=None, gl=False,
                 disk_gb=60, extra=()):
        self.work, self.name = Path(work), name
        self.work.mkdir(parents=True, exist_ok=True)
        self.shots = self.work / "shots"
        self.shots.mkdir(exist_ok=True)
        disk = self.work / f"{name}.qcow2"
        if not disk.exists():
            subprocess.run([self.tool("qemu-img"), "create", "-q", "-f", "qcow2", disk, f"{disk_gb}G"], check=True)
        self.qmp_path, self.serial_path = self.work / f"{name}.qmp", self.work / f"{name}.serial"
        for p in (self.qmp_path, self.serial_path):
            p.unlink(missing_ok=True)
        cmd = [self.tool("qemu-system-x86_64"), "-name", name, "-machine", "q35,accel=kvm", "-cpu", "host",
               "-smp", str(cpus), "-m", str(memory), "-nodefaults",
               "-netdev", "user,id=n0", "-device", "virtio-net-pci,netdev=n0",
               "-device", "virtio-rng-pci", "-device", "qemu-xhci", "-device", "usb-tablet",
               "-audiodev", "none,id=a0", "-device", "intel-hda", "-device", "hda-duplex,audiodev=a0",
               "-qmp", f"unix:{self.qmp_path},server=on,wait=off",
               "-serial", f"unix:{self.serial_path},server=on,wait=off",
               "-drive", f"file={disk},if=none,id=d0,format=qcow2,discard=unmap"]
        cmd += {"virtio": ["-device", "virtio-blk-pci,drive=d0,serial=TESTDISK1,bootindex=1"],
                "nvme": ["-device", "nvme,drive=d0,serial=TESTDISK1,bootindex=1"],
                "sata": ["-device", "ich9-ahci,id=ahci", "-device", "ide-hd,bus=ahci.1,drive=d0,serial=TESTDISK1,bootindex=1"],
                }[disk_bus]
        cmd += ["-device", "virtio-vga-gl,xres=1920,yres=1080", "-display", "egl-headless"] if gl \
            else ["-device", "virtio-vga,xres=1920,yres=1080", "-display", "none"]
        self.vnc_path = self.work / f"{name}.vnc"
        self.vnc_path.unlink(missing_ok=True)
        cmd += ["-vnc", f"unix:{self.vnc_path}"]
        if firmware == "uefi":
            ovmf = Path(os.environ["OVMF_FV"])
            nvram = self.work / f"{name}.vars.fd"
            if not nvram.exists():
                shutil.copyfile(ovmf / "OVMF_VARS.fd", nvram)
            cmd += ["-drive", f"if=pflash,format=raw,readonly=on,file={ovmf}/OVMF_CODE.fd",
                    "-drive", f"if=pflash,format=raw,file={nvram}"]
        if iso:
            cmd += ["-drive", f"file={iso},if=none,id=cd,format=raw,readonly=on",
                    "-device", "usb-storage,drive=cd,removable=on,bootindex=0"]
        cmd += list(extra)
        self.log = open(self.work / f"{name}.qemu.log", "ab")
        self.proc = subprocess.Popen(cmd, stdout=self.log, stderr=self.log)
        self.qmp = self.connect(self.qmp_path)
        self.qmp_file = self.qmp.makefile("rw")
        self.qmp_file.readline()
        self.command("qmp_capabilities")
        self.serial = self.connect(self.serial_path)
        self.serial.settimeout(1)
        self.connect(self.vnc_path).close()
        self.count = 0

    @staticmethod
    def tool(name):
        found = shutil.which(name)
        if not found:
            sys.exit(f"{name} is not in PATH; run inside `nix develop`")
        return found

    def connect(self, path):
        for _ in range(100):
            if self.proc.poll() is not None:
                sys.exit(f"QEMU stopped: see {self.log.name}")
            try:
                s = socket.socket(socket.AF_UNIX)
                s.connect(str(path))
                return s
            except OSError:
                time.sleep(0.1)
        sys.exit("QEMU did not open its control socket")

    def command(self, name, **args):
        self.qmp_file.write(json.dumps({"execute": name, "arguments": args}) + "\n")
        self.qmp_file.flush()
        while True:
            reply = json.loads(self.qmp_file.readline())
            if "return" in reply:
                return reply["return"]
            if "error" in reply:
                raise RuntimeError(f"{name}: {reply['error']}")

    # ---- a person's hands and eyes ----
    def key(self, combo, hold=60):
        keys = [{"type": "qcode", "data": k} for k in combo.split("+")]
        self.command("send-key", keys=keys, **{"hold-time": hold})
        time.sleep(hold / 1000 + 0.03)

    def type(self, text, enter=False):
        for c in text + ("\n" if enter else ""):
            if c in KEYS:
                self.key(KEYS[c], 20)
            elif c in SHIFTED:
                self.key("shift+" + SHIFTED[c], 20)
            elif c.isupper():
                self.key("shift+" + c.lower(), 20)
            else:
                self.key(c, 20)

    def point(self, x, y, width=1920, height=1080):
        self.command("input-send-event", events=[
            {"type": "abs", "data": {"axis": a, "value": int(at * 32767 / size)}}
            for a, at, size in (("x", x, width), ("y", y, height))])
        time.sleep(0.1)

    def button(self, down, name="left"):
        self.command("input-send-event", events=[{"type": "btn", "data": {"button": name, "down": down}}])
        time.sleep(0.08)

    def click(self, x, y, name="left"):
        self.point(x, y)
        self.button(True, name)
        self.button(False, name)

    def drag(self, x1, y1, x2, y2, steps=12):
        self.point(x1, y1)
        self.button(True)
        for i in range(1, steps + 1):
            self.point(x1 + (x2 - x1) * i / steps, y1 + (y2 - y1) * i / steps)
        self.button(False)

    def screenshot(self, label):
        self.count += 1
        path = self.shots / f"{self.name}-{self.count:02d}-{label}.png"
        path.write_bytes(png(*Screen(self.vnc_path).grab()))
        log("screenshot", path.name)
        return path

    def screen_hash(self):
        return Screen(self.vnc_path).grab()

    def wait_still(self, quiet=4, timeout=120):
        """Wait until the picture has not changed for `quiet` seconds."""
        end, last, since = time.time() + timeout, None, time.time()
        while time.time() < end:
            now = self.screen_hash()
            if now != last:
                last, since = now, time.time()
            elif time.time() - since >= quiet:
                return True
            time.sleep(0.5)
        return False

    # ---- root shell on the live system's serial port ----
    def open_live_shell(self, timeout=240):
        log("waiting for the live system")
        end = time.time() + timeout
        for _ in range(4):  # the boot menu, whenever it shows up
            time.sleep(3)
            self.key("ret")
        # The console logs in on its own. Try until the shell answers.
        start = "[ -e /tmp/s ] || { touch /tmp/s; sudo sh -c 'setsid bash --norc </dev/ttyS0 >/dev/ttyS0 2>&1 &'; }"
        while time.time() < end:
            self.type(start, enter=True)
            try:
                self.sh("stty -echo -F /dev/ttyS0; export PS1= TERM=dumb", check=False, timeout=5)
                log("live system is up")
                return
            except TimeoutError:
                continue
        self.screenshot("no-shell")
        raise TimeoutError("the live system did not come up")

    def sh(self, command, timeout=60, check=True, echo=False):
        """Run COMMAND on the serial shell; returns its output."""
        self.count_sh = getattr(self, "count_sh", 0) + 1
        mark = f"@@{self.count_sh}"
        self.serial.sendall(f"{command}\necho \"{mark}:\"$?\":\"\n".encode())
        data, end = "", time.time() + timeout
        while time.time() < end:
            try:
                chunk = self.serial.recv(65536).decode(errors="replace")
            except socket.timeout:
                continue
            if echo:
                sys.stdout.write(chunk)
                sys.stdout.flush()
            data += chunk
            found = re.search(re.escape(mark) + r":(\d+):", data)
            if found:
                out = data[: found.start()].replace("\r", "").strip()
                if check and found.group(1) != "0":
                    raise RuntimeError(f"{command!r} returned {found.group(1)}:\n{out[-3000:]}")
                return out
        raise TimeoutError(f"{command!r} did not finish in {timeout} s:\n{data[-3000:]}")

    def wait_shutdown(self, timeout=90):
        try:
            self.proc.wait(timeout)
        except subprocess.TimeoutExpired:
            log("did not power off in time; stopping the VM")
            self.stop()

    def stop(self):
        if self.proc.poll() is None:
            try:
                self.command("quit")
            except (RuntimeError, OSError, ValueError):
                pass
            try:
                self.proc.wait(10)
            except subprocess.TimeoutExpired:
                self.proc.kill()


def guest_env(web, cache=None, key=None):
    env = {"NI_GITHUB_URL": web.url, "NI_GITHUB_API": web.url}
    if cache:
        env["NIX_CONFIG"] = f"extra-substituters = {cache}\nextra-trusted-public-keys = {key}"
    return "\n".join(f"export {k}={json.dumps(v)}" for k, v in env.items()).replace("\\n", "\n") + "\n"


def install(args):
    web = Web(Path(args.work) / "inbox")
    web.files["/env"] = guest_env(web, args.cache, args.cache_key).encode()
    vm = VM(args.work, args.name, args.bus, args.firmware, args.memory, iso=args.iso, disk_gb=args.disk_gb)
    try:
        vm.open_live_shell()
        disk = {"virtio": "/dev/vda", "nvme": "/dev/nvme0n1", "sata": "/dev/sda"}[args.bus]
        vm.sh(f"curl -fsS {web.url}/env -o /tmp/env && . /tmp/env")
        vm.sh("lsblk -o NAME,SIZE,TYPE,FSTYPE,MOUNTPOINTS", echo=True)
        vm.sh("install -m600 /dev/null /tmp/pw; echo 'correct horse' > /tmp/pw", echo=False)
        for command in args.before or []:
            log("$", command)
            log(vm.sh(command.replace("@DISK@", disk), timeout=300, check=False))
        started = time.time()
        # Through a pipe, the way the README says.
        out = vm.sh(f"curl -fsSL {web.url}/install.sh | bash -s -- --defaults --disk {disk} --confirm-wipe {disk}"
                    f" --user {args.user} --password-file /tmp/pw --luks-password-file /tmp/pw {args.options}",
                    timeout=args.timeout, check=False, echo=True)
        log(f"installer finished after {time.time() - started:.0f} s")
        vm.sh(f"for f in /tmp/nixos-installer-log.*; do curl -sT $f {web.url}/{args.name}-install.log; done", check=False)
        done = "── Finished ──" in out
        for command in args.after or []:
            log("$", command)
            log(vm.sh(command.replace("@DISK@", disk), timeout=300, check=False))
        if done:
            vm.serial.sendall(b"sync; poweroff -f\n")
            vm.wait_shutdown()
        return 0 if done else 1
    finally:
        vm.stop()


def main():
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument("--work", required=True, help="directory for disk images, screenshots and logs")
    p.add_argument("--name", default="vm")
    p.add_argument("--iso", required=True)
    p.add_argument("--bus", choices=["virtio", "nvme", "sata"], default="virtio")
    p.add_argument("--firmware", choices=["uefi", "bios"], default="uefi")
    p.add_argument("--memory", type=int, default=6144)
    p.add_argument("--disk-gb", type=int, default=60)
    p.add_argument("--user", default="sam")
    p.add_argument("--options", default="", help="more options for install.sh")
    p.add_argument("--before", action="append", help="command to run on the live system first; @DISK@ is the disk")
    p.add_argument("--after", action="append", help="command to run on the live system afterwards")
    p.add_argument("--cache", help="binary cache URL as seen from the guest")
    p.add_argument("--cache-key", help="its public key")
    p.add_argument("--timeout", type=int, default=3600)
    sys.exit(install(p.parse_args()))


if __name__ == "__main__":
    main()
