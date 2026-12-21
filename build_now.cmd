@echo off
rem non-interactive build runner (no pause). ASCII only on purpose.
rem
rem Usage: build_now.cmd [profile|debug|release]
rem   default = profile. A debug HAP is ~290 MB and runs on the JIT with all
rem   asserts on; that is what made the home grid feel slow to scroll. Profile
rem   is AOT compiled (same speed class as release) and still allows DevTools.
setlocal enabledelayedexpansion
cd /d "%~dp0"

set "MODE=%~1"
if "%MODE%"=="" set "MODE=profile"

rem Second arg: "trace" builds with the PLTRACE diagnostics enabled.
set "DEFINES="
if /I "%~2"=="trace" set "DEFINES=--dart-define=PL_TRACE=true"

set "LOG=%~dp0build_now.log"
set "FLUTTER_ROOT=C:\Users\Administrator\dev\flutter_ohos"
set "DEVECO_HOME=C:\deveco\DevEco Studio"

set "PATH=C:\Program Files\WorkBuddy\resources\vendor\PortableGit\cmd;%DEVECO_HOME%\tools\node;%FLUTTER_ROOT%\bin;%DEVECO_HOME%\jbr\bin;%PATH%"

set "NODE_HOME=%DEVECO_HOME%\tools\node"
set "DEVECO_SDK_HOME=%DEVECO_HOME%\sdk"
set "HOS_SDK_HOME=%DEVECO_SDK_HOME%"
set "JAVA_HOME=%DEVECO_HOME%\jbr"
set "ohpmBin=C:\Users\Administrator\dev\ohpm_shim\ohpm.bat"
rem Keep the mirror URL: resolving against pub.dev switches package_config to
rem the pub.dev cache, which invalidates the ffmpeg native-asset hook cache and
rem makes the build try to download a Linux bundle from GitHub (fails offline).
set "PUB_HOSTED_URL=https://pub.flutter-io.cn"
set "FLUTTER_STORAGE_BASE_URL=https://storage.flutter-io.cn"
set "NODE_OPTIONS="
set "FLUTTER_SUPPRESS_ANALYTICS=true"
set "CI=true"

where git || (echo [X] git missing & exit /b 1)
git --version

echo start > "%LOG%"
echo MODE=%MODE% >> "%LOG%"
echo JAVA_HOME=%JAVA_HOME% >> "%LOG%"
echo PATH=%PATH% >> "%LOG%"
"%JAVA_HOME%\bin\java.exe" -version >> "%LOG%" 2>&1
call flutter build hap --%MODE% !DEFINES! >> "%LOG%" 2>&1
set "RC=!ERRORLEVEL!"
echo rc=!RC! >> "%LOG%"
exit /b !RC!
