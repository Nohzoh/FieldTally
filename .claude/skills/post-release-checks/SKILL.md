---
name: post-release-checks
description: Check a FieldTally release once it is live on the Play Store — that what its notes promise is there on a phone, and that the checks only a shipped build can settle are settled. Use after a release is confirmed live, or when asked what is left to verify about one.
---

# After a release

The `release` skill ends when the user says the version is live on the
closed-testing track. This one starts there. A release is a promise written in
two places — the changelog the app shows, and the code that went with it — and
neither the workflow nor the tests can see a phone. What follows is what is
left to look at once one can.

Nothing here can be run from the sandbox: there is no device, and the bundle
itself cannot be downloaded (see `CLAUDE.md`). The agent's part is to work out
the list, put it to the user in plain words, and record what they answer. The
user's part is to look at their phone. Say which is which.

## 1. Pin down what shipped

```sh
git fetch --unshallow --tags        # the clone is shallow; tags are not there
git describe --tags --abbrev=0      # the release being checked
git log --oneline <previous-tag>..<tag>
```

Read the run that built it as well: the fingerprint printed by "Verify the
bundle is not debug-signed" must be the one published on the install page, and
the commit it was built from is the tag's. If the user has not confirmed that
the version is live on the track, stop: everything below assumes it is.

## 2. What the notes promise

Take the entry for this `versionCode` in `app/assets/changelog.json`, both
languages. Every line of `features` and `fixes` is a claim a user will read,
so each one gets a sentence for the user saying where on the phone to see it:

- The **What's new** dialog appears once, on the first launch after the
  update, and stays until it is closed. Its title is the entry's `title`, in
  the phone's language.
- **Settings → About** shows the full entry and the commit the build carries;
  that commit must be the tag's.
- Then each feature and fix, one by one. A fix is confirmed by the defect no
  longer happening, which usually means doing what used to trigger it.

Cross-check against the pull requests from step 1. An app change that reached
`main` and is not in the notes is invisible to users; one in the notes that is
not in the range did not ship. Either is worth saying out loud.

## 3. What only a shipped build can settle

Some changes can be tested only partly before release: a plugin's platform
code, the release workflow itself, the path an installed app takes to the
registry. Each is listed below with what to look at. When the user confirms
one, remove it from the list in a pull request; when a change of that kind is
merged, add it here in the same pull request, so it waits for the release that
carries it instead of living in someone's memory.

### Pending until the release after 1.16.0

**Notifications** — the plugin moved to `flutter_local_notifications` 23,
whose platform side no test exercises.

- Settings → Reminders: turning notifications on asks Android for the
  permission once, and a refusal shows the message saying where to allow it.
- The reminder: set the shortest delay (1 day), record nothing, and the
  "Time for a snapshot" notification arrives about a day after the newest
  snapshot. Recording a snapshot pushes it back.
- The milestone notification: an import that crosses a badge tier or a level
  announces it, three notifications at most, the last one counting the rest.
- The notification icon in the status bar is the white silhouette, not a grey
  square.

**The release workflow** — its actions are pinned by commit, checkout no
longer persists credentials, and the tag is pushed with a one-off header.

- The run that shipped this release created its tag: it is on GitHub, made by
  `github-actions[bot]`, on the commit the About screen shows.
- A dry run from `main` still completes, with no tag and nothing sent to Play
  (`gh workflow run release.yml -f version=<current> -f dry_run=true`). It
  produces nothing public, but say so before dispatching.
- A dispatch from any other branch is refused at its first step.

**The registry** — an installed app adopts a downloaded registry only when its
`updated_at` is strictly later, and CI now refuses a registry change that keeps
the date.

- Settings → **Check now** fetches the registry and shows its date, which is the
  one in `docs/registry/counters.json` on `main`.
- After the update, the app uses whichever of its bundled seed and its cached
  download is newer, never an older cache over a newer seed.
- From this release on, Settings shows a UTC timestamp in `updated_at`
  properly. Until the user says no tester still runs an earlier version, keep
  to plain dates in the registry anyway.

**Seen once, so only an update can show it**

- After an in-app update, the What's new dialog is there on the first launch
  and stays until it is closed. The update restarts the app, and the dialog
  must survive that restart rather than count as already seen.

**The share card**

- The segment showing the gain since the previous import is labelled
  "Latest" in English and "Dernier" in French, and the label is not cut off on the
  phone. Widget tests cannot tell, because of the test font.

**Smaller fixes worth a glance**

- Adding the home-screen widget opens its configuration screen without a
  crash.
- TalkBack reads a label on every back and close button.
- When the history fails to load, the dashboard and the lists show a
  translated message, with the error itself only in small print.
- Importing the same export twice does not add its snapshots a second time,
  and a large import is saved at once rather than snapshot by snapshot.

## 4. Report

One message to the user: what they confirmed, what they could not check yet
and why, and anything that did not behave as the notes say. A defect found
here is an issue in the **Next Release** milestone like any other — and if the
notes promise something that is not there, that is the defect, not the notes.

Then the pull request that prunes section 3. Nothing in it touches the app, so
it needs no issue.
