# Snapmark

Capture a screen, window or tab, annotate it, and save or copy a PNG. Runs in any Chromium, Firefox or Safari browser; no build step.

![Snapmark](docs/screenshot-desktop.png)

## Native macOS app

A menu bar app (`macos/`, Swift + AppKit, macOS 13+, universal arm64/x86_64).

- Download `Snapmark.zip` from [Releases](https://github.com/seankrux/cleanshotx/releases/latest), unzip, and move `Snapmark.app` to Applications. It's ad-hoc signed, so the first time, right-click it and choose **Open**.
- Menu bar icon: **Capture Area** (⌥⇧⌘4), **Capture Window** (⌥⇧⌘5), **Capture Screen** (⌥⇧⌘3), **Open Image…** (⌘O).
- The editor has the same tools as the web version, plus undo/redo, Copy, Save… and Frame.
- Capture uses the system `screencapture`, so macOS asks for Screen Recording permission on first use.
- Build locally with `macos/bundle.sh`. Run the rendering self-test with `Snapmark.app/Contents/MacOS/Snapmark --selftest`.

![Native editor](docs/macos-editor.png)

## Web version


```sh
npm start            # serves on http://127.0.0.1:4173
```

## Features

- Capture (screen/window/tab via `getDisplayMedia`), open a file, paste or drag-and-drop an image
- Arrow, rectangle, ellipse, line, pen, highlighter, text, numbered steps
- Pixelate to hide sensitive data, crop
- Undo/redo, color and stroke width
- Save PNG, copy PNG to clipboard, optional padded gradient frame

Shortcuts: `C` capture, `O` open, `A R E L P H T N B K` tools, `Ctrl+Z` / `Ctrl+Shift+Z` undo/redo, `Ctrl+S` save, `Ctrl+C` copy.

## Test

```sh
npm install && npx playwright install chromium
npm test
```

## Install on macOS

Open the served URL in Safari and choose **File → Add to Dock**, or in Chrome click **Install** in the address bar. Snapmark then runs in its own window and works offline. Screen capture needs **System Settings → Privacy & Security → Screen Recording** for that browser.
