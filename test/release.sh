#!/bin/bash
# Tries .github/release.sh with an invented GitHub: the program gh below, which keeps
# branches, tags, pull requests and releases in a file. Needs only Python and jq.
set -euo pipefail
cd "$(dirname "$0")/.."
RUN=$PWD/.github/release.sh T=$(mktemp -d); trap 'rm -rf "${T:?}"' EXIT
mkdir "$T/bin"; cat > "$T/bin/gh" <<'P'
#!/usr/bin/env python3
import base64, json, os, subprocess, sys
F = os.environ["FAKE"]; s = json.load(open(F)); a = sys.argv[1:]
def end(d=None, q=None):
    json.dump(s, open(F, "w"), indent=1)
    if d is not None: sys.stdout.write(d if isinstance(d, str) else subprocess.run(["jq", "-r", q or "."], input=json.dumps(d), text=True, stdout=subprocess.PIPE, check=True).stdout)
    sys.exit()
def no(why): sys.stderr.write(why + "\n"); sys.exit(1)
o, f, pos = {}, {}, []
while a:
    x = a.pop(0)
    if x in ("-f", "-F"): k, v = a.pop(0).split("=", 1); f[k] = v
    elif x in ("--draft", "--latest", "--clobber"): o[x] = True
    elif x.startswith("--") and "=" in x: k, v = x.split("=", 1); o[k] = v
    elif x.startswith("-"): o[x] = a.pop(0)
    else: pos.append(x)
q = o.get("-q")
if pos[0] == "api":
    p = pos[1].replace("repos/me/it/", "", 1); how = o.get("-X", "POST" if f else "GET"); refs = s["refs"]
    if p.startswith("git/matching-refs/"): end([{"ref": r, "object": {"sha": c}} for r, c in refs.items() if r.startswith("refs/" + p[18:])], q)
    if p == "git/ref/heads/main": end({"object": {"sha": refs["refs/heads/main"]}}, q)
    if p == "git/refs":
        if f["ref"] in refs: no("HTTP 422")
        refs[f["ref"]] = f["sha"]; end({}, q)
    if p.startswith("git/refs/"):
        r = p[4:]
        if r not in refs: no("HTTP 422")
        if how == "DELETE": del refs[r]
        else: refs[r] = f["sha"]; s["versions"].pop(r[11:], None)
        end()
    if p.startswith("contents/VERSION"):
        if how == "PUT": s["versions"][f["branch"]] = base64.b64decode(f["content"]).decode().strip(); end({}, q)
        v = s["versions"].get(p.split("ref=")[1], s["versions"]["main"])
        if "-H" in o: end(v + "\n")
        end({"sha": "blob"}, q)
    if p == "releases/generate-notes": end({"body": "written for you"}, q)
if pos[:2] == ["pr", "list"]: end([{"url": u} for u, h in s["prs"].items() if h == o["--head"]], q)
if pos[:2] == ["pr", "create"]:
    if s.get("forbidden"): no("GitHub Actions is not permitted to create or approve pull requests")
    s["prs"]["pr%d" % (len(s["prs"]) + 1)] = o["--head"]; end("pr%d\n" % len(s["prs"]))
if pos[0] == "release":
    if s.get("broken"): no("HTTP 502")
    r = s["releases"].get(pos[2])
    if pos[1] == "create": s["releases"][pos[2]] = {"isDraft": True, "assets": [], "isPrerelease": False, "body": o["--notes"]}; end()
    if r is None: no("release not found")
    if pos[1] == "view": end(r, q)
    if pos[1] == "upload": r["assets"] = sorted(set(r["assets"]) | set(map(os.path.basename, pos[3:]))); end()
    if pos[1] == "edit":
        if "--notes-file" in o: r["body"] = open(o["--notes-file"]).read().strip()
        if o.get("--draft") is True: r["isDraft"] = True
        if o.get("--draft") == "false": r["isDraft"] = False; s["refs"].setdefault("refs/tags/" + pos[2], o["--target"]); r["latest"] = "--latest" in o
        end()
no("the invented GitHub does not know: " + " ".join(sys.argv[1:]))
P
chmod +x "$T/bin/gh"; cd "$T"
export PATH=$T/bin:$PATH FAKE=$T/state GH_REPO=me/it GITHUB_OUTPUT=$T/out GITHUB_STEP_SUMMARY=$T/summary
bad=0 A=$(printf 'a%.0s' {1..40}) B=$(printf 'b%.0s' {1..40})
ok() { if [ "$2" = "$3" ]; then echo "ok   $1"; else echo "FAIL $1: $2, not $3"; cat log; bad=1; fi; }
is() { jq -c "$1" state; }
# a release v$1 was published at commit A, where VERSION and the one on main say 1.2.3
begin() { : > out; echo 1.2.3 > VERSION; jq -n --arg t "v$1" --arg a "$A" '{refs: {"refs/heads/main": $a, ("refs/tags/" + $t): $a}, versions: {main: "1.2.3"}, prs: {}, releases: {($t): {isDraft: false, assets: [], isPrerelease: false, body: "mine"}}}' > state; }
change() { jq "$1" state > new; mv new state; }
go() { GITHUB_EVENT_NAME=$1 GITHUB_SHA=$2 TAG=${3-} "$RUN" "${@:4}" > log 2>&1 && echo yes || echo no; }
merged() { echo "$1" > VERSION; change ".refs[\"refs/heads/main\"] = \"$B\" | .versions.main = \"$1\" | .prs = {}"; : > out; }

begin 1.2.4; ok "a new tag" "$(go release "$A" v1.2.4 plan)" yes
ok "a pull request with the new version" "$(is '[.prs.pr1, .versions["release/v1.2.4"], .versions.main]')" '["release/v1.2.4","1.2.4","1.2.3"]'
ok "the release waits as a draft without a tag, with its text" "$(is '[.releases["v1.2.4"].isDraft, .releases["v1.2.4"].body, .refs["refs/tags/v1.2.4"]]')" '[true,"mine",null]'
ok "nothing is built yet" "$(cat out)" ""
ok "once more: the same pull request" "$(go release "$A" v1.2.4 plan) $(is '.prs | length')" "yes 1"
merged 1.2.4; ok "merged: that version is built" "$(go push "$B" "" plan) $(cat out)" "yes tag=v1.2.4"
ok "published" "$(go push "$B" v1.2.4 publish x/a.apk)" yes
ok "with the file, its text, and the tag at the merge" "$(is '[(.releases["v1.2.4"] | .isDraft, .assets, .body, .latest), .refs["refs/tags/v1.2.4"]]')" "[false,[\"a.apk\"],\"mine\",true,\"$B\"]"
ok "the other file comes later" "$(go push "$B" "" plan) $(go push "$B" v1.2.4 publish x/a.apk x/b.deb) $(is '.releases["v1.2.4"].assets')" 'yes yes ["a.apk","b.deb"]'
ok "released already: refused from another commit" "$(go push "$A" "" plan) $(go push "$A" v1.2.4 publish x/a.apk) $(is '.refs["refs/tags/v1.2.4"]')" "no no \"$B\""

begin 1.2.3; ok "VERSION is right already: built at once" "$(go release "$A" v1.2.3 plan) $(cat out) $(go release "$A" v1.2.3 publish x/a.apk) $(is '[.releases["v1.2.3"].isDraft, .prs]')" "yes tag=v1.2.3 yes [false,{}]"
begin 1.2.4; merged 1.2.4; ok "published without files on an older commit: moved to this one" "$(go push "$B" "" plan) $(go push "$B" v1.2.4 publish x/a.apk) $(is '[.releases["v1.2.4"].isDraft, .releases["v1.2.4"].body, .refs["refs/tags/v1.2.4"]]')" "yes yes [false,\"mine\",\"$B\"]"
begin 1.2.3; change '.releases = {} | del(.refs["refs/tags/v1.2.3"])'; merged 1.2.4; ok "no release yet: made, with a text" "$(go push "$B" "" plan) $(go push "$B" v1.2.4 publish x/a.apk) $(is '.releases["v1.2.4"] | [.isDraft, .body]')" 'yes yes [false,"written for you"]'
begin 1.2.4; change '.releases["v1.2.4"].isPrerelease = true'; merged 1.2.4; ok "a pre-release is not the latest" "$(go push "$B" v1.2.4 publish x/a.apk) $(is '.releases["v1.2.4"].latest')" "yes false"
for v in 1.2.2 1.2.100 1.2 01.2.4 1.2.4-beta; do begin $v; is . > was; ok "$v: refused, and nothing is changed" "$(go release "$A" v$v plan) $(is . | cmp - was && echo same)" "no same"; done
begin 1.2.4; change '.forbidden = true'; ok "not allowed to open a pull request: says so, and the release stays" "$(go release "$A" v1.2.4 plan) $(grep -c 'Allow GitHub Actions' log) $(is '.releases["v1.2.4"].isDraft')" "no 1 false"
change '.forbidden = false'; ok "allowed then: works" "$(go release "$A" v1.2.4 plan) $(is '[.prs.pr1, .releases["v1.2.4"].isDraft]')" 'yes ["release/v1.2.4",true]'
begin 1.2.4; change '.broken = true'; merged 1.2.4; ok "GitHub does not answer: no second release" "$(go push "$B" v1.2.4 publish x/a.apk)" no
exit $bad
