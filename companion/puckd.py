#!/usr/bin/env python3
"""Puck listens on this computer and applies pointer and key events from the iPhone.

Bind address is every interface, so a LAN address and a Tailscale address both work.
The pairing code in ~/.config/puck/code is required on the first line of each connection.
"""

from __future__ import annotations

import os
import secrets
import socket
import sys
from pathlib import Path

PORT = 4777
HOST = "0.0.0.0"
CODE_PATH = Path.home() / ".config" / "puck" / "code"
MAX_LINE = 2000
MOVE_LIMIT = 4000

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
        os.environ.setdefault("DISPLAY", ":0")
        authority = Path.home() / ".Xauthority"
        if "XAUTHORITY" not in os.environ and authority.exists():
            os.environ["XAUTHORITY"] = str(authority)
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


def serve(device: Device, code: str, port: int = PORT) -> None:
    server = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
    server.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
    server.bind((HOST, port))
    server.listen(1)
    print(f"listening on {HOST}:{port}", flush=True)
    while True:
        conn, _addr = server.accept()
        try:
            handle_connection(conn, code, device)
        except Exception as error:
            print(f"client ended: {error}", flush=True)
        finally:
            try:
                conn.close()
            except OSError:
                pass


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
    print("ok")
    return 0


def main() -> None:
    if "--check" in sys.argv:
        raise SystemExit(run_checks())
    code = load_code()
    device = PynputDevice()
    serve(device, code)


if __name__ == "__main__":
    main()
