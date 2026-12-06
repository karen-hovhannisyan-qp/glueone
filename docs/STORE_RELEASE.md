# Putting Glu-One on the App Store and Google Play

The project builds, signs and uploads both apps automatically (GitHub Actions + fastlane). What it can't do is
anything that needs your identity: the developer accounts, agreements, certificates, regulatory papers and the
final "Submit for review" click. This guide lists those steps in the order that avoids waiting.

Plan for **3 to 6 weeks** before the first public release. The slow parts are the D-U-N-S number and account
verification (1 to 2 weeks), Yuwell's IP whitelist and authorisation letter, regulatory documents, and the first
store reviews.

| Built and ready in this project | Only you can do |
|---|---|
| Release pipeline: `.github/workflows/release-android.yml`, `release-ios.yml` | Apple Developer and Google Play organisation accounts |
| CI on every push: server tests, portal, app analysis/tests, Android and iOS builds | Signing keys and certificates (commands below) |
| Platform setup script: IDs, permissions, capabilities, icons (`app/tool/configure_platforms.py`) | Firebase project (push) |
| Store listing text in English and Arabic (`app/fastlane/metadata`) | Server, domain, Yuwell IP whitelist |
| App icon, Play feature graphic (`app/branding`) | Screenshots, regulatory documents, review submission |
| Privacy policy, terms, support and account-deletion pages on your server | Replacing every `[PLACEHOLDER]` with your company's details |
| App Review demo accounts with live simulated readings (`server/api/src/seed-review.js`) | Answering the stores' questionnaires (answers prepared below) |

---

## 0. Decide and request first (these take the longest)

1. **Is Glu-One a medical device where you sell it?** A CGM app that shows readings and raises low-glucose alarms
   is regulated as medical-device software in most markets (EU MDR, US FDA, and many national authorities that
   follow them). Ask your regulatory adviser for each country you will list the app in. This decides two store
   answers:
   - **Regulated:** on Google Play you declare *Medical Device Apps* and must show proof of clearance on request
     (in the EU also the manufacturer, SRN, UDI-DI and instructions for use). Apple reviews medical apps under
     guideline 1.4.1 and asks for the clearance. Have the documents as PDFs before you submit.
   - **Not regulated** (rare for this kind of app): Google requires this exact sentence in the description:
     "This app is not a medical device and does not diagnose, treat, cure, or prevent any medical condition."
   Limit the countries in both stores to the ones you are cleared for.
2. **Yuwell's written authorisation** to sell the AT5 under the Glu-One name and to ship their SDK inside your app.
   Apple may ask for it; Google may too. Also ask Yuwell to whitelist your server's IP (step 1).
3. **D-U-N-S number** for your company (free, from Dun & Bradstreet; 1 to 2 weeks). Both stores need it for an
   organisation account. Google Play **requires** an organisation account for medical apps; a personal account
   will be rejected.
4. **Company details** for the listings and legal pages: legal name, address, support email and phone.

---

## 1. The server

The app, the portal and the legal pages all live on your server (`server/`).

1. A Linux server with a **fixed public IP** (Yuwell whitelists it), 2 GB RAM or more, Docker installed.
2. Point a domain at it, for example `api.yourcompany.com`.
3. On the server:
   ```bash
   git clone <your repo> glu-one && cd glu-one/server
   cp .env.example .env        # fill it in; the comments explain each value
   mkdir secrets               # service account JSON, Apple keys (steps 2, 4.6, 5.7)
   docker compose up -d --build
   ```
4. Send the server's IP to Yuwell for the SSN whitelist.
5. Replace the placeholders in `server/api/public/legal/*.html` (company name, address, emails, retention periods)
   and have a lawyer check the privacy policy and terms for your countries. Rebuild: `docker compose up -d --build`.
6. Check these open in a browser (the stores link to them):
   `https://<domain>/privacy`, `/privacy?lang=ar`, `/terms`, `/support`, `/delete-account`, `/portal/`, `/healthz`.
7. Sign in to the portal with `BOOTSTRAP_ADMIN_EMAIL`, set your password and authenticator, then add your team.
8. Review accounts (step 6 explains why):
   ```bash
   docker compose exec api sh -c "REVIEW_EMAIL=review@yourcompany.com REVIEW_PASSWORD='<12+ characters>' DEMO_PATIENT_EMAIL=demo.patient@yourcompany.com node src/seed-review.js"
   ```
   then set `DEMO_FEED_EMAILS=demo.patient@yourcompany.com` in `.env` and `docker compose up -d`.

---

## 2. Firebase (push notifications for family alerts)

1. [console.firebase.google.com](https://console.firebase.google.com) → Add project "Glu-One" (Analytics not needed).
2. Add an **Android app**, package `com.gluone.app`. Add an **iOS app**, bundle id `com.gluone.app`. You don't need
   to download the config files: the build reads the values from GitHub variables instead.
3. Project settings → General → note *Project ID* and *Project number* (= sender ID), and for each app its
   *App ID* and *Web API key* (the Android and iOS keys differ). They go into GitHub variables (step 3).
4. Project settings → Cloud Messaging → Apple app configuration → upload the **APNs authentication key** (step 5.6).
5. Project settings → Service accounts → Generate new private key. Save it on the server as
   `server/secrets/google-service-account.json` and set `FCM_PROJECT_ID` in `.env`. The same service account
   checks Google Play purchases (step 4.6).

Without Firebase the app still works; family alerts by push are off.

---

## 3. GitHub: secrets and variables

Push the project to a **private** GitHub repository. Then Settings → Environments → New environment `release`
(optionally require your approval before each release), and add:

**Variables** (Settings → Secrets and variables → Actions → Variables)

| Name | Value |
|---|---|
| `GLUONE_SERVER_URL` | `https://api.yourcompany.com` (required) |
| `APPLE_TEAM_ID` | 10-character Team ID (developer.apple.com → Membership) |
| `APP_BUNDLE_ID`, `ANDROID_PACKAGE` | only if not `com.gluone.app` (choose before the first release; can't change later) |
| `FIREBASE_PROJECT_ID`, `FIREBASE_SENDER_ID` | from step 2 |
| `FIREBASE_ANDROID_APP_ID`, `FIREBASE_ANDROID_API_KEY` | from step 2 |
| `FIREBASE_IOS_APP_ID`, `FIREBASE_IOS_API_KEY` | from step 2 |
| `FLUTTER_VERSION` | optional, pins Flutter (for example `3.47.8`); empty = latest stable |
| `BUILD_NUMBER_OFFSET` | optional, added to the run number if you uploaded builds by hand before |
| `PLAY_RELEASE_STATUS` | `draft` until the app is live, then `completed` |

**Secrets** (same page → Secrets)

| Name | From |
|---|---|
| `ANDROID_KEYSTORE_BASE64`, `ANDROID_KEYSTORE_PASSWORD`, `ANDROID_KEY_ALIAS`, `ANDROID_KEY_PASSWORD` | step 4.2 |
| `PLAY_SERVICE_ACCOUNT_JSON` | step 4.6 (whole JSON file content) |
| `IOS_DIST_CERT_P12_BASE64`, `IOS_DIST_CERT_PASSWORD` | step 5.3 |
| `ASC_KEY_ID`, `ASC_ISSUER_ID`, `ASC_KEY_P8_BASE64` | step 5.4 |

The CI workflow runs on every push. The release workflows run from the Actions tab (**Run workflow**) or when you
push a tag such as `v1.0.0`.

---

## 4. Google Play

### 4.1 Account
[play.google.com/console](https://play.google.com/console) → create an **Organisation** developer account
(US$25, D-U-N-S required, identity verification). Google now also asks developers to verify their identity and
register app package names in Play Console before submitting; do that for `com.gluone.app` when prompted.

### 4.2 Upload key
On any computer with Java:
```bash
keytool -genkeypair -v -keystore upload-keystore.jks -keyalg RSA -keysize 4096 -validity 10000 -alias upload
base64 -w0 upload-keystore.jks    # macOS: base64 -i upload-keystore.jks
```
Put the base64 text in `ANDROID_KEYSTORE_BASE64`, the passwords and alias in the other three secrets. Keep the
`.jks` file and passwords in a password manager; never commit them. Google holds the real app-signing key (Play
App Signing); if the upload key is ever lost, Play support can reset it.

### 4.3 Create the app and upload the first build by hand
1. Play Console → Create app: name **Glu-One**, default language English (United States), App, Free.
2. GitHub → Actions → **Release Android** → Run workflow. Without `PLAY_SERVICE_ACCOUNT_JSON` it stops after
   building and attaches `app-release.aab` to the run.
3. Play Console → Test and release → Testing → **Internal testing** → Create release → upload that `.aab`.
   (Google only accepts API uploads after the first manual one.) Add yourself and your team as testers.

### 4.4 App content (Policy → App content)
| Section | Answer |
|---|---|
| Privacy policy | `https://<domain>/privacy` |
| App access | Restricted. Instructions: demo mode in Settings; review account email/password from step 1.8 for sharing |
| Ads | No ads |
| Content rating | Questionnaire: category *Reference, News or Educational* or *Health*; no violence, user interaction = users can share data with chosen people |
| Target audience | 18 and over (people under 18 use it through a parent's account, as the terms say). Choosing younger ages brings in the Families policy |
| Data safety | see section 7 |
| Health apps | *Medical Device Apps* (if regulated, step 0) and *Diseases and Conditions Management* |
| Foreground service | Type *Connected device*: "Receives glucose readings from the user's CGM sensor over Bluetooth Low Energy every 3 minutes, so low-glucose alarms work while the phone is locked." Attach a short screen recording showing the ongoing notification |
| Account deletion | In-app (Settings → Account → Delete account) and web: `https://<domain>/delete-account` |
| Financial features, government app, news | None / No |

### 4.5 Store listing
- Text: copy from `app/fastlane/metadata/android/en-US` and `ar`, or upload it with
  `bundle exec fastlane android metadata` (after replacing `[YOUR SERVER]`).
- App icon 512×512: `app/branding/store/play-icon-512.png`. Feature graphic: `app/branding/store/play-feature-graphic.png`.
- Phone screenshots: 2 to 8 (see section 8).
- Category: *Medical*. Contact email and website: yours.

### 4.6 Subscriptions and the Play service account
1. Settings → Payments profile: set up the merchant account (bank, tax).
2. Monetize → Subscriptions → Create subscription, product ID **`gluone_plus`** (the server expects this). Add
   base plans `monthly` and `yearly` with your prices, auto-renewing.
3. Google Cloud console (same project as Firebase is easiest) → enable the *Google Play Android Developer API*.
   Use the service account from step 2.5, or create one for releases. Play Console → Users and permissions →
   Invite the service account email with *Release to testing tracks*, *Release to production*, *View financial
   data* and *Manage orders and subscriptions*. Put its JSON in the `PLAY_SERVICE_ACCOUNT_JSON` secret.
4. Real-time developer notifications: Google Cloud → Pub/Sub → create topic `play-billing`, grant
   `google-play-developer-notifications@system.gserviceaccount.com` the *Pub/Sub Publisher* role on it, and add a
   **push** subscription to `https://<domain>/v1/webhooks/google?token=<GOOGLE_RTDN_TOKEN from .env>`.
   Play Console → Monetize → Monetization setup → set the topic, then *Send test notification*.
5. Settings → License testing: add your testers' Gmail addresses so they can buy without being charged.

### 4.7 Testing, then production
- Every **Release Android** run now uploads to the internal track as a draft; roll it out in Play Console.
- Move to **Closed testing**, then **Production** (Publishing overview → Send for review). With an organisation
  account there is no minimum tester count; personal accounts need 12 testers for 14 days, one more reason to use
  an organisation account.
- After the app is live, set the `PLAY_RELEASE_STATUS` variable to `completed`.

---

## 5. Apple App Store

### 5.1 Account
[developer.apple.com/programs](https://developer.apple.com/programs/) → enrol as an **Organisation** (US$99/year,
D-U-N-S required). In App Store Connect → Business: accept the Paid Apps agreement and add bank and tax details
(needed for subscriptions). If you distribute in the EU, complete the trader status.

### 5.2 App ID and capabilities
Certificates, Identifiers & Profiles → Identifiers → + → App IDs → App → Bundle ID (explicit) `com.gluone.app`.
Switch on: **Push Notifications**, **NFC Tag Reading**, **Time Sensitive Notifications**. Save. The release lane
creates the App Store provisioning profile from this App ID, so these must be on first.

### 5.3 Distribution certificate (no Mac needed)
```bash
openssl genrsa -out dist.key 2048
openssl req -new -key dist.key -out dist.csr -subj "/emailAddress=you@yourcompany.com/CN=Glu-One/C=IQ"
```
Certificates → + → **Apple Distribution** → upload `dist.csr` → download `distribution.cer`. Then:
```bash
openssl x509 -inform DER -in distribution.cer -out dist.pem
openssl pkcs12 -export -legacy -inkey dist.key -in dist.pem -out dist.p12 -passout pass:'<choose a password>'
base64 -w0 dist.p12      # macOS: base64 -i dist.p12
```
(`-legacy` keeps the file readable by macOS; leave it out if your OpenSSL says it doesn't know it.) Put the base64
text in `IOS_DIST_CERT_P12_BASE64` and the password in `IOS_DIST_CERT_PASSWORD`. Keep `dist.key` safe.

### 5.4 App Store Connect API key
App Store Connect → Users and Access → Integrations → App Store Connect API → Team Keys → + → role **App Manager**.
Download the `.p8` once. Secrets: `ASC_KEY_ID` (Key ID), `ASC_ISSUER_ID` (Issuer ID at the top of the page),
`ASC_KEY_P8_BASE64` (`base64 -w0 AuthKey_XXXX.p8`).

### 5.5 Create the app
App Store Connect → Apps → + → New App: iOS, name **Glu-One** (if taken, "Glu-One: Glucose Monitor"), primary
language English (U.S.), bundle id `com.gluone.app`, SKU `gluone-ios`. Add Arabic under App Information →
Localizable information.

### 5.6 APNs key for push
Certificates, Identifiers & Profiles → Keys → + → **Apple Push Notifications service (APNs)** → download the
`.p8` → upload it in Firebase (step 2.4) with its Key ID and your Team ID.

### 5.7 Subscriptions
1. App Store Connect → your app → Monetization → Subscriptions → create group **Glu-One Plus** with two
   auto-renewable products: **`com.gluone.plus.monthly`** (1 month) and **`com.gluone.plus.yearly`** (1 year).
   Add prices, English and Arabic display names, and the review screenshot of the plans screen.
2. App Information → App Store Server Notifications → Production and Sandbox URL
   `https://<domain>/v1/webhooks/apple`, **Version 2**.
3. Users and Access → Integrations → **In-App Purchase** → generate a key. Save the `.p8` as
   `server/secrets/apple-iap-key.p8`; set `APPLE_KEY_ID`, `APPLE_ISSUER_ID` and `APPLE_APP_ID` (App Information →
   Apple ID) in `.env`. Download `AppleRootCA-G3.cer` and `AppleRootCA-G2.cer` from
   [apple.com/certificateauthority](https://www.apple.com/certificateauthority/) into `server/secrets/apple-roots/`.
4. Users and Access → Sandbox → add a test Apple Account for buying in TestFlight.

### 5.8 Questionnaires
- **App Privacy**: section 7.
- **Age rating**: answer the questionnaire honestly; the app contains medical information and lets users share
  data with people they choose. There is no user-generated public content, ads or purchases other than the
  subscription.
- **Export compliance**: answered by the build (`ITSAppUsesNonExemptEncryption = NO`; the app only uses HTTPS and
  the system's own encryption).
- **App Review information**: `app/fastlane/metadata/ios/review_information/` has the notes; fill in the contact,
  the review account from step 1.8, the video link and your regulatory statement. Upload them with
  `bundle exec fastlane ios metadata`, or paste them.

### 5.9 Build, test, submit
1. GitHub → Actions → **Release iOS** → Run workflow. It signs, archives and uploads to TestFlight
   (15 to 30 minutes, then Apple processes the build).
2. TestFlight: add internal testers, install on an iPhone, pair a real sensor, test alerts with the phone locked.
3. Version page: screenshots (section 8), description and keywords (from `app/fastlane/metadata/ios`, or
   `bundle exec fastlane ios metadata`), select the build, add the subscriptions to the version, **Submit for Review**.

---

## 6. What reviewers see without a sensor

Reviewers don't have a Yuwell sensor. The review notes tell them to:
- turn on **Demo mode** (Settings) for the glucose screens: a simulated sensor drives everything;
- turn it off and sign in with the review account to see sharing: the account follows a demo person whose
  simulated readings the server adds every 3 minutes (`DEMO_FEED_EMAILS`), so family view, trend arrows and family
  alerts are live;
- watch your video of real pairing (record one: pairing, first reading, an alert with the phone locked).

Apple and Google can also ask you to ship sensors; offer it in the notes.

---

## 7. Data safety (Google) and App Privacy (Apple)

What Glu-One collects, from the code: account (name, email), health data (glucose readings, meals, activities,
diabetes type, alert thresholds), sensor serial and pairing backup, push token, subscription status. No ads, no
analytics SDK, no tracking, no data sold. All traffic is HTTPS. People can delete everything (in the app and on
the web).

**Google Play, Data safety**

| Data type | Collected | Shared | Optional? | Purposes |
|---|---|---|---|---|
| Personal info → Name | Yes | No | Optional | Account management, App functionality |
| Personal info → Email address | Yes | No | Required (for an account) | Account management, App functionality |
| Personal info → User IDs | Yes | No | Required | Account management |
| Health and fitness → Health info | Yes | No* | Required | App functionality |
| Health and fitness → Fitness info (walks you log) | Yes | No* | Optional | App functionality |
| Financial info → Purchase history | Yes | No | Optional | App functionality (subscription) |
| Device or other IDs (push token) | Yes | No | Optional | App functionality (notifications) |

\* Data the user chooses to share with family members or a clinic is a user-initiated transfer, which Google does
not count as "sharing". Also answer: data is encrypted in transit (Yes); users can request deletion (Yes, with
the `/delete-account` link). Location: not collected (on Android 11 and older, Bluetooth scanning needs the
location permission; Glu-One never reads the location).

**Apple, App Privacy** (all "linked to the user", none "used for tracking")

| Data type | Purposes |
|---|---|
| Contact Info → Name, Email Address | App Functionality |
| Health & Fitness → Health | App Functionality |
| Health & Fitness → Fitness | App Functionality |
| Identifiers → User ID | App Functionality |
| Identifiers → Device ID (push token) | App Functionality |
| Purchases → Purchase History | App Functionality |

---

## 8. Screenshots

The quickest way: run the app in **demo mode** (the iOS Simulator always uses demo mode, because the Yuwell library
is device-only) and capture Today, Glucose, Meals, Reports, Sharing and the alert settings, in English and in
Arabic.

| Store | Size | Count |
|---|---|---|
| App Store, iPhone 6.9" | 1320 × 2868 (iPhone 16/17 Pro Max simulator) | 3 to 10 per language |
| Google Play, phone | 1080 × 1920 to 1440 × 3120 (9:16 to 9:20) | 2 to 8 per language |

The app is iPhone-only, so no iPad screenshots are needed. Keep the demo banner out of the frame or explain it in
a caption. Don't show real people's data.

---

## 9. Releasing updates

1. Change `version:` in `app/pubspec.yaml` (for example `1.1.0+1`; the build number is set by the workflow).
2. Commit, then tag: `git tag v1.1.0 && git push --tags`. Both release workflows run.
3. Android: the update lands on the internal track (draft until you set `PLAY_RELEASE_STATUS=completed`); promote
   it in Play Console. iOS: it lands in TestFlight; create the new version in App Store Connect and submit.

Before every release, run the Bluetooth field checklist in the top-level README with a real sensor.

---

## 10. Placeholders to replace

```bash
python3 tools/check_placeholders.py
```
It lists every `[PLACEHOLDER]` left in the legal pages and store listings (company name, addresses, emails, your
server address, review contact, video link, regulatory statement, retention periods, and the draft notices at the
top of the legal pages). Fill them all in before you submit; it exits with an error while any are left.
