@echo off
rem Double-click launcher for Install-WslPython.ps1.
rem Asks for administrator rights if needed, runs the script, then keeps the window open.
rem Any arguments are passed through to the script, e.g.: Install-WslPython.cmd -Option B -UseDefaults
rem Lists work too: Install-WslPython.cmd -PythonVersions 3.14,3.15 (the script splits them itself).
rem To retry a resumed run that stopped: Install-WslPython.cmd -Resume
setlocal DisableDelayedExpansion

rem The elevated copy is started with the marker --wslpy-elevated first, so it asks only once.
rem The arguments are stored without outer quotes, so & inside a quoted argument stays text, and
rem read only with delayed expansion, which never parses them again. Delayed expansion is still off
rem while they (and this file's path) are stored, so a ! in them is kept.
set "WSLPY_TRIED="
set "WSLPY_DIR=%~dp0"
set "WSLPY_SELF=%~f0"
set WSLPY_ARGS=%*
if /i "%~1"=="--wslpy-elevated" set "WSLPY_TRIED=1"
setlocal EnableDelayedExpansion
if defined WSLPY_TRIED set "WSLPY_ARGS=!WSLPY_ARGS:*--wslpy-elevated=!"

:checkadmin
rem fltmc works only with administrator rights (net session also fails when the Server service is off).
fltmc >nul 2>&1
if not errorlevel 1 goto run
if defined WSLPY_TRIED (
    echo ERROR: Still no administrator rights after the elevation prompt. Right-click Install-WslPython.cmd and choose Run as administrator.
    pause
    exit /b 1
)
goto elevate

:run
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "!WSLPY_DIR!Install-WslPython.ps1" !WSLPY_ARGS!
set "WSLPY_RC=%errorlevel%"
echo.
pause
exit /b %WSLPY_RC%

:elevate
echo Asking for administrator rights...
rem The path and arguments travel in environment variables, so quotes in them can't break the command.
rem The system cmd.exe runs this file with /s /c and one outer quote pair around the whole command:
rem /s strips exactly that pair, so a ( in the folder name or quotes in the arguments stay intact.
powershell.exe -NoProfile -Command "$q = [char]34; Start-Process -FilePath ($env:SystemRoot + '\System32\cmd.exe') -ArgumentList ('/d /s /c ' + $q + $q + $env:WSLPY_SELF + $q + ' --wslpy-elevated ' + $env:WSLPY_ARGS + $q) -Verb RunAs"
if errorlevel 1 (
    echo ERROR: Could not get administrator rights. Right-click Install-WslPython.cmd and choose Run as administrator.
    pause
    exit /b 1
)
exit /b 0
