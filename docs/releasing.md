# Releasing

Both apps have the version in the file `VERSION`, such as `1.2.3`. On Android it
is also the version code 10203, so each part stays below 100.

1. Change `VERSION`, commit, and get it onto `main`.
2. Tag it with the same version and push the tag:

   ```bash
   git tag "v$(cat VERSION)" && git push origin "v$(cat VERSION)"
   ```

GitHub then tests and builds both (`.github/workflows/release.yml`) and publishes a
release with `PhotoFrame-VERSION.apk` and `PhotoFrame-VERSION-ios9.deb`. It stops when
the tag and `VERSION` differ, or when the APK is signed with another key.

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
