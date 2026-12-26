#!/bin/bash
# git diff --name-only ... | .github/affects.sh     which app's tests do these files need?
# A file that is not known to belong to one app needs both.
set -euo pipefail
ipad=false android=false
while read -r f; do
	case $f in
	*.md | install-ipad.*) ;;      # those fetch a release
	android/* | test/screenshots/android-*) android=true ;;
	src/* | stubs/* | pkg/* | test/screenshots/ios/* | test/*.m | test/run.sh | test/screens.sh) ipad=true ;;
	build.sh | package.sh | install.sh | uninstall.sh | setup-ssh.sh | snapshot.sh) ipad=true ;;
	*) ipad=true android=true ;;
	esac
done
echo "ipad=$ipad"; echo "android=$android"
