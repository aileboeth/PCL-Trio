@echo off
rem Self-built Horizon 26.3 client. Own data folder: pcl-trio\run\home (PCL2 is not touched).
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0tools\run-client.ps1" %*
if errorlevel 1 pause
