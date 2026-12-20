#!/usr/bin/env python3
"""Puck listens on this computer and applies pointer and key events from the iPhone.

Bind address is every interface, so a LAN address and a Tailscale address both work.
The pairing code in ~/.config/puck/code is required on the first line of each connection.
"""

from __future__ import annotations

import ast
import fcntl
import json
import os
import secrets
import socket
import struct
import sys
import threading
import time
import urllib.error
import urllib.request
from pathlib import Path

VERSION = "1.0.5"
PORT = 4777
HOST = "0.0.0.0"
CODE_PATH = Path.home() / ".config" / "puck" / "code"
UPDATE_PATH = Path.home() / ".config" / "puck" / "update-check"
AUTOSTART_PATH = Path.home() / ".config" / "autostart" / "puck.desktop"
INSTALL_PATH = Path.home() / ".local" / "bin" / "puckd"
MAX_LINE = 2000
MOVE_LIMIT = 4000
RELEASE_URL = "https://api.github.com/repos/gabeisaac/Puck/releases/latest"
LINUX_ASSET = "puckd.py"
DAY = 24 * 60 * 60
RETRY = 60 * 60

BUTTONS = {"left": "left", "right": "right", "middle": "middle"}
KEYS = {
    "left": "left",
    "right": "right",
    "up": "up",
    "down": "down",
    "escape": "esc",
    "return": "enter",
    "space": "space",
    "backspace": "backspace",
    "tab": "tab",
    "delete": "delete",
    "pause": "media_play_pause",
    "volumeup": "media_volume_up",
    "volumedown": "media_volume_down",
    "mute": "media_volume_mute",
    "fullscreen": "f",
    "ctrl": "ctrl",
    "alt": "alt",
    "shift": "shift",
    "super": "cmd",
}

# Linux input-event-codes. X keycodes are these plus 8.
EV_SYN, EV_KEY, EV_REL = 0, 1, 2
SYN_REPORT = 0
REL_X, REL_Y, REL_HWHEEL, REL_WHEEL = 0, 1, 6, 8
BTN_LEFT, BTN_RIGHT, BTN_MIDDLE = 0x110, 0x111, 0x112
KEY_ESC, KEY_BACKSPACE, KEY_TAB = 1, 14, 15
KEY_ENTER, KEY_LEFTCTRL, KEY_LEFTSHIFT = 28, 29, 42
KEY_LEFTALT, KEY_SPACE, KEY_F = 56, 57, 33
KEY_UP, KEY_LEFT, KEY_RIGHT, KEY_DOWN = 103, 105, 106, 108
KEY_DELETE, KEY_MUTE = 111, 113
KEY_VOLUMEDOWN, KEY_VOLUMEUP = 114, 115
KEY_RIGHTALT, KEY_LEFTMETA = 100, 125
KEY_PLAYPAUSE = 164

NAMED_KEYS = {
    "left": KEY_LEFT,
    "right": KEY_RIGHT,
    "up": KEY_UP,
    "down": KEY_DOWN,
    "escape": KEY_ESC,
    "return": KEY_ENTER,
    "space": KEY_SPACE,
    "backspace": KEY_BACKSPACE,
    "tab": KEY_TAB,
    "delete": KEY_DELETE,
    "pause": KEY_PLAYPAUSE,
    "volumeup": KEY_VOLUMEUP,
    "volumedown": KEY_VOLUMEDOWN,
    "mute": KEY_MUTE,
    "ctrl": KEY_LEFTCTRL,
    "alt": KEY_LEFTALT,
    "shift": KEY_LEFTSHIFT,
    "super": KEY_LEFTMETA,
}

# US layout fallback when the session keymap cannot be read. Value is (evdev code, shift, altgr).
US_KEYS = {
    "a": (30, False, False), "b": (48, False, False), "c": (46, False, False), "d": (32, False, False),
    "e": (18, False, False), "f": (33, False, False), "g": (34, False, False), "h": (35, False, False),
    "i": (23, False, False), "j": (36, False, False), "k": (37, False, False), "l": (38, False, False),
    "m": (50, False, False), "n": (49, False, False), "o": (24, False, False), "p": (25, False, False),
    "q": (16, False, False), "r": (19, False, False), "s": (31, False, False), "t": (20, False, False),
    "u": (22, False, False), "v": (47, False, False), "w": (17, False, False), "x": (45, False, False),
    "y": (21, False, False), "z": (44, False, False),
    "1": (2, False, False), "2": (3, False, False), "3": (4, False, False), "4": (5, False, False),
    "5": (6, False, False), "6": (7, False, False), "7": (8, False, False), "8": (9, False, False),
    "9": (10, False, False), "0": (11, False, False),
    "-": (12, False, False), "=": (13, False, False), "[": (26, False, False), "]": (27, False, False),
    "\\": (43, False, False), ";": (39, False, False), "'": (40, False, False), "`": (41, False, False),
    ",": (51, False, False), ".": (52, False, False), "/": (53, False, False), " ": (57, False, False),
    "\n": (28, False, False), "\t": (15, False, False),
}
for _letter, _spec in list(US_KEYS.items()):
    if _letter.isalpha():
        US_KEYS[_letter.upper()] = (_spec[0], True, False)
US_KEYS.update({
    "!": (2, True, False), "@": (3, True, False), "#": (4, True, False), "$": (5, True, False),
    "%": (6, True, False), "^": (7, True, False), "&": (8, True, False), "*": (9, True, False),
    "(": (10, True, False), ")": (11, True, False), "_": (12, True, False), "+": (13, True, False),
    "{": (26, True, False), "}": (27, True, False), "|": (43, True, False), ":": (39, True, False),
    '"': (40, True, False), "~": (41, True, False), "<": (51, True, False), ">": (52, True, False),
    "?": (53, True, False),
})


def codes_match(got: str, expected: str) -> bool:
    if len(got) != len(expected):
        secrets.compare_digest(expected, expected)
        return False
    return secrets.compare_digest(got, expected)


def load_code() -> str:
    if CODE_PATH.exists():
        code = CODE_PATH.read_text(encoding="utf-8").strip()
        if code:
            return code
    alphabet = "23456789abcdefghjkmnpqrstuvwxyz"
    code = "".join(secrets.choice(alphabet) for _ in range(8))
    CODE_PATH.parent.mkdir(parents=True, exist_ok=True)
    CODE_PATH.write_text(code + "\n", encoding="utf-8")
    os.chmod(CODE_PATH, 0o600)
    return code


class Session:
    """Turns protocol lines into device calls. Replies are queued on `out`."""

    def __init__(self, code: str, device: "Device"):
        self.code = code
        self.device = device
        self.authed = False
        self.out: list[str] = []
        self.rejected = False

    def feed(self, raw: str) -> None:
        if raw.endswith("\r"):
            raw = raw[:-1]
        if not raw or len(raw) > MAX_LINE:
            if raw:
                self.out.append("ERR too long")
            return
        if not self.authed:
            token = raw[5:] if raw.startswith("AUTH ") else ""
            if token and codes_match(token, self.code):
                self.authed = True
                self.out.append("OK")
            else:
                self.rejected = True
                self.out.append("ERR bad code")
            return
        try:
            self.command(raw)
        except ValueError as error:
            self.out.append(f"ERR {error}")

    def command(self, raw: str) -> None:
        if raw == "PING":
            self.out.append("PONG")
            return
        if raw.startswith("TEXT "):
            self.device.type_text(raw[5:])
            return
        parts = raw.split(" ")
        kind = parts[0]
        if kind == "MOVE" and len(parts) == 3:
            self.device.move(_delta(parts[1]), _delta(parts[2]))
        elif kind == "BTN" and len(parts) == 3 and parts[1] in BUTTONS and parts[2] in ("down", "up"):
            self.device.button(parts[1], parts[2] == "down")
        elif kind == "CLICK" and len(parts) == 2 and parts[1] in BUTTONS:
            self.device.click(parts[1])
        elif kind == "KEY" and len(parts) == 3 and parts[1] in KEYS and parts[2] in ("down", "up"):
            self.device.key(parts[1], parts[2] == "down")
        elif kind == "SCROLL" and len(parts) == 3:
            self.device.scroll(_delta(parts[1]), _delta(parts[2]))
        else:
            raise ValueError("unknown")


def _delta(text: str) -> int:
    value = int(text)
    if value > MOVE_LIMIT or value < -MOVE_LIMIT:
        raise ValueError("out of range")
    return value


def shift_for_caps(shift_state: int, caps: bool, char: str) -> int:
    """Caps Lock flips letters, so a typed letter holds Shift only when that still yields it."""
    if caps and len(char) == 1 and char.isascii() and char.isalpha():
        return shift_state ^ 1
    return shift_state


def version_parts(raw: str) -> list[int] | None:
    text = raw.strip()
    if text[:1] in ("v", "V"):
        text = text[1:]
    parts = text.split(".")
    if not (1 <= len(parts) <= 4):
        return None
    numbers: list[int] = []
    for part in parts:
        if not part.isdigit() or (len(part) > 1 and part.startswith("0")):
            return None
        numbers.append(int(part))
    return numbers


def is_newer(remote: str, current: str) -> bool:
    remote_parts = version_parts(remote)
    current_parts = version_parts(current)
    if remote_parts is None or current_parts is None:
        return False
    count = max(len(remote_parts), len(current_parts))
    for index in range(count):
        left = remote_parts[index] if index < len(remote_parts) else 0
        right = current_parts[index] if index < len(current_parts) else 0
        if left != right:
            return left > right
    return False


def same_version(left: str, right: str) -> bool:
    left_parts = version_parts(left)
    right_parts = version_parts(right)
    if left_parts is None or right_parts is None:
        return False
    count = max(len(left_parts), len(right_parts))
    for index in range(count):
        a = left_parts[index] if index < len(left_parts) else 0
        b = right_parts[index] if index < len(right_parts) else 0
        if a != b:
            return False
    return True


def allowed_download_host(host: str) -> bool:
    return host.lower() in {
        "github.com",
        "release-assets.githubusercontent.com",
        "objects.githubusercontent.com",
    }


def linux_release(data: bytes) -> tuple[str, str]:
    root = json.loads(data.decode("utf-8"))
    if root.get("draft") or root.get("prerelease"):
        raise ValueError("no release")
    tag = str(root.get("tag_name") or "").strip()
    version = tag[1:] if tag[:1] in ("v", "V") else tag
    if version_parts(version) is None:
        raise ValueError("bad release")
    for asset in root.get("assets") or []:
        if asset.get("name") != LINUX_ASSET:
            continue
        url = str(asset.get("browser_download_url") or "")
        if accepted_asset_url(url, tag):
            return version, url
    raise ValueError("no release")


def accepted_asset_url(raw: str, tag: str) -> bool:
    prefix = f"https://github.com/gabeisaac/Puck/releases/download/{tag}/{LINUX_ASSET}"
    return raw == prefix


def session_kind(environ: dict[str, str] | None = None, x_socket: bool | None = None) -> str:
    env = os.environ if environ is None else environ
    session = env.get("XDG_SESSION_TYPE", "").lower()
    if session == "wayland" or env.get("WAYLAND_DISPLAY"):
        return "wayland"
    if env.get("DISPLAY") or session == "x11":
        return "x11"
    present = Path("/tmp/.X11-unix/X0").exists() if x_socket is None else x_socket
    if present:
        return "x11"
    raise SystemExit("Puck needs a graphical session.")


def prepare_x11() -> None:
    if not os.environ.get("DISPLAY") and Path("/tmp/.X11-unix/X0").exists():
        os.environ["DISPLAY"] = ":0"
    authority = Path.home() / ".Xauthority"
    if "XAUTHORITY" not in os.environ and authority.exists():
        os.environ["XAUTHORITY"] = str(authority)


def local_addresses() -> list[str]:
    found: list[str] = []
    try:
        names = os.listdir("/sys/class/net")
    except OSError:
        return found
    sock = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
    try:
        for name in names:
            if name == "lo":
                continue
            try:
                raw = fcntl.ioctl(sock.fileno(), 0x8915, struct.pack("256s", name.encode()[:15]))
            except OSError:
                continue
            ip = socket.inet_ntoa(raw[20:24])
            if ip.startswith("127.") or ip in found:
                continue
            found.append(ip)
    finally:
        sock.close()
    return found


class Device:
    def move(self, dx: int, dy: int) -> None:
        raise NotImplementedError

    def button(self, name: str, down: bool) -> None:
        raise NotImplementedError

    def click(self, name: str) -> None:
        self.button(name, True)
        self.button(name, False)

    def key(self, name: str, down: bool) -> None:
        raise NotImplementedError

    def type_text(self, text: str) -> None:
        raise NotImplementedError

    def scroll(self, dx: int, dy: int) -> None:
        raise NotImplementedError

    def release_all(self) -> None:
        raise NotImplementedError


class MemoryDevice(Device):
    def __init__(self) -> None:
        self.events: list[tuple] = []
        self.held_buttons: set[str] = set()
        self.held_keys: set[str] = set()

    def move(self, dx: int, dy: int) -> None:
        self.events.append(("move", dx, dy))

    def button(self, name: str, down: bool) -> None:
        if down:
            self.held_buttons.add(name)
        else:
            self.held_buttons.discard(name)
        self.events.append(("button", name, down))

    def key(self, name: str, down: bool) -> None:
        if down:
            self.held_keys.add(name)
        else:
            self.held_keys.discard(name)
        self.events.append(("key", name, down))

    def type_text(self, text: str) -> None:
        self.events.append(("text", text))

    def scroll(self, dx: int, dy: int) -> None:
        self.events.append(("scroll", dx, dy))

    def release_all(self) -> None:
        self.events.append(("release", tuple(sorted(self.held_buttons)), tuple(sorted(self.held_keys))))
        self.held_buttons.clear()
        self.held_keys.clear()


class PynputDevice(Device):
    def __init__(self) -> None:
        prepare_x11()
        from pynput.keyboard import Controller as Keyboard
        from pynput.keyboard import Key
        from pynput.mouse import Button
        from pynput.mouse import Controller as Mouse

        self.mouse = Mouse()
        self.keyboard = Keyboard()
        # Same X connection the key controller already opened.
        self._display = self.keyboard._display
        self._button = {
            "left": Button.left,
            "right": Button.right,
            "middle": Button.middle,
        }
        self._key = {
            "left": Key.left,
            "right": Key.right,
            "up": Key.up,
            "down": Key.down,
            "escape": Key.esc,
            "return": Key.enter,
            "space": Key.space,
            "backspace": Key.backspace,
            "tab": Key.tab,
            "delete": Key.delete,
            "pause": Key.media_play_pause,
            "volumeup": Key.media_volume_up,
            "volumedown": Key.media_volume_down,
            "mute": Key.media_volume_mute,
            "ctrl": Key.ctrl,
            "alt": Key.alt,
            "shift": Key.shift,
            "super": Key.cmd,
        }
        self.held_buttons: set[str] = set()
        self.held_keys: set[str] = set()
        # Opens the X connection now, so a missing display fails before we listen.
        _ = self.mouse.position

    def move(self, dx: int, dy: int) -> None:
        if dx or dy:
            self.mouse.move(dx, dy)

    def button(self, name: str, down: bool) -> None:
        button = self._button[name]
        if down:
            if name in self.held_buttons:
                return
            self.held_buttons.add(name)
            self.mouse.press(button)
        else:
            if name not in self.held_buttons:
                return
            self.held_buttons.discard(name)
            self.mouse.release(button)

    def click(self, name: str) -> None:
        button = self._button[name]
        self.mouse.click(button, 1)

    def key(self, name: str, down: bool) -> None:
        if name == "fullscreen":
            if down:
                self._tap_plain("f")
            return
        key = self._key[name]
        if down:
            if name in self.held_keys:
                return
            self.held_keys.add(name)
            self.keyboard.press(key)
        else:
            if name not in self.held_keys:
                return
            self.held_keys.discard(name)
            self.keyboard.release(key)

    def type_text(self, text: str) -> None:
        if not text:
            return
        # keyboard.type() posts letters with XSendEvent. A login screen and a
        # lock screen grab the keyboard and drop those, which is why Enter
        # (a real XTest key) arrives and letters do not. Type with XTest too.
        try:
            from Xlib import X
            from Xlib.ext import xtest
            from pynput._util.xorg import alt_gr_mask, keyboard_mapping

            display = self._display
            mapping = keyboard_mapping(display)
            caps = self._caps_locked(display)
            altgr = alt_gr_mask(display)
        except Exception as error:
            print(f"keymap unavailable: {error}", flush=True)
            self._type_fallback(text)
            return
        for char in text:
            try:
                if not self._type_char(display, xtest, X, mapping, caps, altgr, char):
                    self._type_fallback(char)
            except Exception as error:
                print(f"type failed: {error}", flush=True)
        try:
            display.sync()
        except Exception:
            pass

    def _tap_plain(self, char: str) -> None:
        """Press one letter as a real key, with no Shift, so Full screen is the F key."""
        try:
            from Xlib import X
            from Xlib.ext import xtest
            from pynput._util.xorg import keyboard_mapping

            display = self._display
            mapping = keyboard_mapping(display)
            if self._type_char(display, xtest, X, mapping, False, 0, char):
                display.sync()
                return
        except Exception as error:
            print(f"type failed: {error}", flush=True)
        self._type_fallback(char)

    def _type_fallback(self, text: str) -> None:
        try:
            self.keyboard.type(text)
        except Exception as error:
            print(f"type failed: {error}", flush=True)

    def _caps_locked(self, display) -> bool:
        try:
            from Xlib import X

            state = display.xkb_get_state(0x100)
            locked = getattr(state, "lockedMods", 0)
            return bool(locked & X.LockMask)
        except Exception:
            return False

    def _keycode_for_mask(self, display, mask: int) -> int:
        for index, keycodes in enumerate(display.get_modifier_mapping()):
            if (1 << index) != mask:
                continue
            for keycode in keycodes:
                if keycode:
                    return keycode
        return 0

    def _fake_key(self, display, xtest, event_type, keycode: int) -> None:
        xtest.fake_input(display, event_type, keycode)

    def _type_char(self, display, xtest, X, mapping, caps: bool, altgr: int, char: str) -> bool:
        from pynput._util.xorg import char_to_keysym

        found = mapping.get(char_to_keysym(char))
        if not found:
            return False
        keycode, shift_state = found
        shift_state = shift_for_caps(shift_state, caps, char)
        masks = []
        if shift_state & 1:
            masks.append(1)
        if altgr and (shift_state & altgr):
            masks.append(altgr)
        pressed = []
        try:
            for mask in masks:
                modifier = self._keycode_for_mask(display, mask)
                if not modifier:
                    return False
                self._fake_key(display, xtest, X.KeyPress, modifier)
                pressed.append(modifier)
            self._fake_key(display, xtest, X.KeyPress, keycode)
            self._fake_key(display, xtest, X.KeyRelease, keycode)
            return True
        finally:
            for modifier in reversed(pressed):
                self._fake_key(display, xtest, X.KeyRelease, modifier)

    def scroll(self, dx: int, dy: int) -> None:
        if dx or dy:
            self.mouse.scroll(dx, dy)

    def release_all(self) -> None:
        for name in list(self.held_buttons):
            try:
                self.mouse.release(self._button[name])
            except Exception:
                pass
        for name in list(self.held_keys):
            try:
                self.keyboard.release(self._key[name])
            except Exception:
                pass
        self.held_buttons.clear()
        self.held_keys.clear()


class UinputDevice(Device):
    """Virtual mouse and keyboard. Wayland treats these events like a real device."""

    def __init__(self) -> None:
        try:
            self._fd = os.open("/dev/uinput", os.O_WRONLY | os.O_NONBLOCK)
        except OSError as error:
            raise SystemExit(
                "Puck cannot control this Wayland session. Allow this user to write /dev/uinput, then start Puck again."
            ) from error
        self._setup()
        self.held_buttons: set[str] = set()
        self.held_keys: set[str] = set()
        self._display = None
        prepare_x11()
        if os.environ.get("DISPLAY"):
            try:
                from pynput.keyboard import Controller as Keyboard

                self._display = Keyboard()._display
            except Exception:
                self._display = None

    def _setup(self) -> None:
        # UI_SET_EVBIT, UI_SET_KEYBIT, UI_SET_RELBIT, UI_DEV_SETUP, UI_DEV_CREATE
        fcntl.ioctl(self._fd, 0x40045564, EV_KEY)
        fcntl.ioctl(self._fd, 0x40045564, EV_REL)
        fcntl.ioctl(self._fd, 0x40045564, EV_SYN)
        for code in (BTN_LEFT, BTN_RIGHT, BTN_MIDDLE, KEY_RIGHTALT, *NAMED_KEYS.values(), KEY_F):
            fcntl.ioctl(self._fd, 0x40045565, code)
        for code, _shift, _alt in US_KEYS.values():
            fcntl.ioctl(self._fd, 0x40045565, code)
        for code in range(1, 128):
            fcntl.ioctl(self._fd, 0x40045565, code)
        for code in (REL_X, REL_Y, REL_WHEEL, REL_HWHEEL):
            fcntl.ioctl(self._fd, 0x40045566, code)
        setup = struct.pack("HHHH80sI", 0x03, 0x5055, 0x0001, 1, b"Puck", 0)
        fcntl.ioctl(self._fd, 0x405C5503, setup)
        fcntl.ioctl(self._fd, 0x5501)
        time.sleep(0.2)

    def _event(self, kind: int, code: int, value: int) -> None:
        os.write(self._fd, struct.pack("llHHi", 0, 0, kind, code, value))

    def _syn(self) -> None:
        self._event(EV_SYN, SYN_REPORT, 0)

    def _tap_code(self, code: int, shift: bool = False, altgr: bool = False) -> None:
        if shift:
            self._event(EV_KEY, KEY_LEFTSHIFT, 1)
        if altgr:
            self._event(EV_KEY, KEY_RIGHTALT, 1)
        self._event(EV_KEY, code, 1)
        self._syn()
        self._event(EV_KEY, code, 0)
        if altgr:
            self._event(EV_KEY, KEY_RIGHTALT, 0)
        if shift:
            self._event(EV_KEY, KEY_LEFTSHIFT, 0)
        self._syn()

    def move(self, dx: int, dy: int) -> None:
        while dx or dy:
            step_x = max(-120, min(120, dx))
            step_y = max(-120, min(120, dy))
            if step_x:
                self._event(EV_REL, REL_X, step_x)
                dx -= step_x
            if step_y:
                self._event(EV_REL, REL_Y, step_y)
                dy -= step_y
            self._syn()

    def button(self, name: str, down: bool) -> None:
        code = {"left": BTN_LEFT, "right": BTN_RIGHT, "middle": BTN_MIDDLE}[name]
        if down:
            if name in self.held_buttons:
                return
            self.held_buttons.add(name)
        else:
            if name not in self.held_buttons:
                return
            self.held_buttons.discard(name)
        self._event(EV_KEY, code, 1 if down else 0)
        self._syn()

    def key(self, name: str, down: bool) -> None:
        if name == "fullscreen":
            if down:
                self._tap_code(KEY_F)
            return
        code = NAMED_KEYS[name]
        if down:
            if name in self.held_keys:
                return
            self.held_keys.add(name)
        else:
            if name not in self.held_keys:
                return
            self.held_keys.discard(name)
        self._event(EV_KEY, code, 1 if down else 0)
        self._syn()

    def type_text(self, text: str) -> None:
        for char in text:
            if not self._type_from_x(char):
                self._type_from_us(char)

    def _type_from_x(self, char: str) -> bool:
        if self._display is None:
            return False
        try:
            from Xlib import X
            from pynput._util.xorg import alt_gr_mask, char_to_keysym, keyboard_mapping

            mapping = keyboard_mapping(self._display)
            found = mapping.get(char_to_keysym(char))
            if not found:
                return False
            keycode, shift_state = found
            caps = False
            try:
                state = self._display.xkb_get_state(0x100)
                caps = bool(getattr(state, "lockedMods", 0) & X.LockMask)
            except Exception:
                caps = False
            shift_state = shift_for_caps(shift_state, caps, char)
            altgr = alt_gr_mask(self._display)
            self._tap_code(keycode - 8, bool(shift_state & 1), bool(altgr and (shift_state & altgr)))
            return True
        except Exception:
            return False

    def _type_from_us(self, char: str) -> None:
        found = US_KEYS.get(char)
        if not found:
            return
        code, shift, altgr = found
        self._tap_code(code, shift, altgr)

    def scroll(self, dx: int, dy: int) -> None:
        if dy:
            self._event(EV_REL, REL_WHEEL, dy)
        if dx:
            self._event(EV_REL, REL_HWHEEL, dx)
        if dx or dy:
            self._syn()

    def release_all(self) -> None:
        for name in list(self.held_buttons):
            self.button(name, False)
        for name in list(self.held_keys):
            self.key(name, False)

    def close(self) -> None:
        try:
            fcntl.ioctl(self._fd, 0x5502)
        except OSError:
            pass
        try:
            os.close(self._fd)
        except OSError:
            pass


def make_device() -> Device:
    kind = session_kind()
    if kind == "wayland":
        return UinputDevice()
    try:
        return PynputDevice()
    except Exception as error:
        raise SystemExit(f"Puck cannot reach the X11 session: {error}") from error


def handle_connection(conn: socket.socket, code: str, device: Device) -> None:
    session = Session(code, device)
    conn.settimeout(25)
    buffer = b""
    try:
        while True:
            try:
                chunk = conn.recv(4096)
            except socket.timeout:
                break
            if not chunk:
                break
            buffer += chunk
            while b"\n" in buffer:
                raw, buffer = buffer.split(b"\n", 1)
                session.feed(raw.decode("utf-8", "replace"))
                for reply in session.out:
                    conn.sendall((reply + "\n").encode("utf-8"))
                session.out.clear()
                if session.rejected:
                    return
    finally:
        device.release_all()


class Server:
    def __init__(self, device: Device, code: str, port: int = PORT) -> None:
        self.device = device
        self.code = code
        self.port = port
        self.problem = ""
        self.listening = False
        self._sock: socket.socket | None = None

    def start(self) -> None:
        server = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
        server.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
        server.bind((HOST, self.port))
        server.listen(1)
        self._sock = server
        self.listening = True
        print(f"listening on {HOST}:{self.port}", flush=True)
        thread = threading.Thread(target=self._accept, daemon=True)
        thread.start()

    def _accept(self) -> None:
        assert self._sock is not None
        while True:
            try:
                conn, _addr = self._sock.accept()
            except OSError:
                return
            try:
                handle_connection(conn, self.code, self.device)
            except Exception as error:
                print(f"client ended: {error}", flush=True)
            finally:
                try:
                    conn.close()
                except OSError:
                    pass

    def status(self) -> str:
        if self.listening:
            return f"Listening on port {self.port}"
        return self.problem or "Starting…"


def install_autostart() -> None:
    running = Path(sys.argv[0]).resolve()
    if running != INSTALL_PATH:
        return
    AUTOSTART_PATH.parent.mkdir(parents=True, exist_ok=True)
    AUTOSTART_PATH.write_text(
        "\n".join(
            [
                "[Desktop Entry]",
                "Type=Application",
                "Name=Puck",
                "Comment=Trackpad companion for the iPhone",
                f"Exec={INSTALL_PATH}",
                "X-GNOME-Autostart-enabled=true",
                "",
            ]
        ),
        encoding="utf-8",
    )


class Updater:
    def __init__(self) -> None:
        self.offer: tuple[str, str] | None = None
        self.status = ""

    def check(self) -> None:
        request = urllib.request.Request(RELEASE_URL, headers={"User-Agent": "Puck", "Accept": "application/vnd.github+json"})
        try:
            with urllib.request.urlopen(request, timeout=30) as response:
                host = response.geturl().split("/")[2]
                if host != "api.github.com" or response.status != 200:
                    raise ValueError("unreachable")
                version, url = linux_release(response.read())
        except (urllib.error.URLError, TimeoutError, ValueError, json.JSONDecodeError):
            self.status = "Could not check for updates."
            self._remember(False)
            return
        self._remember(True)
        if is_newer(version, VERSION):
            self.offer = (version, url)
            self.status = f"Puck {version} is available."
        else:
            self.offer = None
            self.status = ""

    def due(self) -> bool:
        if not UPDATE_PATH.exists():
            return True
        try:
            saved = json.loads(UPDATE_PATH.read_text(encoding="utf-8"))
            last = float(saved.get("at", 0))
            ok = bool(saved.get("ok"))
        except (OSError, ValueError, json.JSONDecodeError):
            return True
        wait = DAY if ok else RETRY
        return time.time() - last >= wait

    def _remember(self, ok: bool) -> None:
        UPDATE_PATH.parent.mkdir(parents=True, exist_ok=True)
        UPDATE_PATH.write_text(json.dumps({"at": time.time(), "ok": ok}), encoding="utf-8")

    def install(self, version: str, url: str) -> None:
        request = urllib.request.Request(url, headers={"User-Agent": "Puck"})
        with urllib.request.urlopen(request, timeout=60) as response:
            host = response.geturl().split("/")[2].split(":")[0]
            if response.status != 200 or not allowed_download_host(host):
                raise SystemExit("The download could not be installed.")
            data = response.read()
        if not (1000 < len(data) < 2_000_000):
            raise SystemExit("The download could not be installed.")
        text = data.decode("utf-8")
        ast.parse(text)
        if f'VERSION = "{version}"' not in text:
            raise SystemExit("The download could not be installed.")
        target = Path(sys.argv[0]).resolve()
        if not os.access(target, os.W_OK):
            raise SystemExit("Puck cannot replace this copy. Install it in ~/.local/bin/puckd, then update again.")
        temporary = target.with_name(target.name + ".new")
        temporary.write_bytes(data)
        os.chmod(temporary, 0o755)
        temporary.replace(target)
        os.execv(sys.executable, [sys.executable, str(target)])


def run_tray(code: str, server: Server, updater: Updater) -> bool:
    try:
        import gi

        gi.require_version("Gtk", "3.0")
        try:
            gi.require_version("AyatanaAppIndicator3", "0.1")
            from gi.repository import AyatanaAppIndicator3 as AppIndicator
        except (ValueError, ImportError):
            gi.require_version("AppIndicator3", "0.1")
            from gi.repository import AppIndicator3 as AppIndicator
        from gi.repository import Gtk
    except Exception:
        return False

    indicator = AppIndicator.Indicator.new("puck", "input-mouse", AppIndicator.IndicatorCategory.APPLICATION_STATUS)
    indicator.set_status(AppIndicator.IndicatorStatus.ACTIVE)
    indicator.set_title("Puck")

    def copy(text: str) -> None:
        clipboard = Gtk.Clipboard.get(gdk_selection())
        clipboard.set_text(text, -1)
        clipboard.store()

    def rebuild(_widget=None) -> None:
        menu = Gtk.Menu()

        def add(label: str, action=None) -> None:
            item = Gtk.MenuItem(label=label)
            if action is None:
                item.set_sensitive(False)
            else:
                item.connect("activate", action)
            menu.append(item)

        add("Puck")
        add(server.status())
        add(f"Code {code}")
        add("Copy Code", lambda _item: copy(code))
        for address in local_addresses():
            add(f"Copy {address}", lambda _item, value=address: copy(value))
        if updater.offer:
            version, url = updater.offer

            def offer_update(_item, chosen=version, asset=url) -> None:
                dialog = Gtk.MessageDialog(
                    message_type=Gtk.MessageType.QUESTION,
                    buttons=Gtk.ButtonsType.OK_CANCEL,
                    text=f"Install Puck {chosen}?",
                )
                dialog.format_secondary_text("Puck downloads it, installs it, and restarts.")
                response = dialog.run()
                dialog.destroy()
                if response == Gtk.ResponseType.OK:
                    updater.install(chosen, asset)

            add(f"Update to {version}", offer_update)
        add("Quit Puck", lambda _item: Gtk.main_quit())
        menu.show_all()
        indicator.set_menu(menu)

    def watch() -> bool:
        if updater.due():
            updater.check()
            rebuild()
        return True

    rebuild()
    from gi.repository import GLib

    GLib.timeout_add_seconds(60, watch)
    updater.check()
    rebuild()
    Gtk.main()
    return True


def gdk_selection():
    from gi.repository import Gdk

    return Gdk.SELECTION_CLIPBOARD


def run_checks() -> int:
    device = MemoryDevice()
    session = Session("testcode", device)
    session.feed("MOVE 1 1")
    assert session.out == ["ERR bad code"] and session.rejected
    assert device.events == []

    session = Session("testcode", device)
    session.feed("AUTH nope")
    assert session.rejected and session.out == ["ERR bad code"]

    session = Session("testcode", device)
    session.feed("AUTH testcode")
    session.feed("MOVE 4 -2")
    session.feed("BTN left down")
    session.feed("BTN left up")
    session.feed("CLICK right")
    session.feed("KEY left down")
    session.feed("TEXT hi there")
    session.feed("SCROLL 0 1")
    session.feed("PING")
    session.feed("NOPE")
    assert session.out[0] == "OK"
    assert ("move", 4, -2) in device.events
    assert ("button", "left", True) in device.events
    assert ("button", "right", False) in device.events or ("button", "right", True) in device.events
    assert ("text", "hi there") in device.events
    assert ("scroll", 0, 1) in device.events
    assert "PONG" in session.out
    assert "ERR unknown" in session.out
    try:
        session.feed("MOVE 99999 0")
    except Exception:
        pass
    assert any(line.startswith("ERR") for line in session.out)
    assert shift_for_caps(0, False, "a") == 0
    assert shift_for_caps(0, True, "a") == 1
    assert shift_for_caps(1, True, "A") == 0
    assert shift_for_caps(1, True, "!") == 1
    assert is_newer("1.0.5", "1.0.4")
    assert is_newer("1.10", "1.2")
    assert not is_newer("1.0.0", "1.0")
    assert not is_newer("1.2", "1.10")
    assert same_version("v1.0.5", "1.0.5")
    assert session_kind({"XDG_SESSION_TYPE": "wayland", "WAYLAND_DISPLAY": "wayland-0"}) == "wayland"
    assert session_kind({"DISPLAY": ":0", "XDG_SESSION_TYPE": "x11"}) == "x11"
    assert session_kind({}, x_socket=True) == "x11"
    try:
        session_kind({}, x_socket=False)
        raise AssertionError("missing session")
    except SystemExit:
        pass
    release = {
        "tag_name": "1.0.5",
        "draft": False,
        "prerelease": False,
        "assets": [
            {
                "name": "puckd.py",
                "browser_download_url": "https://github.com/gabeisaac/Puck/releases/download/1.0.5/puckd.py",
            }
        ],
    }
    version, url = linux_release(json.dumps(release).encode())
    assert version == "1.0.5" and url.endswith("/puckd.py")
    release["prerelease"] = True
    try:
        linux_release(json.dumps(release).encode())
        raise AssertionError("prerelease")
    except ValueError:
        pass
    assert struct.calcsize("llHHi") == 24
    assert struct.calcsize("HHHH80sI") == 92
    print("ok")
    return 0


def main() -> None:
    if "--check" in sys.argv:
        raise SystemExit(run_checks())
    if "--code" in sys.argv:
        print(load_code())
        return
    code = load_code()
    device = make_device()
    server = Server(device, code)
    try:
        server.start()
    except OSError as error:
        raise SystemExit(f"Puck could not listen on port {PORT}: {error}") from error
    install_autostart()
    updater = Updater()
    if run_tray(code, server, updater):
        return
    print(f"Puck {VERSION}", flush=True)
    print(f"Code {code}", flush=True)
    for address in local_addresses():
        print(address, flush=True)
    while True:
        if updater.due():
            updater.check()
            if updater.offer:
                print(updater.status, flush=True)
        time.sleep(60)


if __name__ == "__main__":
    main()
