# USB wake validation

Run `bash Tests/Enrollment/run.sh`, `bash Tests/EnrollmentStorage/run.sh`,
`bash Tests/Recognition/run.sh`, `bash Tests/UnlockFlow/run.sh`, and
`bash Tests/LockScreenSecurity/run.sh` before the hardware check. These use
synthetic input and do not open the camera, read real credentials, or post keys.

Build a local app with `GAZE_ARCHS=arm64 bash build.sh` on Apple silicon. See
[the build prerequisites](../CONTRIBUTING.md#build) for Xcode and signing. Keep the
compiled face model from the build you already use in `Resources/FaceEmbedding.mlmodelc`;
without it the fallback cannot unlock the Mac. Prefer the original signing identity
for an in-place upgrade. If intentionally testing a locally self-signed build,
keep the same bundle identifier and vault service, and back up the original bundle.
Reusing a self-signed certificate does not preserve Keychain authorization when
the code hash changes. For routine updates, use the same Apple-issued signing
identity. Gaze does not request Keychain access on
startup. If an existing record now needs authorization, open **Settings → Restore
Keychain Access** and choose **Always Allow** for Gaze in any macOS prompts. macOS can
still require separate approval for separate records after a signing change. Do not
enter the Mac login password again in Gaze unless it is missing or no longer matches.
On a clean setup, Touch ID can approve face enrollment without typing a password
for that step. macOS may still require owner authentication for permission changes.
Check that your existing
enrollment is visible and that Camera, Accessibility, and any required Input
Monitoring permissions are granted before testing sleep. Do not reset the vault
or change system authentication configuration for this check. Test only one
running copy of Gaze at a time.

## One hardware pass

Before sleeping, choose **Unlock → Account password → Check Unlock** while at the desktop.
If macOS asks for Keychain access, grant it there. Use **Change** only if the saved
password no longer matches. A stale password stops normal scanning before the camera opens. In
**Security → Permissions**, check both Camera and Accessibility. Open **Test
Recognition** from the Unlock pane to check the enrolled camera while unlocked,
without changing your enrollment.

1. Connect the USB camera in your usual dock and lid configuration. In setup or **Add a Face**, select the **USB** camera and start enrollment. Look straight, turn slightly left, then right. Saving a face on that webcam enables **Allow USB cameras** and binds that face to the webcam. If you already enrolled on that webcam, keep the existing enrollment and check that **Allow USB cameras** is on.
2. Use **Sleep** from the Apple menu and wait for the same sleep/dock state that previously failed. Wake the display once, then stop typing or clicking. Expect the camera to start and the Gaze panel to show scanning; follow the movement prompt if one is configured. Use your normal macOS credential if it does not unlock. Use actual system sleep, not just **Lock Screen**.
3. If it fails, collect the last test's timeline with the command below. No second attempt is needed to distinguish a missed trigger, camera startup or frame delivery failure, and a recognition or password-submission result.

```sh
log show --last 15m --info --style compact --predicate 'subsystem == "com.gazeunlock.Gaze" AND category == "LockWatcher"'
```

Look for `Woke to a locked screen`, `Selected enrolled camera: transport=usb`,
`First fresh camera frame ready`, and `timing attempt ended outcome=unlocked`. If discovery
times out, a subsequent AVFoundation connection event for an enrolled USB camera
may restart scanning once within 30 seconds of wake. An unavailable camera is not a face rejection.
`--scan-only` can verify the same
recognition path without password submission, but does not prove the Mac unlocked.
`Detected display wake while the console was still locked` indicates that Gaze
noticed the main display coming back through its locked-session check, even without a wake notification.

If the display is still on after the camera stops scanning, move the mouse or trackpad,
click once, or press Shift if Input Monitoring is enabled. These triggers are observed
without intercepting input. Gaze waits briefly for clicks to finish, then starts one fresh
scan with new camera frames. The camera stays off while waiting. Ordinary key presses
and clicks do not cancel an active scan. Look for
`Camera scan ended; waiting for mouse or Shift activity` and then `Mouse or Shift activity
on a locked screen` in the log.

You can use macOS authentication while face scanning. Only a verified face can make Gaze
replace the contents of the lock-screen field and submit the saved credential; it does this
at most once per lock. If macOS does not confirm unlock, use your normal authentication.
Gaze pauses automatic unlock and checks the saved credential noninteractively after you
return to the desktop. Use **Change** if the saved value is confirmed wrong, or **Check Unlock**
if it could not be verified. A failed credential submission is not a face rejection.

## No-movement mode

**Movements → No movement with basic replay checks** retains the existing opt-in.
It needs a short continuous full-face match on the enrolled camera. Visible, enclosing
rectangles on three consecutive frames block the attempt; suspect frames cannot complete
the match hold. The old classifier is not run in this mode. Choosing one or two movements
restores the original checks; App Lock and approval checks are unchanged.
A crop with no visible border, a flat print or a video can still pass. This is not liveness verification.

On this Mac, the offline benchmark flagged 0 of 400 LFW portraits and detected 357 of 357
paper frames and 357 of 357 screen frames composited on those portraits. The remaining 43
portraits did not have enough space around the face for the test composite. Rectangle inference
took 1.90 ms at the median and 2.16 ms at p95. These are single-frame, synthetic border results,
not measured false-rejection or attack-acceptance rates on a real webcam.

```sh
xcrun swiftc -O -parse-as-library Sources/Recognition/{DeviceBezelGate,FaceAligner}.swift \
  Tests/UnlockFlow/ReplayBorderBenchmark.swift -o build/replay-border-benchmark
build/replay-border-benchmark /path/to/public-portraits
```
