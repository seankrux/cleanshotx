# Snapmark

Capture a screen, window or tab, annotate it, and save or copy a PNG. Runs in any Chromium, Firefox or Safari browser; no build step.

![Snapmark](docs/screenshot-desktop.png)

## Native macOS app

A menu bar app (`macos/`, Swift + AppKit, macOS 13+, universal arm64/x86_64).

- Download `Snapmark.zip` from [Releases](https://github.com/seankrux/cleanshotx/releases/latest), unzip it, and move `Snapmark.app` to Applications. The app is ad-hoc signed. If macOS blocks the first launch and you trust the download, open **System Settings → Privacy & Security → Open Anyway** and confirm. [Apple’s first-launch instructions](https://support.apple.com/en-us/102445)
- Menu bar icon: **Capture Area** (⌥⇧⌘4), **Capture Window** (⌥⇧⌘5), **Capture Screen** (⌥⇧⌘3), **Open Image…** (⌘O).
- The editor has the same tools as the web version, plus undo/redo, Copy, Save… and Frame.
- Open **Settings…** from the menu bar icon to configure capture sound, the screenshot preview, automatic copy or save, the export folder, and launch at login. The annotation editor opens after a screenshot by default. Enable **Show the screenshot preview** to keep the latest capture in a small panel with Annotate, Copy, and Save actions.
- Capture uses the system `screencapture`, so macOS asks for Screen Recording permission on first use.
- Build locally with `macos/bundle.sh`. Run the rendering self-test with `Snapmark.app/Contents/MacOS/Snapmark --selftest`.
- Release ZIPs use the version in `macos/VERSION`. Package each release from the matching `v<version>` tag and verify that the app’s `SnapmarkSourceRevision` in `Info.plist` matches the tag’s commit. Record the ZIP’s SHA-256 during clean-Mac QA and attach that verified `Snapmark.zip` to the release.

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
