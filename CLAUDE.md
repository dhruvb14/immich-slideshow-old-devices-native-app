# Working on this repository

Two native apps, `src/` for the iPad (iOS 9) and `android/`, that should keep the
same features. See README.md, docs/features.md and docs/testing.md.

## Before every push

**Run `test/all.sh` and push only when it ends with "all passed".** GitHub's Mac and
Android machines are slow, so they confirm what already passed here; they are not the
place to find out. This includes the screenshot tests.

- Everything passed and you changed something small after it? Run only the parts it can
  affect, such as `test/all.sh 36` for a fix on one Android version. App code changed:
  everything again. Only text in `*.md` files changed: nothing.
- While working, run just the part you need: `test/run.sh`, `test/screens.sh`,
  `android/test/run.sh`, or `test/all.sh 21` for one Android version.
- Something fails: find out why. Do not skip it, raise a limit, or accept new
  pictures (`update`) without having looked at them.
- A missing Android image: `sdkmanager "system-images;android-API;default;arm64-v8a"`
  (`x86_64` on an Intel computer). `android/test/versions` lists the ones needed; keep
  it the same as in `.github/workflows/ui.yml`.

## The UI tests run at night

Pull requests run the unit tests and build both apps. The simulator and the emulators run
every night on `main`; when they fail, the issue "UI tests fail on main" opens: see to it
first. When a change is meant to alter a screen, give its pull request the label
`ui-tests` once it is ready: that runs them there, and adds the new pictures.

## When GitHub adds screenshots to a pull request

A workflow's own commit ("Pictures: ... changed") does not start the tests: they wait for
the owner to approve them. Do not leave a pull request like that. After each push, when
the checks have ended, `git pull`; if there is such a commit:

1. Look at each picture in it. A change that was not meant is a mistake to fix, not to keep.
2. If they are right, push an empty commit, which starts the tests without an approval:
   `git commit --allow-empty -m "Run the tests with the new pictures" && git push`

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
