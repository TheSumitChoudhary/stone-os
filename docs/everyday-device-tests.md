# Everyday device acceptance tests

Stone OS is intended for multiple devices. Record the board or model, firmware, build revision, storage medium and input devices for each run. Record a result for each applicable case. A missing implementation is pending. A feature the target does not have is inapplicable. A pass on one target applies only to that target.

## Automated today

Run `make test` on Linux. The serial-shell cases use real guest input and disposable disks. The suite runs a signed download and an offline reboot on three QEMU `virt` configurations, using Cortex-A53 with 64 MiB, Cortex-A57 with 128 MiB and Cortex-A72 with 256 MiB. All three use the same virtual board and drivers.

| Workflow | Expected result |
| --- | --- |
| First boot and command discovery | The prompt lists help. Help explains how to inspect status, update and shut down. |
| Typing and pasting | Blank input is harmless. CR, LF and pasted CRLF submit each command once. Case, tabs and surrounding spaces are accepted. |
| Editing and cancellation | Backspace and Delete erase the visible character. Ctrl-U clears the line. Ctrl-C cancels even a fully typed shutdown or update. |
| Mistakes | Unknown and overlong commands give feedback. Invalid endpoints return usage. The next valid command works. |
| Offline or damaged storage | Help and shutdown remain available. A missing NIC or corrupt header produces a readable error. A failed update preserves the existing data. |
| Rolling updates | Two approved releases install in the same session. Both stored slots contain the expected bytes. The newest message is available after a reboot with no NIC. A separate ten-boot run verifies the installed bytes remain identical on every boot. |
| Interrupted updates and recovery | A forced reset after manifest approval and before the payload is delivered preserves the installed release and a retry succeeds. Other regression cases exercise a failed transfer, short response, read-only storage, a damaged slot, a cold boot and retry. A missing approval prevents a payload request. |

## Physical-device acceptance

The following cases are pending on physical hardware. Run them on each intended model when the relevant drivers and user interface are present. Use a recoverable test unit, an authorized test account and disposable test data. Preserve the current working system on a daily-use device.

| Capability | Action | Pass condition |
| --- | --- | --- |
| First use | Cold boot, complete setup, lock, unlock and reboot | Setup completes once. The user can find their way back to the home screen and their settings persist. |
| Power | Repeat sleep and wake using the supported controls, then shut down and cold boot | Input and display resume on each cycle. Shutdown completes and stored data survives. |
| Display and touch | Change brightness, rotate, tap edges, type and scroll on each supported display | Brightness and orientation follow settings. Input maps to the visible controls without dead areas. |
| External input | Connect and disconnect a supported keyboard, mouse or controller during use | Focus stays visible, navigation remains usable and disconnecting restores the built-in input path. |
| Fold, hinge or dock | Change posture or dock state while typing and during an update | The active task, typed text and update state survive. Output and focus move to the intended display. |
| Accessibility | Navigate without touch, enlarge text and enable supported speech or other assistive output | Essential controls have readable labels, visible focus and status feedback available through the supported accessibility path. |
| Wireless networking | Join a saved network, lose coverage, reconnect and switch networks during a download | The interface reports the connection state. A failed transfer leaves the active component intact. A retry succeeds. |
| Cellular devices | With a test SIM, place an ordinary call, exchange test messages and switch the data connection | Audio routes correctly, messages arrive once and data resumes. Capture carrier and modem firmware for the result. |
| Bluetooth and audio | Pair headphones, adjust volume, mute, disconnect and reconnect | The selected route and mute state are visible. Audio returns to the expected device after disconnect. |
| Notifications | Receive, dismiss and silence a test notification while unlocked and locked | Dismissal persists. Lock-screen disclosure follows the selected privacy setting. |
| Camera and microphone | Capture and reopen a test photo or recording, then revoke app access | The file opens after reboot. A subsequent capture requires permission again. |
| Applications | Open, switch, close and relaunch two supported apps, including after locking | Foreground state and focus are correct. Saved work is recoverable. |
| Files and storage pressure | Save, rename and reopen a test file. Repeat an update with insufficient writable space on a disposable volume | Existing files retain their contents. The update reports failure and leaves a bootable approved release. |
| Charging and battery | Plug and unplug supported charging hardware. Cross the target's low-battery threshold during an update | Charge state is visible. The device follows its documented low-power behavior and boots a verified release. |
| Time and locale | Change time zone, date format, language and keyboard layout, then reboot | Selected settings persist. Time and input are understandable in the chosen locale. |
| Authentication and privacy | Lock the device, attempt an invalid unlock and inspect private notifications and settings | Protected content stays inaccessible until valid authentication. Sensitive values stay out of routine logs. |
| Update and recovery | Install a tested release, interrupt a second one at documented checkpoints, then exercise the supported recovery path | The device returns to an approved, usable version. Record the active version and the state of test user data. |
| Responsiveness and endurance | Measure cold boot, wake latency, input latency and idle drain across a documented workload | Results meet the thresholds established for that model. Record distributions, run duration and any crashes or unexpected resets. |

## Release scenarios still pending

| Scenario | Acceptance condition |
| --- | --- |
| First boot with no SIM, Wi-Fi or marketplace service | The user can complete local setup, change settings, access recovery and later connect. |
| Calls and texts with limited service | On a carrier test setup, exercise incoming and outgoing calls, loss of coverage, interrupted calls and queued messages. Verify audio routing, call state and delivery without duplication. Test emergency routing only with the carrier's approved test facility. |
| App lifecycle | From a developer test account, upload a signed test app. Install, update and remove it from the marketplace on a disposable user profile. Existing phone settings and unrelated app data survive each operation. |
| App isolation and interrupted installs | An app with no permission cannot read contacts or replace system files. With a download interrupted, storage full or a package signed by a different key, the installed version stays usable. |
| Production update and recovery | Exercise production-equivalent release and test roles, revoked or expired metadata, version rollback, low battery, loss of power and damaged storage on each supported model. Record the working version, restored user data and recovery time. |

Each physical port needs its own result record and recovery procedure before a hardware support claim. The existing RestlessOS fold test concerns a different operating system.
