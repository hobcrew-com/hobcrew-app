# HobCrew privacy policy

Last updated: 15 December 2026

HobCrew is a chat app for a Hermes Agent server that you run or have
access to. This policy explains what the app does with your data.

## Who receives your data

The app connects to the Hermes servers you add. If you use a link or QR
code from the HobCrew website to connect a crew, the app sends that
one-time code to HobCrew over HTTPS to get the crew's sign-in details.
The app has no analytics, advertising or crash-reporting SDKs.

What you send in a chat (messages, photos, files, links) goes to the Hermes
server you are signed in to, and that server's operator decides how it is
stored and used. If you run the server yourself, that is you.

To keep unread counts in sync across your devices, HobCrew shares a coded
chat identifier and the time or position of the last read message with your
server if it supports this feature. The server stores these positions for
your account. This update contains no message text or attachments.

## Push notifications

If you allow notifications on Android, iOS or macOS, the app can register its
installation with Google Firebase Cloud Messaging, which delivers alerts.
For participating crews, HobCrew associates the installation identifier
with the connected crew and your notification language. This lets us send
a generic alert when a Hob needs a decision. Updated crews can also send
generic alerts for questions and finished replies. The alert contains neither the conversation nor the request text. The crew registration expires
30 days after its last refresh.

You can turn off notifications in the app settings. The app attempts to
remove the current crew registration and unregister from Firebase when you
turn notifications off.

## The demo

*Try the demo* on the sign-in screen runs a stand-in Hermes server inside the
app, reachable only from the device itself, with sample Hobs and chats. It
needs no account. What you type or attach
in the demo stays in the app's memory and is gone when the app restarts.

Trying the demo adds an account called Demo to your account list, signed in
with fixed sample credentials, not yours. It holds no personal data; remove it
in Settings > Accounts like any other account.

## What is stored on your device

- For each server account: its address, your username, a name and color you
  pick, your password and the session cookies. The password and cookies are
  kept in the Android Keystore (iOS/macOS Keychain); the rest in the app's
  private preferences.
- App settings and local bookkeeping such as folders, pins and read markers.

Removing an account in Settings > Accounts deletes its password, cookies and
local bookkeeping from the device. Uninstalling the app deletes everything it
stored on the device.

## Permissions

- **Internet**: to reach your Hermes servers, at the address you enter. Use an
  `https://` address so the connection is encrypted.
- **Notifications** help you see when a Hob finishes a reply or waits for
  you. Participating crews can also send generic alerts through Firebase.
- **Biometrics**: the optional app lock uses the system's Face ID, Touch ID or
  fingerprint prompt. The app never sees your biometric data.
- **Photos and files**: only the items you pick or share into the app, and
  only to send them to your Hermes server.
- **Camera**: to scan the QR code your Hermes server shows for signing in, and
  to take a photo you send to a Hob. The picture is read on the device while
  you scan; it is not stored or sent anywhere. Only a one-time code from
  the HobCrew website is sent to HobCrew for pairing. The resulting address,
  user name and password are kept like the ones you type.

## Children

The app is not directed at children.

## Changes and contact

Changes to this policy are published in this file, in the app's public
repository: https://github.com/hobcrew-com/hobcrew-app. Questions go to the
repository's issue tracker.
