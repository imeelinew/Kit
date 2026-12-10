<p align="center">
  <img src=".github/assets/readme-icon.png?v=20261024" width="112" height="112" alt="Kit app icon">
</p>

<h1 align="center">Kit</h1>

<p align="center">
  A native macOS clipboard history tool built for keyboard workflows<br>
  Capture text, Markdown, links, paths, and images in a Liquid Glass shelf, then search and paste back into your active app
</p>

<p align="center">
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-AGPL--3.0-blue.svg" alt="License: AGPL-3.0"></a>
  <img src="https://img.shields.io/badge/macOS-27%2B-black.svg" alt="macOS 27+">
  <img src="https://img.shields.io/badge/Swift-6.4-orange.svg" alt="Swift 6.4">
</p>

<p align="center">
  <img src=".github/assets/readme-screenshot.jpg" alt="Kit clipboard history shelf" width="100%">
</p>

## Overview

Kit turns your clipboard history into a bottom-docked Liquid Glass card shelf. Summon it on demand to search, organize, pin, drag, or batch-paste clippings back into your active app, with all history stored locally on your Mac.

## Key Features

- **Smart Multi-Type Capture**: Automatically captures plain text, Markdown, links, file paths, and images using local rule-based classification, preserving source app metadata, terminal layout, and rich async link previews (page titles, preview images, and favicons cached locally)
- **Fast Search & Offline OCR**: Instant filtering powered by SQLite FTS5, with full Pinyin and initialism matching for Chinese plus local offline OCR to index, highlight, and select text inside images
- **Keyboard-First & Multi-Select Workflow**: Summon the shelf with a customizable global shortcut (`⌥ Space`), paste directly or keep the shelf open (`⇧ Return`), quick-paste cards 1–9 (`⌘ 1`–`⌘ 9`), drag cards out to other apps, or select multiple cards (`⌘`-click, `⇧`-click, `⇧ ←`/`→`) for batch paste, copy, drag, stack moves, and deletion, with an optional **Hold to Paste** safeguard
- **Quick Look & Screen Pinning**: Press `Space` or `⌘ Y` for a floating Quick Look preview with selectable OCR text and image sharing, or press `⌘ P` to pin images, text, and terminal snippets as resizable floating windows on screen
- **Favorites & Exclusive Stacks**: Organize reusable clippings into the built-in Favorites tab or color-coded custom Stacks; items moved to a Stack leave the main Clipboard history and show numeric unread badges
- **Privacy & Granular Control**: Stores history and search indexes locally in SQLite without cloud sync, skips concealed/sensitive pasteboard items, excludes Keychain Access and Passwords by default (customizable), and offers retention policies, temporary capture pausing, and a toggle to disable Spotlight's system clipboard history
- **Native macOS Craftsmanship**: Built with Swift, AppKit, and SwiftUI using macOS 27 Liquid Glass, featuring a native split-sidebar Settings window with live search, Light/Dark/System appearances, subtle copy sound effects, and Sparkle updates

## Shortcuts

Most global and palette shortcuts can be customized in **Settings → Shortcuts**.

| Shortcut | Description |
| --- | --- |
| `⌥ Space` | Toggle clipboard shelf (customizable) |
| `Return` | Paste selected item(s) and close shelf |
| `⇧ Return` | Paste selected item(s) and keep shelf open |
| `⌘ 1`–`⌘ 9` | Quick paste cards 1–9 (hold `⌘` to show badges) |
| `⌘ Return` | Copy selected item(s) to system clipboard |
| `Space` / `⌘ Y` | Open or close Quick Look preview |
| `⌘ P` | Pin selected item to screen |
| `⌘ D` | Add to or remove from Favorites |
| `⌘ K` | Open item action menu |
| `⌘ F` | Focus search |
| `⌘ [` / `⌘ ]` | Switch to previous / next Stack (also `⇧ Tab` / `Tab`) |
| `⌥ ⌘ ↑` / `⌥ ⌘ ↓` | Switch to previous / next content type filter |
| `⇧ ←` / `⇧ →` | Extend card selection (also `⌘`-click / `⇧`-click) |
| `⇧ ⌘ R` | Show image or path in Finder |
| `⌃ ⌫` | Delete selected item(s) |

## Privacy and Permissions

All clipboard history, SQLite FTS5 indexes, and image OCR data remain strictly on your Mac with no cloud sync or telemetry. For link cards, Kit fetches public HTTP/HTTPS webpage titles, preview images, and favicons asynchronously (skipping `localhost` and private LAN hosts) and caches them locally; optional app update checks use Sparkle against GitHub Releases. macOS Accessibility permission is requested on first paste so Kit can paste directly into your active application.

## Build from Source

Requirements: macOS 27+, Xcode 27+, Swift 6.4+

```bash
git clone https://github.com/imeelinew/Kit.git
cd Kit
open Kit.xcodeproj
```

Select the **Kit** scheme in Xcode and choose **Product → Run** to build and launch, or run `./scripts/install.sh` to build a Release copy and install it into `/Applications/Kit.app`.

## License

Kit is open-sourced under the [GNU Affero General Public License v3.0](LICENSE).
