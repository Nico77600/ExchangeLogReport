@echo off
setlocal
set POWERSHELL_TELEMETRY_OPTOUT=1
set POWERSHELL_UPDATECHECK=Off
if not exist "%~dp0powershell\pwsh.exe" (
  echo The bundled PowerShell runtime is missing. Extract the complete package.
  pause
  exit /b 1
)
rem Modules come from the package only: the console never loads one from a folder that a standard user can write.
set "PSModulePath=%~dp0powershell\Modules"
"%~dp0powershell\pwsh.exe" -NoLogo -NoProfile -File "%~dp0src\Test-PackageIntegrity.ps1" -Root "%~dp0." -Distribution -SuppressTrustWarning
if not "%errorlevel%"=="0" (
  echo The package could not be verified. Read the message above.
  more < "%~dp0Start-Setup.ps1:Zone.Identifier" >nul 2>&1 && echo The files carry a download mark. Unblock them once, as administrator, before the console uses them: Get-ChildItem -LiteralPath "%~dp0." -Recurse -File -Force ^| Unblock-File
  pause
  exit /b 1
)
rem Only -Check is passed on. Any other argument is refused: a script or a task cannot start the console, and no argument names a file or a value.
set "check="
if "%~1"=="" goto :start
if /i not "%~1"=="-Check" goto :refuse
if not "%~2"=="" goto :refuse
set "check=-Check"
:start
"%~dp0powershell\pwsh.exe" -NoLogo -NoProfile -STA -File "%~dp0Start-Setup.ps1" %check%
set "result=%errorlevel%"
if not "%result%"=="0" if not defined check pause
exit /b %result%
:refuse
echo Start-Setup.cmd takes no argument but -Check. Run it without arguments to open the console, or with -Check to check the configuration as text.
exit /b 2
