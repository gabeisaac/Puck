# Puck

Puck is a trackpad for a computer you can reach. Drag, click, and type from your iPhone. The computer runs a small companion that listens on port 4777. A pairing code is required, then saved on the phone.

A local address works at home. A Tailscale address works the same way when Tailscale is connected on both, because the companion listens on every interface.

This repository is the Mac menu bar app and the Linux companion. The iPhone app is on [Shrimpweb Repo](https://shrimpweb.com/altstore/).

## iPhone

The iPhone app needs iOS 17 or later. Install Puck from [Shrimpweb Repo](https://shrimpweb.com/altstore/) with AltStore or SideStore.

- [Add to AltStore](altstore://source?url=https%3A%2F%2Fshrimpweb.com%2Faltstore%2Fapps.json)
- [Add to SideStore](sidestore://source?url=https%3A%2F%2Fshrimpweb.com%2Faltstore%2Fapps.json)

Add the computer, then open it. Drag moves the pointer. Tap is a left click, and a two-finger tap is a right click. Left and Right stay down while you hold them. Keyboard opens the iPhone keyboard. Tap that button again to put the keyboard away.

The pairing code and the address are in the companion on that computer.

## Mac

The Mac companion needs macOS 13 or later. Download [Puck for Mac](https://github.com/gabeisaac/Puck/releases/latest), unzip it, and open `Puck.app`. The app is ad-hoc signed. It lives in the menu bar and has no Dock icon.

The pointer mark in the menu bar shows the pairing code and the address to type into Puck on the iPhone. macOS asks once for permission to control this Mac. If the switch is already on after an update, turn it off and on again, or choose Allow Puck to control this Mac in the menu. Open at Login is in that menu. Move the app to Applications if you turn that on.

Puck checks GitHub when it opens and once a day while it stays open. A newer release puts Update in that menu. Nothing installs until you press it and confirm. The update replaces the app and opens it again.

## Linux

The Linux companion needs a graphical session. An X11 session uses the desktop directly. A Wayland session uses a virtual mouse and keyboard, and this user must be able to write `/dev/uinput`.

Download `puckd.py` from the [latest release](https://github.com/gabeisaac/Puck/releases/latest). Install the Python pieces for the desktop:

```sh
# Debian, Ubuntu, Mint
sudo apt install python3-pynput python3-gi gir1.2-gtk-3.0 gir1.2-ayatanaappindicator3-0.1

# Fedora
sudo dnf install python3-pynput python3-gobject gtk3 libayatana-appindicator-gtk3

# Arch
sudo pacman -S python-pynput python-gobject gtk3 libayatana-appindicator
```

Then install and start it:

```sh
mkdir -p ~/.local/bin
cp puckd.py ~/.local/bin/puckd
chmod +x ~/.local/bin/puckd
~/.local/bin/puckd
```

The tray icon shows the pairing code, with Copy Code, and the address to type on the iPhone. Quit is in that menu. If the tray is unavailable, Puck prints the code when it starts. `puckd --code` prints it again.

The first start from `~/.local/bin/puckd` adds Puck to the session autostart. The pairing code stays in `~/.config/puck/code`.

Puck checks GitHub when it opens and once a day while it stays open. A newer release puts Update in the tray menu. Nothing installs until you confirm. The update replaces the companion and restarts it. The pairing code stays the same.

If the firewall is on, allow port 4777 on the interfaces you use, including `tailscale0`.

Mint with Cinnamon is the X11 desktop this companion was first used on. Other distros work when the session is X11, or when Wayland can use `/dev/uinput`.

## Build

Open `Puck.xcodeproj` in Xcode, or from the `Puck` directory:

```sh
xcodebuild -project Puck.xcodeproj -scheme PuckMac -destination 'platform=macOS' -derivedDataPath build build
open build/Build/Products/Debug/Puck.app
```

`xcodebuild` comes with the full Xcode app. If `xcode-select -p` points at Command Line Tools only, point it at Xcode:

```sh
sudo xcode-select -s /Applications/Xcode.app/Contents/Developer
```

The Linux companion checks itself with:

```sh
python3 companion/puckd.py --check
```

All rights reserved. You can read this source and use the apps yourself. Selling Puck, or a product that includes this source, needs permission from Gabe Isaac. See `LICENSE`.
