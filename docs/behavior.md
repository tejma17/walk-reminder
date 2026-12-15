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
2. The configured frequency is a global minimum gap between walk banners. Join,
   periodic, deferred, and end banners all respect this gap.
3. If screen sharing is active and screen-sharing banners are disabled, the due
   reminder pauses.
4. When screen sharing stops, the paused reminder appears immediately if the call
   is still active and the configured frequency has elapsed since the previous
   banner.
5. After a periodic reminder is shown, the next timer starts from that reminder
   time.
6. When the call or meeting ends, the end trigger is evaluated, but it is skipped
   if another walk banner was shown less than the configured frequency ago.

This means if a 30-minute stretch reminder appears during a call and the call
ends 5 minutes later, the end banner is skipped.

## Detection

Webex does not provide a simple local event API for this workflow, so the app
uses two local signals:

- visible Webex window metadata
- Webex desktop logs under `~/Library/Logs/SparkMacDesktop`

The log fallback detects active-call, call-ended, and screen-sharing markers.
Window detection may require macOS Screen Recording permission.

For Webex Desk and other paired-device calls, the detector tracks Webex log
`callId` values independently. A Desk call is considered active when the logs
show call activity with paired-device evidence such as `CLOUDBERRY`,
`Cloudberry Meeting Bridge Call`, `Personal Mode Zero Touch Meeting`,
`isPairedCall: 1`, or `startCallTimer`. A Desk call is considered ended when the
same `callId` changes to `active :0 canJoin: 0`, `CallDisconnected`, or
`CallTerminated`.

Because calls are tracked by `callId`, an end banner can appear for one Desk
call even if another Webex call was joined a few seconds earlier and remains
active. The global banner frequency still applies, so this end banner is skipped
if a reminder was already shown too recently.

## Window And Status-Bar Behavior

The background LaunchAgent runs as a small status-bar app. Closing the settings
window only hides the window. The reminder detector keeps running until the
service is stopped from the GUI, status-bar menu, or `launchctl`.
