# How a sensor becomes a Glu-One sensor

## In short

- An AT5 sensor belongs to the **first app that pairs it**. Glu-One pairs it with keys it generates itself and keeps
  on the phone, with an encrypted backup in the user's Glu-One account, so from then on only Glu-One can reconnect
  to it: on that phone, or on a new phone after signing in to the same account. The Yuwell Anytime app can't take
  over a sensor Glu-One started, and Glu-One can't take over one that Anytime started.
- Glu-One needs nothing from Yuwell's app or Yuwell's cloud, with one exception: the sensor's SSN must be checked
  on Yuwell's server within 15 minutes of pairing. Glu-One does this through your own server (`server/api`, the `/v1/ssn` endpoints),
  whose IP address Yuwell has to whitelist.

## What happens during pairing

From the Yuwell AT5 SDK guide, §3.4.1. Glu-One runs all of it; the user only scans the code on the box.

| Step | Command | What it means for ownership |
|---|---|---|
| Find the sensor | Bluetooth scan | Glu-One looks for an advertisement whose name contains the code from the box **and whose bound flag is off**. A sensor that is already bound is refused with "already paired with another phone or app". |
| Set the clock | 0x03 | |
| Set identity | 0x30 | Glu-One creates two random sequences. The sensor keeps them; Glu-One stores the second one ("randomB") and the key the sensor returns ("kCipher"). |
| Read the calibration code | 0x3F | The SSN, which decodes to the sensor's calibration values K and R. |
| Set parameters | 0x38 | Glu-One writes K, R and a 4-digit id that only it knows. The id is needed later to end the sensor. |
| Start | 0x06, 0x0F | The sensor's bound flag is now on and it advertises as bound. Warm-up takes 45 minutes. |

Every reconnect starts with **Authenticate (0x31)** using randomB. Only the app holding randomB passes; any other
app is rejected by the sensor. Ending a sensor needs Authenticate plus **Unbind (0x0A)** with the 4-digit id.

These values (randomB, kCipher, the 4-digit id, K and R) are the keys to the sensor. The Glu-One SDK stores them
in its local database on the phone (`gluone_sdk.db` on Android, Application Support on iOS).

## What this means in practice

1. **Pair new sensors in Glu-One from the start.** Tell users not to scan a new sensor with the Anytime app.
2. **A sensor already running in Anytime has to finish there.** It can't be moved: Glu-One doesn't have its keys,
   and unbinding it in Anytime ends the sensor. Sensors are single-use (about 16 days), so users switch to Glu-One
   with their next sensor.
3. **Remove the Anytime app from phones that use Glu-One,** or at least never pair in it. During pairing both apps
   would race for the same unbound sensor, and a sensor accepts only one Bluetooth connection at a time.
4. **One sensor, one phone.** Because the keys live on the phone, reinstalling Glu-One or moving to a new phone
   in the middle of a sensor loses the keys, and that sensor can't be reconnected. Android Auto Backup and iCloud
   backup can carry the database to a new phone, but not a reinstall without a backup. The robust fix is to back
   up the keys to the user's Glu-One account on your server and restore them on sign-in (not built yet).

## What stays Yuwell's, even inside Glu-One

| Item | Can Glu-One change it? |
|---|---|
| The sensor's Bluetooth name, `Anytime` plus the serial | No, it's in the sensor firmware. Glu-One never shows it to users. Changing it needs a firmware build from Yuwell. |
| Printing on the box and applicator | Only Yuwell (or an OEM agreement) can change it. |
| The SSN check on Yuwell's server | No, it's required within 15 minutes of pairing. |
| The glucose algorithm (`AlgorithmTools` on Android, `libCGMAlgo.a` on iOS) | No. Glu-One calls it through its vendor layer. |
| The protocol (`ProtocolTools`) | No. Glu-One calls it through its vendor layer. |

## Before you ship under your own brand

Selling Yuwell's sensor under the Glu-One name, and shipping Yuwell's SDK files inside your app or your own SDK,
needs Yuwell's written permission: an OEM or white-label agreement, or an SDK licence that covers rebranding and
redistribution. The sensor's medical-device registration is Yuwell's; ask Yuwell and your regulatory adviser how a
third-party display app fits under it in each country you sell in.
