# Working on this repository

Two native apps, `src/` for the iPad (iOS 9) and `android/`, that should keep the
same features. See README.md, docs/features.md and docs/testing.md.

## Working on a feature

GitHub runs every test on each push to a pull request. Use that from the start; do not
wait until everything has passed here.

1. Open the pull request right after starting the branch, as a draft until it is ready.
2. Run `test/all.sh` once, to see what fails.
3. Fix only what failed, one device at a time until it is solid, then the next. Run just
   that part: `test/run.sh`, `test/screens.sh`, `android/test/run.sh`, or
   `test/all.sh 21` for one Android version. Do not repeat what passed.
4. Push after every fix. GitHub runs everything again meanwhile.
5. It is ready when all of GitHub's checks have passed on the last commit.

- Something fails: find out why. Do not skip it, raise a limit, or accept new
  pictures (`update`) without having looked at them.
- A missing Android image: `sdkmanager "system-images;android-API;default;arm64-v8a"`
  (`x86_64` on an Intel computer). `android/test/versions` lists the ones needed; keep
  it the same as in `.github/workflows/android.yml`.

## When GitHub has no Mac free

It cancels a job that waited 15 minutes ("not acquired by Runner"). That is not a
failed test: `gh run rerun RUN --failed`. If it still gets none, the PR can be merged on
the local run. Say so in a comment on the PR: the commit, and the last line of
`test/all.sh` run on exactly that commit. Never for a job that ran and failed.

## Releases

The owner publishes them on GitHub's Releases page ([docs/releasing.md](docs/releasing.md)).
Never create or push a tag, or create a release.

## Never in the repository

Server addresses, IP addresses, names of people or computers, passwords, signing keys.
`sources.local.json` is for your own servers, and git ignores it. The tests use a fake
server on 127.0.0.1.

## Real devices

`android/test/device.sh` erases the app's settings, so it runs on emulators only.
