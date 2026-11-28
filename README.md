# Bird Tracker for Mac and iPhone

A private birding journal. Pick a species and save; the observation date, time,
location, count, and notes are optional. Every record also captures when it was
entered, even without an observation date. The Life List includes undated
sightings and counts distinct species rather than individual birds.

## Start on a Mac

1. Open `Bird Tracker App.xcodeproj` with an Xcode version that supports the
   existing JSON-based project format. Its deployment targets are macOS 14 and
   iOS 17.
2. Choose **My Mac** or an installed iPhone simulator and press **Run**.
3. Use **Log a Bird**, search a common or scientific name (for example, Northern
   Cardinal), choose the bird, and save without entering any details. Quit and
   relaunch to check persistence. The sighting should also appear in **Life List**.
4. In a second sighting, use **Optional details** to test time without date or
   provide any combination of details. Tap the record to view details and the
   separate entry timestamp.

A server and Apple developer provisioning aren't needed for the simulator to use
the offline journal. For a physical iPhone, use the existing explicit bundle ID
`com.danielduhon.birdtracker`, select an Apple team, and let Xcode manage signing
for your connected iPhone.

## Journal and menus

The Sightings and Life List screens can be searched without a connection.
Use the **Log a Bird** button to add a sighting. On a Mac, **File → Log a Bird**
(⌘N) and the **Notebook** menu give access to search (⌘F), Sightings (⌘1),
Life List (⌘2), Sync settings (⌘3), and Sync Now (⇧⌘R) when connected.
On iPhone, the Sightings toolbar menu includes quick log, search, and sync actions.

## Private sync

Use **Sync → Set Up Sync** and enter the HTTPS server address. On your first
device choose **Create** and enter your name, username, and password. Your
server operator must enable private self-service creation first. On another
device choose **Sign In** with the same username and password. To keep an
existing notebook, choose **Set Up Notebook Login** on an already-paired
device. You can still use an optional one-time code from **Connect Another
Device**. The app stores the returned device token in Keychain, not the
password. On a Mac, **Connect Another Device → Generate Code** shows a QR code
when the server uses HTTPS. On a supported physical iPhone, use **Set Up
Sync → Use Code → Scan QR Code**, review the filled server address, and tap
**Connect**. The QR code carries only the server address and the short-lived
pairing code. Use manual entry in the simulator or without camera access.
With a connection
configured, the app syncs on entry to the foreground, after saving, and about
every two minutes while active. **Sync Now** also retries immediately. No sync
is promised while iOS suspends the app.

Saves are local first. Unsynced sightings remain visible and are retried by
their original ID. The backend is the official record for synchronized
sightings. This first slice supports one private journal per installation. Sync applies
server-side edits and deletions to the confirmed local snapshot. Sighting
edit/delete actions, saved-location management, MapKit and import review are
not yet exposed in the client UI. Pairing again can renew the credential for
the same notebook, not move local data to a different one.

For a development smoke test, run the backend on the Mac and use
`http://127.0.0.1:8787` with a one-time test pairing code from a **Debug** Mac or simulator
build. The Debug transport exception is restricted to this loopback host.
The phone's loopback is not the Mac; use an appropriately secured HTTPS
server for a physical iPhone or Release build. No backend is deployed by this
app.

## Taxonomy

AviList v2026 is bundled for offline search. When the server offers a
different current release, **Sync → Species Catalog** identifies it and offers
**Download Species List**. Downloaded lists remain available offline.
Sightings retain their original version and taxon label even after a download.
The life list uses the catalog's stable identifiers; there is no automatic
reassignment of historical sightings across taxonomy splits or merges.

The bundled data is adapted from the AviList Core Team's
[AviList: The Global Avian Checklist v2026](https://doi.org/10.2173/avilist.v2026),
[CC BY 4.0](https://creativecommons.org/licenses/by/4.0/), reformatted as JSON
and limited to species rank, identifier, common name and scientific name.

## Checks

`Tests/run-smoke.sh` uses Swift to check the bundled catalog, journal, and
sync address rules without Xcode. Apple SDKs are required to build and test
the UI, Keychain, sandbox entitlements, and simulator/device behavior. With the
app running, verify it can save offline, survives relaunch, syncs a record on
reconnect, shows the entry on a second client, and downloads a new catalog
only on request without changing existing records.

### Species reference photos

Sighting detail can show a reference photo from Wikimedia Commons with its
photographer, source, and license. The Apple client looks up the scientific
name in the corresponding Commons category; it never sends notebook or device
credentials, observation dates, locations, counts, or notes. The photo is an
example of the species, not part of the sighting. It does not sync with the
notebook. If there’s no eligible photo or the device is offline, the full
sighting remains available. Disable lookups under **Sync → Reference Photos**.


### AviSys imports on Mac

Use **File → Import AviSys Sightings…** and select a copy of the dataset folder
containing SIGHTING.DAT, MASTER.AVI, and PLACES.AVI. Use a test notebook at
first. The preview sends the three files to your connected Bird Tracker
server, but saves nothing before confirmation. Historical-only sightings are
kept in Sightings and excluded from the modern Life List. The backend must
be running the version with the AviSys import API.
