---
layout: default
title: Privacy
lang_alt: /confidentialite
---
# Privacy

This page is short because there is not much to say. It will be rewritten the
day that stops being true.

## What FieldTally does not do

- No account, no sign-up, no identifier.
- No server: there is no FieldTally database anywhere but on your phone.
- No usage statistics, no advertising tracker, no automatic crash reporting.
- No personal data sent to anyone, including the author of the project.

## Where your data lives

In a local database, inside the app's private storage on your phone. No other
app can read it. Uninstalling erases everything.

One exception, which is yours to decide rather than FieldTally's: if Android
backup is on for your phone, Android includes this database in your Google
account's backup, encrypted, as it does for other apps. That is what brings
your history back on a new phone. FieldTally has no access to it, and you can
turn that backup off in Android's settings.

Your data leaves only when you ask it to, and there are only three ways: a CSV
export, a stats card, or your totals handed to an agent next to you so the two
of you can compare. Each time you start the send, you see what is going before
it goes, and you pick the destination. FieldTally does not know where you sent
it and keeps no copy.

The other way round: numbers another agent sends you for comparison are **never**
stored. They live as long as the screen does and never enter your history.

## The only network request

On startup, and at most once a day, the app downloads one public file hosted on
GitHub Pages:

```
https://nohzoh.github.io/FieldTally/registry/counters.json
```

It holds counter names, categories and badge thresholds, so a new counter can
be named correctly without waiting for an app update.

That is all. The app fetches nothing else: new versions are announced by the
Play Store, not by the app, and **it never installs anything itself**.

In detail, so it is verifiable rather than promised:

- It is a **GET** on a static file. Nothing is sent — no snapshot, no
  identifier, no usage data.
- GitHub, which hosts the file, sees that request the way any web server sees a
  visit: IP address and client type. That is unavoidable once a download
  happens, and it is why the whole thing can be switched off.
- **You can turn it off**: Settings → *Update online*. The app then runs fully
  offline on the registry copy bundled in the app. No feature is lost; only
  counters added after the version you installed will keep their original
  names.

## Notifications

Reminders and badge announcements are scheduled **by your phone**, locally.
There is no push notification, so no server knows when to wake you. They are off
until you turn them on.

## Ingress and Niantic

FieldTally does not connect to Ingress and does not talk to Niantic. It reads a
piece of text you hand it from the game's own share feature.

## If this changes

Adding a server, accounts or an analytics tool would make this page false. The
day that happens, it will be rewritten before, not after, and this site's
history lets you check what it used to say.
