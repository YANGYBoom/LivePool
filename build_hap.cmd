@echo off
rem ---------------------------------------------------------------------------
rem livepool HarmonyOS HAP build - double-click friendly.
rem
rem Run this OUTSIDE WorkBuddy (explorer double-click, or a plain cmd window).
rem Processes launched by the WorkBuddy agent inherit a file-system safety layer
rem that costs ~5.7 s per NEW file (vs 3 ms inside %TEMP%), which turns the
rem build from minutes into hours. A normal terminal has no such layer.
rem
rem Usage: build_hap.cmd [debug|release|profile|verbose]
rem   verbose -> debug build with -v, log written to build_verbose.log
rem ---------------------------------------------------------------------------
setlocal enabledelayedexpansion
cd /d "%~dp0"

set "FLUTTER_ROOT=C:\Users\Administrator\dev\flutter_ohos"
set "DEVECO_HOME=C:\deveco\DevEco Studio"
set "OHPM_SHIM=C:\Users\Administrator\dev\ohpm_shim\ohpm.bat"

rem ---------------------------------------------------------------------------
rem 1) node - hvigorw.bat needs node.exe on PATH or NODE_HOME.
rem ---------------------------------------------------------------------------
set "NODE_HOME=%DEVECO_HOME%\tools\node"
set "PATH=%NODE_HOME%;%PATH%"

rem ---------------------------------------------------------------------------
rem 2) git - flutter.bat aborts with "Unable to find git in your PATH" before
rem    anything else runs, so it must be resolvable from the caller's PATH.
rem    This machine only has the PortableGit bundled with WorkBuddy.
rem ---------------------------------------------------------------------------
set "GIT_DIR="
for /f "delims=" %%i in ('where git 2^>nul') do if not defined GIT_DIR set "GIT_DIR=%%~dpi"
if defined GIT_DIR goto :git_ready
for %%d in (
  "C:\Program Files\WorkBuddy\resources\vendor\PortableGit\cmd"
  "C:\Program Files\Git\cmd"
  "C:\Program Files (x86)\Git\cmd"
  "%LOCALAPPDATA%\Programs\Git\cmd"
) do (
  if not defined GIT_DIR if exist "%%~d\git.exe" set "GIT_DIR=%%~d"
)
:git_ready
if not defined GIT_DIR (
  echo [X] git not found. Install Git for Windows or add git\cmd to PATH.
  echo.
  pause
  exit /b 1
)
set "PATH=%GIT_DIR%;%PATH%"

rem ---------------------------------------------------------------------------
rem 3) SDK / JDK / flutter-ohos environment
rem ---------------------------------------------------------------------------
set "PATH=%FLUTTER_ROOT%\bin;%DEVECO_HOME%\jbr\bin;%PATH%"
set "DEVECO_SDK_HOME=%DEVECO_HOME%\sdk"
set "HOS_SDK_HOME=%DEVECO_SDK_HOME%"
set "JAVA_HOME=%DEVECO_HOME%\jbr"
set "ohpmBin=%OHPM_SHIM%"
set "PUB_HOSTED_URL=https://pub.flutter-io.cn"
set "FLUTTER_STORAGE_BASE_URL=https://storage.flutter-io.cn"
set "FLUTTER_GIT_URL=https://atomgit.com/CPF-Flutter/flutter_flutter.git"

rem The agent host injects NODE_OPTIONS hooks; hvigor's child processes choke
rem on them. Clearing them is harmless in a plain shell.
set "NODE_OPTIONS="
set "FLUTTER_SUPPRESS_ANALYTICS=true"
set "CI=true"

rem ---------------------------------------------------------------------------
rem 4) mode
rem ---------------------------------------------------------------------------
set "MODE=%~1"
if "%MODE%"=="" set "MODE=debug"
set "VERBOSE=0"
if /i "%MODE%"=="verbose" (
  set "MODE=debug"
  set "VERBOSE=1"
)

echo ============================================================
echo  livepool  ^|  mode: %MODE%
echo  flutter : %FLUTTER_ROOT%
echo  ohpm    : %ohpmBin%
echo  node    : %NODE_HOME%
echo  git     : %GIT_DIR%
echo ============================================================
echo.

where git | findstr /i "git.exe" >nul || goto :no_git
call :show_version

if "%VERBOSE%"=="1" (
  echo [verbose] full log -^> build_verbose.log
  echo.
  call flutter -v build hap --%MODE% > build_verbose.log 2>&1
  set "RC=!ERRORLEVEL!"
  powershell -NoProfile -Command "Get-Content 'build_verbose.log' -Tail 40" 2>nul
) else (
  call flutter build hap --%MODE%
  set "RC=!ERRORLEVEL!"
)

echo.
echo ============================================================
if "!RC!"=="0" (
  echo  BUILD OK
  for %%f in (ohos\entry\build\default\outputs\default\*.hap) do (
    echo  HAP: %%~ff  ^(%%~zf bytes^)
  )
) else (
  echo  BUILD FAILED  ^(exit !RC!^)
  if "%VERBOSE%"=="0" echo  tip: run "build_hap.cmd verbose" for a full log.
)
echo ============================================================
echo.
pause
exit /b !RC!

:no_git
echo [X] git is still not on PATH after setup. Aborting.
pause
exit /b 1

:show_version
echo [env] git:    & git --version
echo [env] node:   & node --version
echo [env] java:   & java -version 2>&1 | findstr /i "version"
echo.
exit /b 0
