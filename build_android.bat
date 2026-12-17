@echo off
rem Builds the Karen Android app: mobile\build\app\outputs\flutter-apk\app-release.apk
rem Avast's HTTPS scanning breaks Gradle downloads, so Java uses a copy of its
rem certificate list with the Avast root added (.anvi\java-truststore).
rem If the build fails with "Path does not chain with any of the trust anchors",
rem Avast has made a new root: rebuild the truststore from Android Studio's
rem jbr\lib\security\cacerts plus the "Avast Web/Mail Shield Root" now in the
rem Windows Root store (export it to .anvi\avast-root.cer, keytool -importcert).
cd /d "%~dp0mobile"
set "PATH=C:\Users\gkous\Desktop\flutter\flutter\bin;%PATH%"
if exist "%~dp0.anvi\java-truststore" set "JAVA_TOOL_OPTIONS=-Djavax.net.ssl.trustStore=%~dp0.anvi\java-truststore -Djavax.net.ssl.trustStorePassword=changeit"
rem A Gradle daemon started without this truststore would be reused and fail
rem again, so stop any running daemons first.
call android\gradlew.bat -p android --stop >nul 2>&1
call flutter build apk --release
if errorlevel 1 exit /b 1
copy /y "build\app\outputs\flutter-apk\app-release.apk" "%~dp0Karen.apk" >nul
echo.
echo Built: %~dp0Karen.apk
