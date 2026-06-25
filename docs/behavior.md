# Behavior

The app uses a small state machine around Webex activity and the saved GUI
settings.

## Configurable Triggers

- Show when a call or meeting starts.
- Show when a call or meeting ends.
- Show periodically during calls.
- Allow periodic banners while screen sharing.

Multiple triggers can be enabled at the same time.

## Sound

If sound is enabled, each banner plays the configured macOS sound. The sound list
is loaded from the normal user, local, and system sound folders:

- `~/Library/Sounds`
- `/Library/Sounds`
- `/System/Library/Sounds`

## Periodic Reminder Rules

1. When a call or meeting starts, the periodic timer starts if periodic
   reminders are enabled.
2. When the configured frequency elapses, the app checks whether a banner may be
   shown.
3. If screen sharing is active and screen-sharing banners are disabled, the due
   reminder pauses.
4. When screen sharing stops, the paused reminder appears immediately if the call
   is still active.
5. After a periodic reminder is shown, the next timer starts from that reminder
   time.
6. When the call or meeting ends, the end trigger is evaluated independently of
   the periodic timer.

## Detection

Webex does not provide a simple local event API for this workflow, so the app
uses two local signals:

- visible Webex window metadata
- Webex desktop logs under `~/Library/Logs/SparkMacDesktop`

The log fallback detects active-call, call-ended, and screen-sharing markers.
Window detection may require macOS Screen Recording permission.

## Window And Status-Bar Behavior

The background LaunchAgent runs as a small status-bar app. Closing the settings
window only hides the window. The reminder detector keeps running until the
service is stopped from the GUI, status-bar menu, or `launchctl`.
