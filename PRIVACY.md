# Monofile privacy policy

Status: DRAFT prepared 2026-12-15 (D106 polish round). Before any Play
production submission, fill the two bracketed placeholders (publication
date and contact email), publish this text at a public HTTPS URL, and
enter that URL in the Play Console Data safety form. The form answers
were inventoried from the code on 2026-12-15; recheck on any dependency
or network-path change.

Last updated: [TODO: add the publication date]

Developer contact: [TODO: add a contact email address]

## Short version

Monofile runs single-file apps that you add to your phone. Monofile has
no account. Monofile has no ads. Monofile has no analytics or tracking
tools. Monofile does not sell your data. Monofile does not send crash
reports.

Your apps and the data they save stay on your phone. Data leaves your
phone only in the cases listed below. You choose those cases.

## What Monofile stores on your phone

Monofile stores the apps you add, their private databases, settings,
snapshots, and small preview images in its own app folder on your
phone. Android keeps that folder inside Monofile private storage.
Android cloud backup is turned off for Monofile, and direct device
transfer excludes the whole app folder, so platform backup and transfer
skip your Monofile data (corrected in the D106 polish round: the rules
now exclude the root domain where the data actually lives).

A normal export with data is a plain file. It is not encrypted. Keep
that file in a safe place.

An encrypted backup is optional. You set a password. Monofile uses
that password to encrypt the backup file with AES-256-GCM and
PBKDF2-HMAC-SHA256. If you lose the password, you cannot open that
backup file. Monofile cannot recover it for you.

Monofile checks file integrity with hashes such as SHA-256 on your
phone. A hash helps Monofile confirm that a file did not change in
transit or in storage. A hash is not a password.

## What Monofile does not do

Monofile does not ask for your name, email address, phone number, or
payment details. Monofile does not create an account for you.

Monofile does not use location, contacts, camera, microphone, text
messages, call history, or health data. Monofile does not include
analytics tools, ads, or tools that track you across other apps or
websites.

Monofile asks Android for three permissions only. Internet lets an app
use a network host you approved, and lets you browse example apps.
Network state lets Android report whether a connection is available.
Notifications let an approved app show a notification after you grant
the Android permission and the app permission.

## When data leaves your phone

### Example apps from GitHub

If you open the example apps list, Monofile contacts GitHub at
api.github.com and raw.githubusercontent.com. Monofile sends a normal
web request for a public listing or a public file. Monofile sends no
login token and no file from your phone with that request.

GitHub sees the normal details of that web request. Those details can
include your IP address, the time, the address you asked for, and the
Monofile version in the user agent string.

You can also tap a link that opens the example apps collection in your
browser. Your browser then contacts GitHub under the browser's own
rules.

### A single-file app contacts a host you approved

A single-file app gets network access only to a host you approved for
that app. You approve the host when you add the app or change its
permissions. You can remove that approval later.

An approved app can use the host mediated Python network call, or a
secure web request from the app view. The request can include the
address, method, headers, and body that the app code sends. If you
typed personal data into that app, the app code could put that data in
a request. Read the app label before you approve a host.

All network requests from Monofile use HTTPS or WSS on port 443.
Encryption protects the request while it travels. The host you approved
receives the request in plain form at its server, as with any web
request.

### Android WebView and Safe Browsing

Monofile shows app pages in Android WebView. Safe Browsing is on in
that view. Google may check addresses that the view loads against lists
of known bad addresses.

Monofile sets the app view to block web cache storage, DOM storage, and
database storage for app pages. App data that needs to last uses the
Monofile bridge database instead.

### Files and text you share, export, paste, or copy

The system file picker sends Monofile only the file you pick. A share
sheet, a paste action, or an open action sends Monofile only the text
or file you send to it. Monofile shows a confirmation sheet before a
new app first runs.

When you tap export, copy, or share, Monofile sends that copy to the
app, browser, clipboard, or person you choose. Monofile does not
control that copy after you send it.

When you tap Send feedback, Monofile opens your share sheet with the
Monofile version and a fixed prompt. You choose where that text goes.
Monofile sends no logs and no app data with that action.

## Logs on your phone

An app run keeps a console log on your phone. Monofile strips query
strings from logged addresses because a query string can carry a token.
Monofile logs notification title and body lengths, not their text.

Monofile does not send that log to a server. The log leaves your phone
only if you copy it, export it, or share it yourself.

## How long data stays, and how to delete it

Data for an app stays on your phone until you delete the app, delete
its data inside the app, or uninstall Monofile.

In your library, use the menu beside an app and choose Delete app.
Monofile removes the app metadata at once. You get a short undo window.
After that window, Monofile deletes the app folder, its database, its
snapshots, and its preview image.

Monofile also keeps the newest five files that it wrote in its private
exports folder. Deleting one app does not delete a file you already
exported or shared. Delete those copies yourself in the place where you
sent them.

Uninstalling Monofile deletes the Monofile private storage that
remains on your phone, including settings, app databases, snapshots,
preview images, and export staging files. Uninstalling Monofile does
not delete copies you sent to other apps, your clipboard, your browser,
or your own backup files.

Monofile keeps no copy of your app data on a Monofile server. There is
no account data to delete on a server.

## Changes to this policy

If this policy changes in a way that matters to you, the new version
will replace this page at the same address. The date at the top will
show the latest update.

## Contact

Questions about this policy: [TODO: add a contact email address].

## Play Data safety answers (code inventory, 2026-12-15)

Fill the Play Console form from this table. Owner to confirm the two
disclosed transmissions (approved-host requests carrying app input, and
normal HTTPS connection details visible to contacted servers) before
submitting a plain no-collection answer.

| Play question | Answer |
|---|---|
| Collects or shares user data (host purposes) | No account, ads, analytics, or crash SDKs. Disclose: approved-host transmissions (user app sends data the user entered, to a host the user approved) and server-visible HTTPS connection details (GitHub example browse, approved hosts, WebView Safe Browsing address checks). |
| Personal info (name, email, phone, user IDs) | None collected or shared by the host. A user app could put such data in a request body to its approved host (see above). |
| Financial info | None. No payment code in this build. |
| Location, health, calendar, contacts, messages | None. No matching permission in the manifest. |
| Photos, videos, audio, music | None from the host. File picker returns only a file the user picks, inside intake caps. |
| Files and docs | Stored and processed on device. Sent off device only by user export/share, or by a user app to its approved host. |
| Device or advertising IDs | None collected or shared by the host. No advertising ID code. |
| IP address | Transiently visible to contacted HTTPS servers (GitHub, approved hosts, WebView services). Not stored or sold by Monofile. Declare per reviewer treatment. |
| App activity, browsing history, diagnostics | None collected by the host. Logs stay on device until the user copies, exports, or shares them. |
| Data processed ephemerally | Python scratch wiped per run (run fails if the wipe is incomplete); WebView cache, DOM storage, and database storage off for app pages; picker/share payloads held in memory until confirm or cancel; community download bytes held in memory for integrity check and intake. Installed app data is persistent on device, not ephemeral. |
| Encrypted in transit | Yes. HTTPS or WSS on port 443 for all designed network paths; mixed content blocked. The receiving server sees the plain request at its endpoint. |
| Encrypted at rest | No for normal app data (plain SQLite and files in private storage, excluded from platform backup and transfer). Yes inside the optional password encrypted backup file (AES-256-GCM). |
| User data deletion | Yes, in app per app (metadata now, folder purge after the undo window); uninstall removes remaining private storage. Copies already exported or shared are outside Monofile control. No server copy exists. |
| Data sold or shared for advertising | No. |
