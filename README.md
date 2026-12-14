# ShieldPad — iPadOS Safari Ad & Popup Blocker

ShieldPad is a native iPadOS / iOS SwiftUI app that combines **two complementary Safari blocking engines** to stop both standard display ads and stubborn JavaScript popups on any website:

1. **ShieldPad Content Blocker (`SFContentBlocker`)**
   - Compiles 200+ network, popunder, tracker, and cosmetic CSS rules directly into Apple WebKit bytecode for fast, low-battery blocking before ad requests even leave your iPad.
   - Blocks major ad networks (DoubleClick, AdSense, Taboola, Outbrain, Criteo, Amazon Ads, etc.), popunder/redirect networks (PopAds, PopCash, PropellerAds, Adsterra, ExoClick, HilltopAds, Clickadu, etc.), and third-party trackers.
   - Supports dynamic custom blocked domains and site allowlists from the iPad app.

2. **ShieldPad Popup Shield (`Safari Web Extension`, Manifest V3)**
   - Runs at `document_start` in the page's MAIN world (`page-guard.js`) to stop unsolicited `window.open()` popups, popunders, synthetic hidden `<a target="_blank">.click()` popups, and dialog spam loops—while keeping legitimate OAuth/payment popups working.
   - Neutralizes transparent full-screen clickjacking overlays, dynamically injected ad iframes, and scroll-locking modals (`content.js`).
   - Includes a Safari address-bar popover with live blocked counts, per-site pause toggle, and an interactive **Zap Element on Page** tool to tap and permanently hide any custom banner or popup on any website.

---

## Project Layout

```text
ShieldPad/
├── project.yml                          # XcodeGen project specification (3 targets)
├── Shared/
│   ├── SharedConstants.swift            # Dynamic bundle IDs & App Group helpers
│   ├── ProtectionSettings.swift         # Shared settings & domain normalizer
│   └── RuleEngine.swift                 # Dynamic WebKit Content Blocker compiler
├── ShieldPadApp/                        # Native iPadOS SwiftUI app
│   ├── ShieldPadApp.swift
│   ├── ViewModels/ShieldViewModel.swift
│   └── Views/ContentView.swift
├── ShieldPadBlocker/                    # Safari Content Blocker extension
│   ├── ContentBlockerRequestHandler.swift
│   └── Resources/blockerList.json       # Pre-generated 200+ WebKit rules
├── ShieldPadWebExtension/               # Safari Web Extension (MV3)
│   ├── SafariWebExtensionHandler.swift
│   └── Resources/
│       ├── manifest.json
│       ├── background.js
│       ├── page-guard.js                # MAIN-world popup/popunder interceptor
│       ├── content.js                   # Cosmetic cleanup, clickjacking & Element Zapper
│       └── popup.{html,css,js}
├── scripts/
│   └── generate_blocker_list.py         # Regenerates & validates blockerList.json
└── .github/workflows/
    └── build-ipa.yml                    # Automated macOS Xcode cloud build -> .ipa
```

---

## Build & Install From Windows (No Mac Required)

Because Apple requires Xcode on macOS to compile iPad apps, this repo includes a GitHub Actions workflow that builds `ShieldPad-unsigned.ipa` in the cloud:

1. **Create a GitHub repository** and push this `ShieldPad` folder to the `main` branch:
   ```powershell
   git init
   git add .
   git commit -m "Initial ShieldPad iPad ad and popup blocker"
   git branch -M main
   git remote add origin https://github.com/<your-username>/ShieldPad.git
   git push -u origin main
   ```
2. Open your repo on GitHub → **Actions** tab → click the **Build ShieldPad iPadOS IPA** run.
3. Once it finishes, download the **`ShieldPad-unsigned-ipa`** artifact and unzip it to get `ShieldPad-unsigned.ipa`.
4. **Install on your iPad from Windows**:
   - Connect your iPad to your Windows PC via USB.
   - Open **[Sideloadly](https://sideloadly.io/)** or **[AltServer / AltStore](https://altstore.io/)** on Windows.
   - Select `ShieldPad-unsigned.ipa` and sign in with your Apple ID to sign and install it onto your iPad.
   - *(Tip for free Apple IDs: in Sideloadly's Advanced Options, keep "Remove limitation on supported devices" unchecked and let Sideloadly automatically sign all embedded extensions.)*
5. On your iPad, go to **Settings → General → VPN & Device Management** and trust your Apple ID developer profile.

---

## Build on a Mac with Xcode

```bash
brew install xcodegen
xcodegen generate
open ShieldPad.xcodeproj
```

Select your Apple Team under **Signing & Capabilities** for all 3 targets (`ShieldPad`, `ShieldPadBlocker`, `ShieldPadWebExtension`), pick your connected iPad, and press **Run (`Cmd + R`)**.

---

## Enable Both Extensions on iPad

After installing ShieldPad on your iPad:

1. Open **Settings → Apps → Safari → Extensions** *(or Settings → Safari → Extensions on iPadOS 16–17)*.
2. Enable **ShieldPad Content Blocker**.
3. Enable **ShieldPad Popup Shield**.
4. Tap **ShieldPad Popup Shield → All Websites → Allow**.
5. Open any webpage in Safari! Tap the **Extensions (puzzle/AA) button** in Safari's address bar → **ShieldPad Popup Shield** to see live blocked counts or tap **Zap Element on Page** to remove any stubborn element.

---

## Customizing Built-In Rules

To add more domains or CSS selectors to the default ruleset:

1. Edit the lists in `Shared/RuleEngine.swift`.
2. Regenerate and validate `ShieldPadBlocker/Resources/blockerList.json`:
   ```powershell
   python scripts/generate_blocker_list.py
   ```
