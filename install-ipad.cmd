@echo off
rem install-ipad.cmd IPAD_IP    the same as install-ipad.sh, for Windows 10 and newer
setlocal
set "IP=%~1"
if not defined IP echo usage: install-ipad.cmd IPAD_IP    (on the iPad: Settings, Wi-Fi, the i)& exit /b 2
set "R=https://github.com/dhruvb14/immich-slideshow-old-devices-native-app/releases"
set "U="
for /f "delims=" %%i in ('curl -fsS -o NUL -w "%%{redirect_url}" "%R%/latest"') do set "U=%%i"
if not defined U echo Found no release at %R%& exit /b 1
for %%i in ("%U%") do set "V=%%~nxi"
set "V=%V:~1%"
set "F=%TEMP%\PhotoFrame-%V%-ios9.deb"
echo Downloading Photo Frame %V%...
curl -fsSL -o "%F%" "%R%/download/v%V%/PhotoFrame-%V%-ios9.deb"
if errorlevel 1 echo Release %V% has no file for the iPad yet: try again later.& exit /b 1
echo Installing on %IP%. The password it asks for is the iPad's: alpine, unless you changed it.
ssh -o ConnectTimeout=15 -o HostKeyAlgorithms=+ssh-rsa -o PubkeyAcceptedKeyTypes=+ssh-rsa "root@%IP%" "cat > /tmp/p.deb && dpkg -i /tmp/p.deb; r=$?; rm -f /tmp/p.deb; exit $r" < "%F%"
set "E=%ERRORLEVEL%"
del "%F%"
if not "%E%"=="0" (
	echo Not installed. If ldid or uikittools is missing above: install Link Identity Editor
	echo or UIKit Tools in Cydia, and run this again.
	exit /b 1
)
echo Done: Photo Frame %V% is on the iPad, and opens by itself.
