# Naga Mac

Swift app for Razer Naga mice. Read README.md for the layout, the commands and how the mice behave.

- Never test writes on a profile the user uses. Create a spare onboard profile, then delete it, as `nagactl selftest` does. Quit the installed app before a hardware test and reopen it after.
- Every new setting needs a write, a read-back check, a line in `nagactl selftest`, and an answer in `SimulatedMouse`.
- What differs between mice belongs in `MouseModel`. Views ask the model what it has and never compare names. Only set `isTested` for a mouse that passed both hardware tests.
- `UITest.swift` types and clicks in the real window during `scripts/app-selftest.sh`. `SHOTS=<folder>` also saves pictures.
- `Demo.swift` runs the app on simulated mice with `-demo <scene>`. The README pictures come from it, so nothing personal ends up in them.
- `com.pouria.nagamac` has to stay, because people's settings are stored under it. The same goes for the `mice` key in UserDefaults.
- Hidden shortcuts for Mac actions arrive without saying which mouse sent them, so no two mice may share one.
- Don't open Apple's own preference files in the scanner. Some block on a permission prompt.
- The project builds with the Command Line Tools alone, so there is no Xcode project. Run tests with `scripts/test.sh`.
- Serial numbers are private. Keep them out of issues, logs and commits.
