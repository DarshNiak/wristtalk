# WristTalk

Hold-to-talk voice messages between Apple Watches.

- `app/` is the watch app (SwiftUI, watchOS 10 or later)
- `server/` passes messages between watches and sends alerts (Node 20+, no dependencies)
- `.github/workflows/` builds the app on GitHub's Macs, so you don't need one

Messages are deleted once played, or after 24 hours. They are encrypted in transit
but not end to end: whoever runs the server could listen to waiting messages.

## Setup

1. **Push to GitHub.** The *Check* workflow tests the server and compiles the app. No Apple account needed.
2. **Host the server** anywhere that runs Node or Docker, has HTTPS and keeps files in `DATA_DIR`
   across restarts. Run one copy only.
3. **Join the Apple Developer Program**, then:
   - In Certificates, Identifiers & Profiles, register an App ID, such as `com.yourname.wristtalk`,
     and a second one ending in `.watchkitapp` with Push Notifications on.
   - Create an APNs key there. In App Store Connect, create an app with the first ID, and an
     API key with the Admin role under Users and Access > Integrations.
4. **Server settings** (environment variables): `APNS_KEY` (contents of the APNs .p8 file), `APNS_KEY_ID`,
   `APNS_TEAM_ID`, `APNS_TOPIC` (the ID ending in `.watchkitapp`). Optional: `MAX_USERS` (default 100).
5. **GitHub settings** (Settings > Secrets and variables > Actions):
   - Variables: `BUNDLE_ID` (the first ID), `SERVER_HOST` (such as `talk.example.com`, no `https://`), `TEAM_ID`
   - Secrets: `ASC_KEY` (contents of the App Store Connect .p8 file), `ASC_KEY_ID`, `ASC_ISSUER_ID`
6. **Run the TestFlight workflow** from the Actions tab, then invite yourself and friends in TestFlight.

Never commit a `.p8` file or paste one into a chat.
