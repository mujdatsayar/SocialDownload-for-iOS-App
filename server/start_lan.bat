@echo off
title SocialDownload Server (iOS Backend)
cd /d "%~dp0"

if not exist ".venv\Scripts\python.exe" (
    echo Sanal ortam olusturuluyor ve paketler yukleniyor...
    python -m venv .venv
    ".venv\Scripts\pip.exe" install -r requirements.txt
)

netsh advfirewall firewall show rule name="SocialDownload 8000" >nul 2>&1
if errorlevel 1 (
    netsh advfirewall firewall add rule name="SocialDownload 8000" dir=in action=allow protocol=TCP localport=8000 >nul 2>&1
)

echo.
echo === iPhone'dan baglanmak icin bu IP adreslerinden birini kullanin ===
powershell -Command "Get-NetIPAddress -AddressFamily IPv4 | Where-Object { $_.IPAddress -notlike '127.*' -and $_.IPAddress -notlike '169.254.*' } | Select-Object -ExpandProperty IPAddress"
echo ====================================================================
echo Port: 8000 (Ornek: http://192.168.1.2:8000)
echo.

".venv\Scripts\python.exe" -m uvicorn app:app --host 0.0.0.0 --port 8000
pause
