# Spruce

Spruce is a command-line-built macOS file manager with a `/`-rooted explorer model.

## Development

`swift build`

`swift run Spruce`

`swift test --disable-xctest`

Pass a launch path to open there instead of `~`:

`swift run Spruce /tmp`

## App Bundle

`./scripts/build-app.sh`

This assembles `dist/Spruce.app`, compiles an app icon from `spruce.svg` when present, and signs the bundle without sandbox entitlements so the app navigates the real filesystem directly.

## User Install

`./scripts/install-user.sh`

This builds the app, installs `Spruce.app` into `~/Applications`, and installs a `spruce` launcher into `~/.local/bin` for the current user.

If `~/.local/bin` is not already in your shell `PATH`, add it in your shell profile.

Remove the user-local install with:

`./scripts/uninstall-user.sh`

## Current State

The first implementation includes:

- Swift Package Manager project layout
- SwiftUI shell with AppKit-backed folder tree and details list
- `/` as the navigation root
- `~` or explicit launch-path startup behavior
- Direct filesystem access with normal macOS/Unix permission errors

The Apple command-line tools in this environment are currently blocked by an unaccepted Xcode license, so build and runtime verification must wait until that is resolved.
