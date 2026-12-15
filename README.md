# Walk Reminder

A local macOS Webex reminder app that shows a custom on-screen banner so you can
take a short walk after calls or during long meetings.

## What It Does

- Runs as a normal macOS app at `~/Applications/Walk Reminder.app` when
  installed from source.
- Runs a background LaunchAgent only when the service is started.
- Lets you choose any combination of these banner triggers:
  - when a Webex call or meeting starts
  - when a Webex call or meeting ends
  - periodically while a call is active
  - periodically even while you are sharing screen
- Lets you edit the periodic frequency, banner title, banner description, and
  banner color.
- Lets you enable or disable banner sounds and choose from existing macOS sound
  files.
- Shows a status-bar menu while the service is running.
- Closing the settings window hides it; reminders keep running until you use
  Stop Service.
- If periodic reminders are enabled but screen-sharing reminders are disabled,
  a due reminder pauses while you share and appears after sharing stops once the
  configured frequency gap is satisfied.
- Applies the configured frequency as a minimum gap between all walk banners,
  including call-start, periodic, deferred, and call-end banners.

## Install

```sh
./scripts/install.sh
```

This installs and starts:

```text
~/Applications/Walk Reminder.app
~/Library/LaunchAgents/local.walk-reminder.plist
```

## Open The GUI

Open the app from Finder, Spotlight, or Terminal:

```sh
open "$HOME/Applications/Walk Reminder.app"
```

The app window includes:

- trigger checkboxes
- periodic frequency in minutes
- editable banner title and description
- banner color picker
- sound checkbox and sound picker
- Save Settings
- Start Service
- Stop Service
- Test Banner

When the background service is running, Walk Reminder also appears in the macOS
status bar. From that menu you can reopen settings, test the banner, start the
service, or stop the service.

Settings and diagnostic logs stay on your Mac. Settings are stored here:

```text
~/Library/Application Support/Walk Reminder/config.json
```

## Build

```sh
./scripts/build.sh
```

The compiled binary is written to:

```text
build/walk-reminder
```

## Test

Start with the dedicated testing guide:

[docs/testing.md](docs/testing.md)

Quick overlay test:

```sh
./scripts/test-overlay.sh
```

If sound is enabled in settings, the overlay test also plays the selected sound.

Debug Webex detection:

```sh
./scripts/debug.sh
```

## Share With Colleagues

See [docs/distribution.md](docs/distribution.md) for GitHub, release zip, and
Homebrew Cask workflows.

Create a release zip:

```sh
./scripts/package.sh 1.0.0
```

## Service Status

From the GUI, use the status line and Start/Stop buttons.

From Terminal:

```sh
launchctl print "gui/$(id -u)/local.walk-reminder"
```

Logs:

```text
~/Library/Logs/walk-reminder.log
~/Library/Logs/walk-reminder.err.log
```

## Screen Recording Permission

The app can detect many Webex events from local Webex logs, but window detection
may need Screen Recording permission.

Grant permission to:

```text
~/Applications/Walk Reminder.app
```

Location:

```text
System Settings -> Privacy & Security -> Screen Recording
```

## Battery Use

Battery impact should be very low. The background service polls local Webex
state and local log files every few seconds, performs no network calls, and only
draws the banner when it needs to show a reminder. During idle time CPU should
sit near 0%.

## Uninstall

```sh
./scripts/uninstall.sh
```

## Project Layout

```text
walk-reminder/
  Sources/WalkReminder/WalkReminder.swift
  Resources/Info.plist
  Resources/Icons/
  Packaging/Homebrew/Casks/walk-reminder.rb.template
  scripts/build.sh
  scripts/install.sh
  scripts/package.sh
  scripts/uninstall.sh
  scripts/debug.sh
  scripts/test-overlay.sh
  scripts/test-notification.sh
  scripts/self-test.sh
  docs/behavior.md
  docs/distribution.md
  docs/testing.md
  README.md
```
