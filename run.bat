@echo off
rem Windows launcher. Double-click, or: run.bat [--lan] [--port N] [--out DIR] [--update]
cd /d "%~dp0"
if exist .venv\Scripts\python.exe goto start
set "PY=python"
where py >nul 2>nul && set "PY=py -3"
%PY% --version >nul 2>nul || goto nopython
echo First run: setting up (about 10 MB)...
%PY% -m venv .venv || goto nopython
.venv\Scripts\python -m pip install -q --disable-pip-version-check -r requirements.txt
type nul > .venv\.last-update
:start
set "PYTHONPATH=%~dp0src"
.venv\Scripts\python -m pullclip.server %*
pause
exit /b
:nopython
echo Python 3.9+ is required. Install it with:
echo   winget install Python.Python.3.12
pause
