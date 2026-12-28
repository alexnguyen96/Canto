# Canto

Todoist tasks, Pomodoro focus and a calendar in one app for iPhone, Android, Mac
and the browser. Tasks live in your own Todoist account, on a CalDAV server you
choose, or only on your device. Canto is based on
[Pomodoist](https://github.com/Kabanya/Pomodoist) and licensed under
[AGPL-3.0-only](LICENSE).

Not created by, affiliated with, or supported by Doist.

Canto was called Cadence until December 2026. An update keeps all data. The
bundle ID, the signing key and a few names in stored data are still the old
ones, because changing them would make it a different app without that data.
The name [Cadence](https://github.com/alexnguyen96/Cadence) now belongs to an
app for books, which used to be called Canto. Neither replaces the other,
because their bundle IDs differ: `dev.cadence.cadence` is this one.

## What it does

- **Tasks:** projects, sub-projects, sections, sub-tasks, labels, filters,
  priorities, deadlines, durations, reminders, comments, files, sharing, list,
  board and calendar layouts, bulk edits, copying several tasks as text, undo and
  CSV templates.
- **Quick Add:** Todoist's typed syntax, understood on the device.
- **Calendar:** month, week, three-day, day and list views, with drag to
  reschedule tasks and to change the length of events, reminders on events, and
  a tray of unscheduled tasks.
- **Timeline:** tasks and events as bars in the color of their project, from
  their start to their deadline or end.
- **Focus:** presets, strict sessions, estimates, distractions, sounds, reports,
  goals and achievements.
- **More:** habits, status board, priority matrix and history.
- **Connections:** Nextcloud, Tasks.org and other CalDAV services, Google
  Calendar and Google Tasks, iCloud and Apple Calendar, and Notion.
- **Privacy:** optional encryption with your own key, app lock, hidden
  notifications, and no analytics.
- **E-ink:** the Android app is made for e-ink screens first and has a switch
  for normal ones.

### Quick Add

| Type | Meaning |
|---|---|
| `tomorrow 5pm`, `every other fri`, `every! 3 days` | Date, time and repeats |
| `for 45min` | Duration |
| `{march 3}` | Deadline |
| `p1` to `p4` | Priority |
| `#Work /Admin` | Project and section |
| `@email` | Label |
| `+Sam` | Person in a shared project |
| `!30 min before` | Reminder |
| `3p` | Focus estimate, three rounds |

Buttons below the text show what was understood, and set the same things by
hand. Their cross clears a value; what you typed stays in the title as plain
text. Several lines become several tasks.

Closed by accident? For 15 seconds the next Quick Add has your text again.
Closing it a second time clears it.

The same works in the title of a task you already have: add `friday 11am`, and
the task moves there once you leave the title. Words that were in the title
before stay as they are.

## Where data is stored

Changes are saved on the device first and sent to Todoist when it is reachable.
Anything your Todoist plan does not store stays on the device and is marked, for
example "On this iPhone". It does not appear in other Todoist apps or in Canto
on your other devices.

| Data | Location |
|---|---|
| Tasks, projects, sections, labels, filters, comments | Todoist |
| Files attached to tasks | Todoist, or Notion if you choose it |
| Deadlines, durations and timed reminders the plan rejects | Device |
| Projects and filters above the plan limit | Device; their tasks go to the Todoist Inbox |
| Focus sessions, estimates, habits, status, blockers, view options | Device |
| Events brought in from calendars | Device and their calendar |
| Reminders on events | Device |
| Sign-ins and your privacy key | Keychain (iPhone), Keystore (Android), a file only you can open (Mac), browser storage (web) |

Without an account, everything is on the device. Use **Settings, Export a
backup** before deleting the app.

## Privacy

Canto has no server, analytics or ads. It only contacts the services you
connect. Everything below is optional and off at first, under **Settings,
Privacy**.

**Lock with your key.** Canto creates a key on the device and shows it once as
a recovery code. With it, text is encrypted (AES-256-GCM) before it is sent, and
only devices with the code can read it. Todoist, Notion, CalDAV servers and
exported backups are switched separately.

| Service | Hidden | Still readable |
|---|---|---|
| Todoist | Task titles, descriptions, comments, project and section names | Dates, repeats, priorities, labels, filters, files, shared projects, when you did what |
| Notion | Titles, projects, labels, calendar names | Dates, priority, Done, task or event |
| CalDAV | Titles, notes, labels, list names | Dates, repeats, priority, done |
| Google, iCloud and Apple Calendar | Titles of tasks, with **Only write "Busy"** | Times, and your events |

- **Losing the recovery code loses the text.** Nobody can restore it.
- Other apps on the same account, including Todoist's own, only show 🔒. Their
  search, emails and integrations cannot use the text.
- Todoist may keep older readable copies in its activity log and backups.
  Locking protects best in a new account.
- Todoist itself offers no end-to-end encryption, so this works around it:
  labels and dates must stay readable for Todoist's filters and repeats.

**On the device.** Face, fingerprint or passcode before tasks are shown, a cover
in the app switcher (iPhone, Android), and notifications without titles. On the
iPhone the data can be kept out of iCloud and computer backups; on Android it is
never backed up.

**In the browser.** Anyone who can use your browser profile can read the tasks,
because browsers offer no safe place for keys. Emoji and scripts Roboto lacks,
such as Chinese, are loaded from Google's font server, which sees your address
but not your text. The apps do neither.

**Without Todoist.** Choose **Use without an account** on the first screen.
Quick Add works the same, because it runs on the device. Connect a CalDAV server
to have the tasks on other devices. Signing in to Todoist later, on its page or
with an API token, moves them there.

**Signing out of Todoist.** Your tasks stay on the device and stop syncing.
Signing in to the same account again sends what you changed, without doubling
anything; what was deleted in Todoist meanwhile goes. **Settings, Remove Todoist
tasks** takes everything from Todoist off the device and keeps what you added
after signing out. Your account is not touched, and neither are the copies in
Notion or on a CalDAV server.

## Get the apps

The [Canto workflow](.github/workflows/cadence.yml) builds all four on
GitHub's computers, so you need neither a Mac nor any tools.

1. Push this repository to a GitHub repository you own, with Actions enabled.
2. Open **Actions, Canto** and wait for the run, or choose **Run workflow**.
3. Download the artifact you need and unzip it.

| Artifact | Contents |
|---|---|
| `Canto-iPhone` | `Canto-unsigned.ipa`, iOS 15 or later, and `Canto.tipa` for TrollStore |
| `Canto-Android` | `Canto.apk`, Android 7 or later |
| `Canto-Mac` | `Canto-Mac.zip`, macOS 12 or later, Apple and Intel chips |
| `Canto-web` | The files of the web app |

### iPhone

**With updates.** Every run on the default branch also publishes the iPhone app
as a release with an app repository. Add its address once in FlareStore, under
**Repos, Add Repository**, and new versions show up there:

```
https://github.com/alexnguyen96/Canto/releases/latest/download/apps.json
```

The address with Cadence in it, which this app had before, now lists the app for
books. AltStore, SideStore, Feather and similar apps read the same address. In
your own copy, replace the owner and the name of the repository, which must be
public.
Sign updates with the certificate and bundle ID of the installed app; otherwise
iOS refuses them or installs a second, empty Canto.

**By hand.** Install the IPA with Sideloadly or AltStore, which sign it with your
Apple ID.

**With TrollStore.** [TrollStore](https://github.com/opa334/TrollStore) installs
Canto for good: no certificate, no Apple ID, no Developer Mode and nothing that
runs out after 7 days. It exists for iOS 14 to 16.6.1 and for 17.0, and Canto
needs 15 or later. Open this address in Safari on the phone, once for every
update:

```
apple-magnifier://install?url=https://github.com/alexnguyen96/Canto/releases/latest/download/Canto.tipa
```

If nothing but the Magnifier opens, turn on **URL Scheme Enabled** in TrollStore's
settings, or download `Canto.tipa` from the
[release](https://github.com/alexnguyen96/Canto/releases/latest) and share it to
TrollStore. A Canto that was installed another way has to be deleted first. Export
a backup in its settings before that, import it afterwards, and sign in again.

With the other two ways, trust the certificate under **Settings, General, VPN &
Device Management**, and turn on **Developer Mode** under **Privacy & Security**.
With a free Apple ID the app stops opening after 7 days until it is installed again.
Installing over the existing app keeps its data.

### Android

Open the APK on the phone and allow the installation. The first screen asks for
the kind of display; it can be changed later under **Settings, Look and feel**.

Android only installs an update signed with the same key as the installed app.
Without your own key every build gets a new one, and you would have to uninstall
the app and lose what is only stored on the phone. Set up a key once:

1. Run `tool/android_key.sh ~/canto.jks`. It needs Java.
2. In your GitHub repository, open **Settings, Secrets and variables, Actions**
   and add the two printed values as secrets, `ANDROID_KEYSTORE_BASE64` and
   `ANDROID_KEYSTORE_PASSWORD`.
3. Keep the file and the password somewhere safe, and out of the repository.

Reminders at a place only work on the iPhone.

### Mac

Move **Canto** into **Applications** and open it. macOS blocks it the first
time, because it is not signed with a paid Apple account. Choose **Open Anyway**
under **System Settings, Privacy & Security**.

Your sign-ins and your privacy key are in a file only your user account can open,
in `~/Library/Application Support/dev.cadence.cadence`. Canto does not use the
keychain, because without a paid Apple signature macOS would ask for your password
after every update. Other apps you run could read that file, and a copy of your
disk or a Time Machine backup contains it, so keep FileVault on. If you used 1.0.20
or older, sign in once more. The old entries stay in the keychain unused. Deleting
the folder, as uninstallers do, removes everything Canto keeps on the Mac.

From before the names changed, an app called Canto can be the one for books, and
one called Cadence can be this one. Open them to see which is which before you
replace or delete either.

The bar on the left has your favourites and projects. Drag projects to arrange
them, and right-click one for its menu.

Q or Command N adds a task, / or Command F searches, Command 1 to 4 changes the
tab, M folds the bar on the left. A mouse drags tasks at once, without holding
first. The Mac's own calendars are not available; sign in to iCloud instead, or to
Google Calendar with your client ID.

### Web

GitHub can host it: under **Settings, Pages**, choose **GitHub Actions** as the
source, then run the workflow with **Publish the web app** ticked. The page is
public, but it contains no data; every visitor signs in to their own account. Or
put the files of `Canto-web` at the root of any HTTPS server.

Browsers limit what a page may do:

- Notifications, the app lock, iCloud and Google Calendar are not available.
- Nextcloud and most CalDAV servers refuse connections from web pages.
- Only one tab can be open at a time.

## Connect services

**Todoist.** Choose **Continue with Todoist**, sign in on Todoist's page and
allow **Full access**. Read-only access is not enough. Canto never sees your
password. To end its access, sign out and remove Canto under **Settings,
Integrations** in Todoist.

If that page does not work, choose **Use an API token instead** and paste the
token from [Todoist, Settings, Integrations,
Developer](https://app.todoist.com/app/settings/integrations/developer). It
gives full access to the account, so treat it like a password.

**Nextcloud, Tasks.org and other CalDAV services.** Under **Settings, Connected
apps**, choose a service. Each project becomes a task list and each list a
project.

| Service | Sign in with |
|---|---|
| Nextcloud (needs its Tasks app or any calendar) | Your server's own login page |
| Tasks.org | An app password from [tasks.org](https://tasks.org/docs/app_passwords/); needs their subscription |
| mailbox.org, Posteo | Address and password |
| Fastmail, Infomaniak | An app password |
| Vikunja | A CalDAV token |
| Radicale, Baïkal, Synology and others | Server address, name and password |

Titles, notes, dates, repeats, priority, labels, sub-tasks and completion sync
both ways. Comments, files and deadlines do not. Canto can use Todoist and one
CalDAV service at once, which keeps a full copy of your tasks on that server.
Proton and Tuta offer no way to sync tasks.

**Google Calendar.** Two ways on phones, the second one also on a Mac:

- *Use an account from Settings.* Add the account in the phone's settings, on the
  iPhone under **Apps, Calendar, Calendar Accounts**, then choose it in Canto.
  Nothing to set up, but without Google Tasks. On Android the calendar named
  Canto then stays on the phone.
- *Sign in with Google.* Also brings in Google Tasks. Google only allows this
  for registered apps, so you need a client ID once:

  1. Create a project in the [Google Cloud
     console](https://console.cloud.google.com/) and enable the **Google
     Calendar API** and the **Google Tasks API**.
  2. Set up the consent screen for **External** users, then choose **Publish
     app**. While it is in *Testing*, Google ends every sign-in after 7 days.
     Without a review by Google, its page shows a warning first; choose
     **Advanced** to continue.
  3. Create an OAuth client of type **iOS** with the bundle ID
     `dev.cadence.cadence`.
  4. Add it to your GitHub repository under **Settings, Secrets and variables,
     Actions, Variables** as `GOOGLE_CLIENT_ID` and run the workflow again. On
     an iPhone or Mac you can instead paste it into Canto under **Use my
     client ID**. It is not a secret.

After connecting, Canto brings in all past events, those of the next two
years, and open Google Tasks, and syncs changes both ways. Your own tasks go to
a calendar named Canto, or stay in the one named Cadence if you had it before.
After disconnecting, everything stays in Canto and can still be edited there.
**Delete Google Calendar data** removes it from Canto at any time and leaves
Google's copy alone.

**iCloud Calendar.** Works on the iPhone, Android and Mac. Apple lets other apps
in with a password made for each of them, which needs two-factor authentication:

1. Sign in at [account.apple.com](https://account.apple.com/), open **Sign-In and
   Security**, then **App-Specific Passwords**, and create one named Canto.
2. In Canto choose **Sign in to iCloud** and enter the email of your Apple
   Account and that password. You can revoke it on the same page.

Canto brings in all past events and those of the next two years, and syncs
changes both ways. Of a repeating event, an edit or deletion changes only that
one repeat. Invitations from others cannot be edited. **Put my tasks in this
calendar** adds a calendar named Canto. Calendars you only subscribe to are not
part of this.

If the iPhone's own Apple Calendar is connected too, the calendars of iCloud move
to this connection with their reminders and settings, so nothing shows up twice.
Canto recognizes them by their names.

**Apple Calendar, or Calendars on this phone.** Allow access when asked. This
covers every account in the phone's settings, such as iCloud, Outlook or DAVx5,
and works like Google Calendar.

**One-way sync.** Switched on for a calendar connection, events only travel from
the calendar to Canto. Editing or deleting one in Canto leaves the calendar
as it is, also if you switch back later. Details you did not edit still follow
the calendar, and **Bring back deleted events** shows them again. Your own tasks
in the calendar named Canto and Google Tasks are not affected.

**Notion.** Create an internal integration at
[notion.so/profile/integrations](https://www.notion.so/profile/integrations)
with permission to read, insert and update content. Open the database in Notion,
add the integration under **Connections**, then paste the token into Canto and
choose the database and what should sync.

- Tasks become rows, and new rows become tasks.
- With **Sync events**, the events of connected calendars get rows too, told
  apart by the **Kind** column. Changes work both ways. Repeating events get
  rows from 30 days back to 60 days ahead.
- A new row with a date and the kind **Event** goes to the calendar chosen under
  **New events go to**, or to the one named in its **Project** column. With
  one-way sync it stays in Canto.
- Your other devices show these events too, also those from calendars they cannot
  reach, such as the iPhone's own on a Mac. Edits there go through Notion back to
  the calendar.
- Switching events off leaves their rows in Notion as they are.
- With **Keep files in Notion**, files you attach to a task go to the end of its
  page instead of to Todoist. The comment in Todoist gets a link, so all your
  devices find them. Free workspaces take 5 MB per file. Deleting the comment in
  Canto also deletes the file. Files are not encrypted, also with a key.

Notion takes about three rows per second, so the first sync of a thousand events
needs several minutes. If you leave Canto, it goes on when you come back. Reading
is faster, with 100 rows at a time and the next events first.

If both sides changed the same item, the version in Canto wins. CalDAV and
Google Tasks combine changes to different details, such as a new date here and a
new title there.

## Development

Uses the Flutter version pinned in [.fvmrc](.fvmrc):

```sh
flutter pub get
flutter analyze
flutter test
```

Each installation registers itself with Todoist (OAuth dynamic client
registration with PKCE), so there is no client ID or secret to configure.
Todoist returns to `canto://callback`, or to `auth.html` in the browser. Its
documentation asks for an HTTPS address, but its server accepts the first one
too (checked in December 2026).

The live tests create and delete tasks in real accounts. They are skipped unless
an account is given:

```sh
TODOIST_TOKEN_FILE=/path/to/token flutter test test/live
CALDAV_URL=http://localhost:5232 CALDAV_USER=test CALDAV_PASSWORD=test \
  flutter test test/live
```

| Folder | Contents |
|---|---|
| `lib/core` | Dates, recurrence, Quick Add, filters, models, encryption |
| `lib/data` | Todoist sign-in and API, offline store and change queue |
| `lib/focus` | Timer, sessions, habits |
| `lib/integrations` | CalDAV, Google, Apple and Notion sync |
| `lib/services` | Notifications, sounds, CSV, key storage, app lock |
| `lib/ui` | Screens by topic; `common` holds theme, components and e-ink mode |

The interface rules are in the [design system](docs/design-system.md).
`tool/illustrations.py` generates the artwork and the icons, and
`tool/app_repo.py` the app repository. The focus sounds come from Pomodoist.
`assets/fonts` is Roboto by Google, under the Apache License 2.0.
