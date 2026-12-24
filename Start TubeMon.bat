@echo off
start "" powershell.exe -NoProfile -STA -ExecutionPolicy Bypass -WindowStyle Hidden -File "%~dp0tools\youtube-downloader.ps1" -YtDlp "%~dp0yt-dlp.exe" -Ffmpeg "%~dp0ffmpeg.exe"