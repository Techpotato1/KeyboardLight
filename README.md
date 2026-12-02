# Keyboard Light

Adjust your MacBook’s keyboard backlight with **Shift + the brightness keys**. A small on-screen meter shows the level as you adjust it.

**[Download the latest release](https://github.com/Techpotato1/KeyboardLight/releases/latest)**

Requires an Apple silicon MacBook running macOS 12 Monterey or later.

## Install

1. Under **Assets** on the release page, download **`KeyboardLight-macOS-arm64.dmg`**.
2. Open the disk image and drag **Keyboard Light** into **Applications**.
3. Open **Keyboard Light** from Applications. Allow it under **System Settings → Privacy & Security → Accessibility** (**System Preferences → Security & Privacy → Privacy → Accessibility** on macOS 12).
4. Click the keyboard icon in the menu bar and choose **Retry** if prompted.

The v1.1.0 installer is ad-hoc signed and has not been notarized by Apple, so macOS may show a security warning or block it on first launch.

## Shortcuts

| Shortcut | Action |
| --- | --- |
| **Shift + Brightness Down** | Dim the keyboard backlight |
| **Shift + Brightness Up** | Brighten the keyboard backlight |

Press either brightness key by itself to adjust the display. The overlay shows a segmented meter and a keyboard icon that lights up with the backlight level.

To launch Keyboard Light automatically, add it to your Mac’s **Login Items**. To stop it, choose **Quit Keyboard Light** from its menu bar icon.

## Build from source

With Apple’s Command Line Tools installed, run this from the repository folder.

```sh
bash build.command
```

Move the resulting **Keyboard Light.app** into Applications and follow the same first-launch steps above. The app uses macOS’s private CoreBrightness interface, which may change in a future macOS release.
