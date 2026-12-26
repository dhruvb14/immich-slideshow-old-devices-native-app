# Releasing

Both apps have the version in the file `VERSION`, such as `1.2.3`. On Android it
is also the version code 10203, so each part stays below 100.

1. Try the new version on a real iPad and Android device, and see that no issue *UI tests
   fail on main* is open.
2. On GitHub: **Releases**, **Draft a new release**.
3. **Choose a tag**: type `v` and the new version, such as `v1.2.3`, and pick **Create new
   tag on publish**. The target is `main`.
4. Title: `Photo Frame 1.2.3`. **Generate release notes** writes the changelog from the
   merged pull requests, to edit as you like. Without any text it is written for you.
5. **Publish release**. Within a minute GitHub opens the pull request *Version 1.2.3*
   from the branch `release/v1.2.3`, which changes `VERSION`, and makes the release a draft, without its tag.
6. Merge that pull request once its checks have passed. Nothing is tested after that.

GitHub then builds both apps, and publishes the release with
`PhotoFrame-1.2.3.apk` and `PhotoFrame-1.2.3-ios9.deb`, some minutes later. The tag is on
the commit of that merge, so the release has all that was on `main` by then. The *Release*
run under **Actions** shows how far it is (`.github/workflows/release.yml`). It publishes
nothing if both builds fail, and no APK signed with another key.

Changed your mind before merging? Close the pull request and delete the draft. A pull
request of your own that changes `VERSION` releases that version too.

GitHub has to be allowed to open the pull request, once: **Settings**, **Actions**,
**General**, **Allow GitHub Actions to create and approve pull requests**.

Only one file there? GitHub had no Mac free, or that build failed: open the run and
press **Re-run failed jobs**. Or build the iPad package on your own Mac with
`./package.sh`, from the commit of the tag, and add `build/PhotoFrame-1.2.3-ios9.deb`
to the release with **Edit**. It has no signing key, so it is just as good.

## The source for Cydia

The same run then puts the iPad package on GitHub Pages, at
<https://dhruvb14.github.io/immich-slideshow-old-devices-native-app/>, where Cydia gets it. That
needs no pull request and no commit: `pkg/source.py` makes the page from the release's file,
and `.github/workflows/cydia.yml` publishes it. A pre-release does not go there. To publish
it again: **Actions**, **Cydia source**, **Run workflow**.

GitHub Pages has to be on, once: **Settings**, **Pages**, **Source: GitHub Actions**.

## The Android signing key

Android takes an update only when it has the same key as the app already there.
**Lose the key, and everybody has to uninstall and start over.** Keep a copy of the
key and its password somewhere safe. Neither belongs in this repository; only the
key's fingerprint does, in `android/release-key.sha256`.

GitHub needs both as secrets, once:

```bash
base64 < release.jks | gh secret set ANDROID_KEYSTORE_BASE64
gh secret set ANDROID_KEYSTORE_PASS < release.jks.pass
```

The same key on your computer: `KEYSTORE=release.jks KEYSTORE_PASS=... android/build.sh`

## The iPad package

`./package.sh` builds it. There is no key: the iPad signs the app itself while
installing, as it does with `install.sh`.
