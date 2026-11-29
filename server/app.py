import importlib
import ipaddress
import json
import re
import shutil
import socket
import subprocess
import sys
import tempfile
import urllib.request
from pathlib import Path
from typing import Any
from urllib.parse import urlparse

import yt_dlp
from fastapi import BackgroundTasks, FastAPI, HTTPException, Query
from fastapi.responses import FileResponse
from pydantic import BaseModel

app = FastAPI(title="SocialDownload API", version="1.0.0")

BLOCKED_HOSTS = {"localhost", "127.0.0.1", "0.0.0.0", "::1"}


class ExtractRequest(BaseModel):
    url: str


def validate_public_url(raw_url: str) -> str:
    url = raw_url.strip()
    parsed = urlparse(url)
    if parsed.scheme not in {"http", "https"} or not parsed.netloc:
        raise HTTPException(status_code=400, detail="Geçerli bir bağlantı girin.")

    hostname = (parsed.hostname or "").lower()
    if not hostname or hostname in BLOCKED_HOSTS:
        raise HTTPException(status_code=400, detail="Yerel ağ adresleri desteklenmiyor.")

    try:
        ip = ipaddress.ip_address(hostname)
        if ip.is_private or ip.is_loopback or ip.is_link_local or ip.is_reserved:
            raise HTTPException(status_code=400, detail="Özel IP adresleri desteklenmiyor.")
    except ValueError:
        try:
            resolved = socket.gethostbyname(hostname)
            ip = ipaddress.ip_address(resolved)
            if ip.is_private or ip.is_loopback or ip.is_link_local or ip.is_reserved:
                raise HTTPException(status_code=400, detail="Özel ağa yönlenen adresler desteklenmiyor.")
        except socket.gaierror:
            pass

    return url


def sanitize_filename(name: str) -> str:
    cleaned = re.sub(r'[\\/*?:"<>|]+', "_", name).strip()
    return (cleaned[:100] or "media").strip(".")


def build_ydl_opts(extra: dict[str, Any] | None = None) -> dict[str, Any]:
    opts: dict[str, Any] = {
        "quiet": True,
        "no_warnings": True,
        "nocheckcertificate": True,
        "socket_timeout": 20,
        "extract_flat": False,
    }
    if extra:
        opts.update(extra)
    return opts


def fetch_latest_ytdlp_version() -> str | None:
    try:
        req = urllib.request.Request(
            "https://pypi.org/pypi/yt-dlp/json",
            headers={"User-Agent": "SocialDownload/1.0"},
        )
        with urllib.request.urlopen(req, timeout=8) as resp:
            data = json.loads(resp.read().decode("utf-8"))
            return data.get("info", {}).get("version")
    except Exception:
        return None


@app.get("/api/health")
def health() -> dict[str, Any]:
    return {
        "status": "ok",
        "ffmpeg_available": shutil.which("ffmpeg") is not None,
        "yt_dlp_version": yt_dlp.version.__version__,
    }


@app.get("/api/engine/status")
def engine_status() -> dict[str, Any]:
    current = yt_dlp.version.__version__
    latest = fetch_latest_ytdlp_version()
    update_available = bool(latest and latest != current)
    return {
        "current_version": current,
        "latest_version": latest,
        "update_available": update_available,
        "message": (
            f"Yeni sürüm mevcut: {latest}" if update_available else f"Motor güncel ({current})"
        ),
    }


@app.post("/api/engine/update")
def engine_update() -> dict[str, Any]:
    old_version = yt_dlp.version.__version__
    latest = fetch_latest_ytdlp_version()

    if latest and latest == old_version:
        return {
            "updated": False,
            "current_version": old_version,
            "message": f"Zaten güncel ({old_version})",
        }

    try:
        proc = subprocess.run(
            [sys.executable, "-m", "pip", "install", "-U", "yt-dlp"],
            capture_output=True,
            text=True,
            timeout=90,
        )
        if proc.returncode != 0:
            raise HTTPException(
                status_code=500,
                detail=f"Güncelleme başarısız: {proc.stderr.strip()[:200]}",
            )
        importlib.reload(yt_dlp.version)
        new_version = yt_dlp.version.__version__
        updated = new_version != old_version
        return {
            "updated": updated,
            "old_version": old_version,
            "current_version": new_version,
            "message": (
                f"Güncellendi: {old_version} → {new_version}"
                if updated
                else f"Zaten güncel ({new_version})"
            ),
        }
    except HTTPException:
        raise
    except Exception as exc:
        raise HTTPException(status_code=500, detail=f"Güncelleme hatası: {exc}") from exc


@app.get("/api/download")
def download_media(
    background_tasks: BackgroundTasks,
    url: str = Query(..., description="Hedef medya URL'si"),
    preset: str = Query("best_mp4", description="best_mp4 veya mp3"),
) -> FileResponse:
    clean_url = validate_public_url(url)
    tmp_dir = Path(tempfile.mkdtemp(prefix="social_dl_"))
    background_tasks.add_task(shutil.rmtree, tmp_dir, True)

    out_template = str(tmp_dir / "%(title).80s.%(ext)s")
    extra_opts: dict[str, Any] = {
        "outtmpl": out_template,
        "noplaylist": True,
        "restrictfilenames": True,
    }

    if preset == "mp3":
        extra_opts["format"] = "bestaudio/best"
        extra_opts["postprocessors"] = [
            {
                "key": "FFmpegExtractAudio",
                "preferredcodec": "mp3",
                "preferredquality": "192",
            }
        ]
    else:
        extra_opts["format"] = "bestvideo[ext=mp4]+bestaudio[ext=m4a]/best[ext=mp4]/best"
        extra_opts["merge_output_format"] = "mp4"

    try:
        with yt_dlp.YoutubeDL(build_ydl_opts(extra_opts)) as ydl:
            info = ydl.extract_info(clean_url, download=True)
    except yt_dlp.utils.DownloadError as exc:
        raise HTTPException(status_code=422, detail=f"İndirme başarısız: {exc}") from exc
    except Exception as exc:
        raise HTTPException(status_code=500, detail=f"Sunucu hatası: {exc}") from exc

    files = [p for p in tmp_dir.iterdir() if p.is_file()]
    if not files:
        raise HTTPException(status_code=500, detail="Medya dosyası oluşturulamadı.")

    target_file = max(files, key=lambda p: p.stat().st_size)
    title = sanitize_filename((info or {}).get("title") or target_file.stem)
    download_name = f"{title}{target_file.suffix}"

    return FileResponse(
        path=target_file,
        filename=download_name,
        media_type="video/mp4" if target_file.suffix.lower() == ".mp4" else "application/octet-stream",
    )


if __name__ == "__main__":
    import uvicorn

    uvicorn.run("app:app", host="0.0.0.0", port=8000, reload=False)
