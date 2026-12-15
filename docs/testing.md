# Testing

Use these tests in order. They isolate the overlay, reminder logic, service
state, and Webex detection.

## 1. Open The App

```sh
open "$HOME/Applications/Walk Reminder.app"
```

Use **Test Banner**. Expected result: one custom overlay near the top of the
screen. If sound is enabled, the selected sound should play at the same time.

The same test is available from Terminal:

```sh
./scripts/test-overlay.sh
```

## 2. Start Or Stop The Background Service

Use the GUI **Start Service** and **Stop Service** buttons.

When the service is running, the app also appears in the macOS status bar. Close
the settings window and reopen it from that menu; reminders should continue
running.

Terminal status check:

```sh
launchctl print "gui/$(id -u)/local.walk-reminder"
```

Expected result when running: `state = running`.

## 3. Test The Reminder State Machine

```sh
./scripts/self-test.sh
```

Expected result: one overlay reminder and one logged cooldown skip:

- one paused periodic reminder after simulated screen sharing stops
- one call-ended reminder skipped because it happens before the configured
  frequency has elapsed

This test does not use Webex. If this works but live meetings do not, the issue
is Webex detection.

## 4. Test Webex Detection During A Live Meeting

Join your own Webex room, then run this while the meeting is still active:

```sh
./scripts/debug.sh
```

Expected result:

```text
active=true
```

For Webex Desk or paired-device calls, check `activeLogCallCount=`. When one
Desk call ends while another is active, the background log should contain a
`call ended count=` line while detection remains active for the newer call.

The app also tails Webex desktop logs as a fallback. Background detector events
are written here:

```text
~/Library/Logs/walk-reminder.log
```

Look for lines like:

```text
call detected active=true
showing end reminder
```

If you see `No visible Webex windows found`, window detection needs Screen
Recording permission. Grant it to:

```text
~/Applications/Walk Reminder.app
```

Location:

```text
System Settings -> Privacy & Security -> Screen Recording
```

## 5. Fast Live Meeting Test

1. Open the app.
2. Enable **Show periodically during calls**.
3. Set the frequency to `1` minute.
4. Save Settings.
5. Start Service.
6. Join your own Webex room.
7. Wait a little over 1 minute and confirm the banner appears.
8. Share your screen before the next minute mark.
9. If **Allow periodic banner while sharing screen** is off, confirm the banner
   waits until sharing stops.
10. Stop sharing and confirm the paused banner appears.
11. End the meeting. If another banner appeared less than the configured
    frequency ago, confirm the end banner is skipped. Otherwise, confirm the end
    banner appears if that trigger is on.

After testing, set the frequency back to your normal value, usually `30`.

## 6. Sound Test

1. Open the app.
2. Enable **Play sound with banner**.
3. Choose a sound from the popup.
4. Use **Preview Sound** to hear only the selected sound.
5. Use **Test Banner** to verify the banner and sound together.

## Optional: Test macOS Notifications

Notifications are not used for normal reminders, but this diagnostic remains:

```sh
./scripts/test-notification.sh
```
