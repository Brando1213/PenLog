# PenLog for iPhone

Logs doses from the AEI-03 (QTLT) Bluetooth injection pen automatically, including with the
app in the background. It only listens to the pen and never sends it commands.

## 1. Build the .ipa (free, on GitHub)

1. Make a free account at github.com.
2. Create a new repository named `PenLog` (Public is simplest: public repos get free build minutes).
3. On the repo page click **Add file → Upload files**, and drag in **everything inside this folder**,
   including the hidden `.github` folder. (If Windows hides it, enable View → Show → Hidden items.)
   Commit to the `main` branch.
4. Open the **Actions** tab. The "Build unsigned IPA" run starts by itself (or click it → **Run workflow**).
5. When it shows a green check (about 5–10 minutes), open the run and download **PenLog-ipa**
   at the bottom. Unzip it to get `PenLog.ipa`.

If the run fails, open the failed step, copy the red error text, and paste it to Claude.

## 2. Install on your iPhone (free Apple ID)

1. On your PC, install **iTunes** (from apple.com, not the Microsoft Store version) and **Sideloadly** (sideloadly.io).
2. Plug the iPhone in with a cable and tap **Trust** on the phone.
3. Open Sideloadly, drag in `PenLog.ipa`, enter your Apple ID email, click **Start**,
   and sign in when asked (Sideloadly signs the app with your Apple ID).
4. On the iPhone: Settings → General → VPN & Device Management → your Apple ID → **Trust**.
5. Turn on Developer Mode if asked: Settings → Privacy & Security → Developer Mode → On (the phone restarts).

A free Apple ID signature lasts **7 days**. Re-run Sideloadly before then; your logged doses are kept.

## 3. Use it

1. Open PenLog and allow Bluetooth and notifications.
2. Pens tab → **Add a pen** → wake the pen → tap **QTLT-AEI-03-EN**.
3. That's it. Whenever you wake the pen, iOS reconnects PenLog in the background, logs each dose
   and shows a "Dose logged" notification.
4. Don't swipe PenLog away in the app switcher: iOS then stops waking it until you open it again.

Doses made while the phone wasn't connected are detected on the next connection from the pen's
plunger position and added as "offline" doses, so you can set the time yourself.

## Files

- `project.yml`: project definition (turned into an Xcode project by XcodeGen during the build)
- `.github/workflows/build.yml`: cloud build on a GitHub macOS machine
- `PenLog/`: the app source (SwiftUI + CoreBluetooth)
