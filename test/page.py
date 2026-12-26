#!/usr/bin/env python3
"""web/page.html lets the browser run only its own style and script, which it names by their hashes.
   test/page.py checks them; test/page.py update writes them, after each change of the page."""
import base64, hashlib, re, sys
name = "web/page.html"
old = page = open(name, encoding="utf-8").read()
for tag in "style", "script":
    inside = re.search("<%s>(.*?)</%s>" % (tag, tag), page, re.S).group(1)
    page = re.sub("%s-src 'sha256-[^']*'" % tag, "%s-src 'sha256-%s'" % (tag, base64.b64encode(hashlib.sha256(inside.encode()).digest()).decode()), page, count=1)
if sys.argv[1:] == ["update"]: open(name, "w", encoding="utf-8").write(page)
elif page != old: sys.exit("FAIL the page changed: test/page.py update")
if re.search(r"innerHTML|outerHTML|insertAdjacentHTML|document\.write|https?://(?!photos\.example)[a-z]|src=", re.sub(r"<!--.*?-->|/\*.*?\*/", "", page, flags=re.S).replace("'https://'", "")): sys.exit("FAIL the page puts in HTML, or loads from elsewhere")
print("ok   the page runs its own script only")
