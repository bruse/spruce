# Spruce

*WARNING:* This repo is mostly vibe-coded over a few hours. Act accordingly.

Spruce is simple two pane file manager for MacOS

![Spruce screenshot](./spruce-screenshot.png)

## Development

`swift build`

`swift run Spruce`

`swift test` 

Pass a launch path to open there instead of `~`:

`swift run Spruce /tmp`

## App Bundle

`./scripts/build-app.sh`

This assembles `dist/Spruce.app`, copies the checked-in app icon from `Resources/AppIcon.icns` when present, and signs the bundle without sandbox entitlements so the app navigates the real filesystem directly.

## Image Assets

`./scripts/generate-images.sh`

This regenerates the checked-in app icon assets in `Resources/` from `spruce.svg`. It writes `Resources/AppIcon.appiconset` and `Resources/AppIcon.icns`, requires `rsvg-convert` and `actool`, and is not part of the normal build or install flow.

## User Install

`./scripts/install-user.sh`

This builds the app, installs `Spruce.app` into `~/Applications`, and installs a `spruce` launcher into `~/.local/bin` for the current user.

If `~/.local/bin` is not already in your shell `PATH`, add it in your shell profile.

Remove the user-local install with:

`./scripts/uninstall-user.sh`

## File Operation Safety

Spruce performs conflict handling defensively

- `Replace` stages the new item first and commits it with `FileManager.replaceItemAt(...)`, so a failed copy, move, rename, or folder creation does not destroy the existing destination.
- Conflict prompts carry a snapshot of the source and destination. If either side changes before a destructive replace is committed, Spruce re-raises the conflict instead of acting on stale information.
- Rename and create-folder inputs reject empty names, `/`, `.` and `..`, and the final child URL is validated to stay inside the intended parent directory.
