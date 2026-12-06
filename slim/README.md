# dsh-Go-slim

Remote-only build of [dsh-Go](https://github.com/ccch1mneyyy/dsh-go), rebuilt from source for every upstream release. For people who only use DSH Go as an SSH / Remote client and never run DSH on the phone itself.

- The 155 MB bundled Linux rootfs is left out (APK 238 MB → ~80 MB).
- The in-app updater reads **this repository's** releases, so the app updates itself.
- Everything else is upstream's code at the release tag, unmodified except one constant.

## How it works

`.github/workflows/build.yml` runs every 6 hours (or on demand) and, for each upstream release that has no release here yet:

1. checks out the upstream tag;
2. `slim/scripts/prepare.sh`: points `updateRepo` (`app/lib/update/update_config.dart`) at this repository; takes the runtime manifest and the licensed companion pack from the upstream APK;
3. `slim/scripts/build.sh`: `flutter build apk` with the updater's upstream feed / mirrors switched off (`DSH_UPDATE_MIRROR`, `DSH_UPDATE_FEED`, `DSH_UPDATE_MIRRORS` empty);
4. signs with the key in the repository secrets;
5. `slim/scripts/verify.sh`: signature valid, no runtime archive inside, updater string present, size sane;
6. publishes release `v<version>` with upstream's release notes.

The source tree in this fork is not used by the build; only `slim/` and the workflow matter. Upstream's own workflows were removed from the fork (they target self-hosted runners).

## Install

- Same package name as upstream, different signature: **uninstall upstream DSH Go first** (this clears its data).
- First launch: choose "远程主机", not "本机". Tapping "install local environment" fails because the archive is not bundled.

## Maintenance

- Secrets: `KEYSTORE_BASE64`, `KEYSTORE_PASSWORD`, `KEY_ALIAS`, `KEY_PASSWORD`. Back up the keystore: with another key the app must be uninstalled to update.
- A failed run publishes nothing. Typical causes: upstream renamed the `updateRepo` line (prepare), pubspec version differs from the tag (build), a runtime archive or missing updater string in the APK (verify).
- Branding and mascots belong to upstream (`ASSETS.md`). They may be used for building and running; a publicly redistributed derived build is asked to use its own name and art.
