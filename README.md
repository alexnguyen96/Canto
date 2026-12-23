# Canto

Books, audiobooks and podcasts in one quiet app for iPhone, iPad, Android, Mac
and the browser. It looks and works like Apple's Books on iOS 15, and gets its
books from your own [BookOrbit](https://github.com/bookorbit/bookorbit) and
[Audiobookshelf](https://github.com/advplyr/audiobookshelf) servers. Licensed
under [AGPL-3.0-only](LICENSE).

## What it does

- **Player in one colour.** White, black, the colour of the cover, or whichever
  suits the light or dark appearance. A blurred cover is there too. Change it
  under **Settings, Player Colour**.
- **Reading.** Pages that curl under your finger, as in Books. Two pages side by
  side on wide screens, scrolling if you prefer, a choice of fonts, highlights and
  notes, bookmarks and search. Opens EPUB, PDF and CBZ, also from your device.
- **Listening.** Chapters, bookmarks, speed, sleep timer, and controls on the
  lock screen and headphones.
- **Podcasts.** Any RSS feed, shows from Audiobookshelf, or your Pocket Casts
  account, with Up Next, transcripts and downloads. Ads can be passed over while
  playing; see [Podcasts](#podcasts).
- **Offline.** Downloads read and play without a connection, and places are sent
  when it is back.
- **Paper mode.** Plain black on white without movement, for e-ink screens.

## Get the apps

The [Canto workflow](.github/workflows/canto.yml) builds all of them on GitHub's
computers, so you need neither a Mac nor any tools.

1. Push this repository to a GitHub repository you own, with Actions enabled.
2. Open **Actions, Canto** and wait for the run, or choose **Run workflow**.
3. Download the artifact you need and unzip it.

| Artifact | Contents |
|---|---|
| `Canto-iPhone` | `Canto-unsigned.ipa`, iOS 15 or later |
| `Canto-Android` | `Canto.apk`, Android 7 or later |
| `Canto-Mac` | `Canto-Mac.zip`, macOS 12 or later, Apple and Intel chips |
| `Canto-web` | The files of the web app |

### iPhone and iPad

**With updates.** Every run on the default branch also publishes a
[release](https://github.com/alexnguyen96/Pocket/releases/latest) with all the
apps, and an app repository for the iPhone. Add its address once in FlareStore, under
**Repos, Add Repository**, and new versions show up there:

```
https://github.com/alexnguyen96/Pocket/releases/latest/download/apps.json
```

AltStore, SideStore, Feather and similar apps read the same address. In your own
copy, replace the owner and the name of the repository, which must be public.
Sign updates with the certificate and bundle ID of the installed app; otherwise
iOS refuses them or installs a second, empty Canto.

**By hand.** Install the IPA with Sideloadly or AltStore, which sign it with your
Apple ID.

Either way, trust the certificate under **Settings, General, VPN & Device
Management**, and turn on **Developer Mode** under **Privacy & Security**. With a
free Apple ID the app stops opening after 7 days until it is installed again.
Installing over the existing app keeps its data.

### Android

Open the APK on the phone and allow the installation. Android only installs an
update signed with the same key as the installed app. Without your own key every
build gets a new one, and you would have to uninstall the app first. Set up a key
once:

1. Run `tool/android_key.sh ~/canto.jks`. It needs Java.
2. In your GitHub repository, open **Settings, Secrets and variables, Actions**
   and add the two printed values as secrets, `ANDROID_KEYSTORE_BASE64` and
   `ANDROID_KEYSTORE_PASSWORD`.
3. Keep the file and the password somewhere safe, and out of the repository.

### Mac

Move **Canto** into **Applications** and open it. macOS blocks it the first time,
because it is not signed with a paid Apple account. Choose **Open Anyway** under
**System Settings, Privacy & Security**. Playback goes on when the window is
closed; click the Dock icon to bring it back.

### Web

Browsers only let a page talk to a server that allows it. BookOrbit does not
allow other pages, and Audiobookshelf only after you set `ALLOW_CORS=1`. The
simple way round this is to serve Canto and both servers from one address. With
[Caddy](https://caddyserver.com) and the files of `Canto-web` in `/srv/canto`:

```
books.example.com {
	handle_path /bookorbit/* {
		reverse_proxy localhost:3000
	}
	handle_path /abs/* {
		reverse_proxy localhost:13378
	}
	handle {
		root * /srv/canto
		file_server
	}
}
```

Put in the addresses your servers run at. In Canto, sign in to
`https://books.example.com/bookorbit` and `https://books.example.com/abs`.

Emoji and scripts the app's fonts lack, such as Chinese, are loaded from Google's
font server in a browser. The apps do not do that.

## Servers

Choose **Settings, Add a Server** and enter its address, name and password. For
Audiobookshelf an API key works too. Several servers can be used at once, and a
book that is on two of them appears once.

| | BookOrbit | Audiobookshelf |
|---|---|---|
| Books, audiobooks, series, authors, collections | ✓ | ✓ |
| Reading and listening place | ✓ | ✓ |
| Podcasts | | ✓ |
| Audio bookmarks | ✓ | ✓ |
| Highlights and notes | ✓ | On the device |

Canto uses the interface BookOrbit's own web page uses. Its makers welcome other
apps but do not promise to keep it the same, so an update of BookOrbit can break
something here.

Sign-ins are kept in the keychain (iPhone, Mac), the Keystore (Android) or the
browser's storage. Canto has no server, analytics or ads of its own.

## Podcasts

**Ads.** Canto never changes an episode. It finds ads and passes over them while
playing; tap **Hear it** to go back. It looks for them by comparing two downloads
of an episode, because inserted ads differ between them, by comparing episodes of
a show with each other, and by reading transcripts, chapters and show notes for
sponsor messages. This works on downloaded episodes and can miss ads or, more
rarely, skip something else. Every skip is listed on the episode's page.

**Pocket Casts.** Canto can take the place of the Pocket Casts app. Sign in under
**Settings, Pocket Casts**, with a password or, for Google and Apple accounts, with
a browser. From then on your shows, folders, playlists, Up Next, places, stars,
archive, bookmarks, history, files and the settings of each show are kept the same
on both sides. Folders and bookmarks travel with Pocket Casts Plus only; in Canto
they work without it. Without an account everything stays on the device.

Pocket Casts offers no official interface for other apps, so this can stop working.

**Silence and volume.** Trimming silence and boosting voices work on downloaded MP3
files, and on Android also while streaming.

## Development

Uses the Flutter version pinned in [.fvmrc](.fvmrc):

```sh
flutter pub get
flutter analyze
flutter test
```

| Folder | Contents |
|---|---|
| `lib/core` | Books, places and text |
| `lib/data` | The library, storage, downloads and covers |
| `lib/servers` | BookOrbit and Audiobookshelf |
| `lib/podcasts` | Feeds, Pocket Casts; `ads` finds ads |
| `lib/player` | Playback and the system's controls |
| `lib/reader` | EPUB layout, pages and the curl |
| `lib/ui` | Screens |

`test/screens_test.dart` saves a picture of every screen to the folder named in
`SCREENS`. `tool/icon.py` draws the icons and `tool/app_repo.py` writes the app
repository.

Parts come from [Absorb](https://github.com/pounat/absorb) (the page curl) and
[q2-pocket](https://github.com/group-a-study/q2-pocket) (finding ads). See
[NOTICE.md](NOTICE.md). Canto is not made or supported by Apple, BookOrbit,
Audiobookshelf or Pocket Casts.
