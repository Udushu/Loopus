# Build, signing and TestFlight (owner guide)

Everything runs on GitHub Actions. You need a browser, an Apple Developer Program membership and this GitHub repository. No Mac.

Pinned tools (change deliberately, note in `CHANGELOG.md`):

| Tool | Version | Where |
|---|---|---|
| Runner | `macos-26` (Apple silicon) | `ios-ci.yml`, `testflight.yml` |
| Xcode | 26.6 (`/Applications/Xcode_26.6.app`) | same |
| XcodeGen | 2.49.1 (release zip) | same |
| fastlane | 2.243.0 | `Gemfile` |
| Ruby | 3.4 | `testflight.yml` |
| Linux Swift | `swift:6.2-noble` container | `core-test.yml` |

Apple currently requires uploads built with Xcode 26 / iOS 26 SDK or later. When Apple raises the requirement or GitHub removes the image, update `XCODE_APP` and `runs-on`, checking the runner image list at https://github.com/actions/runner-images.

## 1. One-time setup

Use the same Apple team you use for Loop, but **new** secrets and a **new** match repository. Do not reuse Loop's bundle ID or Loop's `Match-Secrets` repository.

### 1.1 Choose the bundle ID prefix
Pick a reverse-DNS prefix you control, for example `com.yourname`. The app's bundle ID becomes `<prefix>.loopus`.

### 1.2 App Store Connect API key
1. App Store Connect → Users and Access → Integrations → App Store Connect API → Team Keys → **+**.
2. Name `Loopus CI`, access **App Manager**.
3. Download the `.p8` file (only possible once). Note the **Key ID** and the **Issuer ID**.

### 1.3 Team ID
developer.apple.com → Account → Membership details → **Team ID** (10 characters).

### 1.4 Private match repository
1. On GitHub create a new **private**, empty repository named `Loopus-Match-Secrets` in the same account as this repo.
2. Create a personal access token that can read and write it:
   - Fine-grained token: repository access only `Loopus-Match-Secrets`, permission **Contents: Read and write**; or
   - Classic token with the `repo` scope (as in Loop's browser build).
   Set an expiry you will remember; renew it before it expires.
3. Choose a long random **match password**. It encrypts the certificate and profile in that repository. Store it in your password manager.

### 1.5 GitHub environment, secrets and variables
In this repository: Settings → Environments → **New environment** → `testflight`.
- Deployment branches: **Selected branches** → `main`.
- Required reviewers: add yourself (every run then needs your approval).

Environment **secrets** (Settings → Environments → testflight → Add secret):

| Name | Value |
|---|---|
| `TEAMID` | Team ID from 1.3 |
| `ASC_KEY_ID` | Key ID from 1.2 |
| `ASC_ISSUER_ID` | Issuer ID from 1.2 |
| `ASC_KEY_P8` | full text of the `.p8` file, including the BEGIN/END lines |
| `MATCH_PASSWORD` | password from 1.4 |
| `GH_PAT` | token from 1.4 |

Repository **variables** (Settings → Secrets and variables → Actions → Variables):

| Name | Value |
|---|---|
| `BUNDLE_ID_PREFIX` | e.g. `com.yourname` (no trailing dot) |
| `MATCH_REPO_NAME` | optional, defaults to `Loopus-Match-Secrets` |
| `BUILD_NUMBER_OFFSET` | optional integer added to the run number |

### 1.6 Create the identifier, certificate and profile
Actions → **testflight** → Run workflow → branch `main`, lane **certs** → approve the environment.

This registers `<prefix>.loopus` and `<prefix>.loopus.widget` (the Home Screen widget, ADR 0019), creates an Apple Distribution certificate (or reuses one already in the match repo) and an App Store provisioning profile for each, and stores them encrypted in `Loopus-Match-Secrets`.

**After the widget was added:** run **certs** once more before the next **beta**. It keeps the app's certificate and profile and adds the widget's. Otherwise **beta** stops with "match did not return a profile name for `<prefix>.loopus.widget`". No step on developer.apple.com is needed: the widget shares data with the app through a Keychain group, which App Store profiles already allow, not through an App Group.

Note: a team can hold only a few distribution certificates. If certificate creation fails with a limit error, revoke an unused one at developer.apple.com → Certificates. Do not revoke the one your Loop builds use unless you are prepared to rebuild Loop.

### 1.7 Create the app record (browser only; the API cannot do this)
1. App Store Connect → Apps → **+** → New App.
2. Platform iOS, Name e.g. `Loopus` (must be unique on the App Store; if taken use something like `Loopus Analytics`; the home-screen name stays "Loopus"), language English, Bundle ID `<prefix>.loopus`, SKU `loopus`, User Access Full.
3. Accept any pending agreements under Business (they block uploads).

### 1.8 Internal testers
App → TestFlight → Internal Testing → **+** group, e.g. `Owner`, add yourself. Install the TestFlight app on your iPhone.

## 2. Build and upload

Actions → **testflight** → Run workflow → `main`, lane **beta** → approve.

The lane: creates a temporary keychain → downloads the certificate and profile with match (read-only) → sets manual signing on the app and widget targets → archives Release with build number = run number + offset → exports the IPA → uploads with the API key → deletes the keychain. The run ends once the upload succeeds; it does not wait for App Store Connect to process the build. TestFlight emails you when the build is ready.

Export compliance is pre-answered: `ITSAppUsesNonExemptEncryption = NO` (the app uses only system HTTPS).

An upload is not a success by itself. Done means: the build shows **Ready to Test** in TestFlight and installs and opens on your iPhone. This is the Phase 0 exit gate.

## 3. Ongoing

- **90-day expiry:** TestFlight builds expire after 90 days. Run the **beta** lane again to make a fresh build.
- **Certificate lifecycle:** distribution certificates last one year, profiles one year. When expired, delete the expired files from the match repo (or run `fastlane match nuke distribution` only if you understand it revokes certificates) and run **certs** again.
- **PAT expiry:** renew `GH_PAT` before it expires.
- **Build numbers:** must always increase. If you ever delete and recreate the workflow, set `BUILD_NUMBER_OFFSET` above the last uploaded build.

## 4. Costs and limits

- No paid services are used beyond the Apple Developer Program.
- GitHub-hosted macOS minutes are charged at a higher rate than Linux minutes for private repositories and draw on your plan's included minutes. `ios-ci` takes roughly 10–20 minutes, `testflight` roughly 10–15 minutes (processing by Apple happens after the run ends). Check Settings → Billing for usage. `core-test` runs on Linux and is cheap.

## 5. Troubleshooting

| Symptom | Likely cause / fix |
|---|---|
| "Missing secrets/variables" in first step | Add the listed secret to the `testflight` **environment** (not repository secrets) or the variable. |
| Job never starts / waiting | Approve the deployment under the run's "Review deployments". Runs from branches other than `main` are skipped. |
| match: authentication or 404 on git clone | `GH_PAT` lacks access to `Loopus-Match-Secrets`, or the repo name/owner differs (`MATCH_REPO_NAME`). |
| match: "Couldn't decrypt the repo" | `MATCH_PASSWORD` differs from the one used when **certs** ran. |
| "No profile for bundle ID" in beta | Run **certs** first; check `BUNDLE_ID_PREFIX` matches. |
| "match did not return a profile name for …loopus.widget" | Run **certs** once after the widget was added (1.6). |
| Upload: "No suitable application records" | Create the app record (1.7) with the exact bundle ID. |
| Upload: agreement or invalid SDK errors | Accept agreements in App Store Connect; update the pinned Xcode. |
| Run is green but the build is not in TestFlight | Apple is still processing it, or processing failed: check App Store Connect → TestFlight and your email from Apple. Rerun only if the build never appears. |
| `ios-ci` cannot find a simulator | Runner image changed; see the "Pick simulator" log and update `XCODE_APP`. |

## 6. What CI artifacts contain

`ios-ci` uploads `screenshots` (demo screens, synthetic data) and `xcresult` (test results, build log). Neither contains secrets or real health data. `testflight` uploads nothing.
