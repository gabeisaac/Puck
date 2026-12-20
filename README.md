# Puck

Puck is a trackpad for a computer you can reach. Drag, click, and type from your iPhone. The computer runs a small companion that listens on port 4777. A pairing code is required, then saved on the phone.

A local address works at home. A Tailscale address works the same way when Tailscale is connected on both, because the companion listens on every interface.

This repository is the Mac menu bar app and the Linux companion. The iPhone app is on [Shrimpweb Repo](https://shrimpweb.com/altstore/).

## iPhone

The iPhone app needs iOS 17 or later. Install Puck from [Shrimpweb Repo](https://shrimpweb.com/altstore/) with AltStore or SideStore.

- [Add to AltStore](altstore://source?url=https%3A%2F%2Fshrimpweb.com%2Faltstore%2Fapps.json)
- [Add to SideStore](sidestore://source?url=https%3A%2F%2Fshrimpweb.com%2Faltstore%2Fapps.json)

Add the computer, then open it. Drag moves the pointer. Tap is a left click, and a two-finger tap is a right click. Left and Right stay down while you hold them. Keyboard opens the iPhone keyboard. Tap that button again to put the keyboard away.

## Mac

The Mac companion needs macOS 13 or later. Download [Puck for Mac](https://github.com/gabeisaac/Puck/releases/latest), unzip it, and open `Puck.app`. The app is ad-hoc signed. It lives in the menu bar and has no Dock icon.

The pointer mark in the menu bar shows the pairing code and the address to type into Puck on the iPhone. macOS asks once for permission to control this Mac. If the switch is already on after an update, turn it off and on again, or choose Allow Puck to control this Mac in the menu. Open at Login is in that menu. Move the app to Applications if you turn that on.

## Linux

On Linux Mint, install the companion from the [latest release](https://github.com/gabeisaac/Puck/releases/latest), or copy `companion/puckd.py`. Run it inside the graphical session. It needs `python3-pynput` and an X11 session, which Cinnamon on Mint uses. The pairing code is written to `~/.config/puck/code` the first time it starts.

```sh
sudo apt install python3-pynput
mkdir -p ~/.local/bin
cp puckd.py ~/.local/bin/puckd
chmod +x ~/.local/bin/puckd
DISPLAY=:0 XAUTHORITY=$HOME/.Xauthority ~/.local/bin/puckd
```

The code is the contents of `~/.config/puck/code`. If the firewall is on, allow port 4777 on the interfaces you use, including `tailscale0`.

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
