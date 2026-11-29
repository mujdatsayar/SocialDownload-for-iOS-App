import ipaddress
import json
import os
import re
import shutil
import socket
import subprocess
import sys
import urllib.request
from pathlib import Path
from typing import Any
from urllib.parse import urlparse

import webview
import yt_dlp

try:
    import imageio_ffmpeg
except Exception:
    imageio_ffmpeg = None


def resource_path(rel_path: str) -> Path:
    base = Path(getattr(sys, "_MEIPASS", Path(__file__).resolve().parent))
    return base / rel_path


def get_ffmpeg_location() -> str | None:
    system_ffmpeg = shutil.which("ffmpeg")
    if system_ffmpeg:
        return system_ffmpeg
    if imageio_ffmpeg is not None:
        try:
            return imageio_ffmpeg.get_ffmpeg_exe()
        except Exception:
            return None
    return None


def validate_public_url(raw_url: str) -> str:
    url = raw_url.strip()
    parsed = urlparse(url)
    if parsed.scheme not in {"http", "https"} or not parsed.netloc:
        raise ValueError("Geçerli bir http/https bağlantısı girin.")

    hostname = (parsed.hostname or "").lower()
    if not hostname or hostname in {"localhost", "127.0.0.1", "0.0.0.0", "::1"}:
        raise ValueError("Yerel ağ adresleri desteklenmiyor.")

    try:
        ip = ipaddress.ip_address(hostname)
        if ip.is_private or ip.is_loopback or ip.is_link_local or ip.is_reserved:
            raise ValueError("Özel IP adresleri desteklenmiyor.")
    except ValueError:
        try:
            resolved = socket.gethostbyname(hostname)
            ip = ipaddress.ip_address(resolved)
            if ip.is_private or ip.is_loopback or ip.is_link_local or ip.is_reserved:
                raise ValueError("Özel ağ adresleri desteklenmiyor.")
        except socket.gaierror:
            pass
    return url


def sanitize_filename(name: str) -> str:
    cleaned = re.sub(r'[\\/*?:"<>|]+', "_", name).strip()
    return (cleaned[:90] or "media").strip(".")


class DesktopAPI:
    def __init__(self) -> None:
        self.downloads_dir = Path.home() / "Downloads"
        self.downloads_dir.mkdir(parents=True, exist_ok=True)
        self.last_saved_path: Path | None = None

    def get_engine_info(self) -> dict[str, Any]:
        return {
            "version": yt_dlp.version.__version__,
            "ffmpeg": get_ffmpeg_location() is not None,
        }

    def check_engine_update(self) -> dict[str, Any]:
        current = yt_dlp.version.__version__
        try:
            req = urllib.request.Request(
                "https://pypi.org/pypi/yt-dlp/json",
                headers={"User-Agent": "SocialDownload-Desktop/1.0"},
            )
            with urllib.request.urlopen(req, timeout=8) as resp:
                data = json.loads(resp.read().decode("utf-8"))
                latest = data.get("info", {}).get("version")
        except Exception as exc:
            return {"ok": False, "message": f"Kontrol edilemedi: {exc}"}

        if latest and latest != current:
            return {
                "ok": True,
                "update_available": True,
                "message": f"Yeni sürüm var: {latest} (Mevcut: {current})",
            }
        return {
            "ok": True,
            "update_available": False,
            "message": f"Motor güncel ({current})",
        }

    def analyze(self, raw_url: str) -> dict[str, Any]:
        try:
            url = validate_public_url(raw_url)
            opts = {
                "quiet": True,
                "no_warnings": True,
                "nocheckcertificate": True,
                "noplaylist": True,
                "socket_timeout": 20,
            }
            with yt_dlp.YoutubeDL(opts) as ydl:
                info = ydl.extract_info(url, download=False)

            if not info:
                return {"ok": False, "error": "Medya bilgisi alınamadı."}

            entries = info.get("entries")
            primary = entries[0] if isinstance(entries, list) and entries else info

            heights: list[int] = []
            seen: set[int] = set()
            for fmt in reversed(primary.get("formats") or []):
                h = fmt.get("height")
                vcodec = fmt.get("vcodec")
                if h and vcodec and vcodec != "none" and h in {2160, 1440, 1080, 720, 480, 360} and h not in seen:
                    seen.add(h)
                    heights.append(h)

            return {
                "ok": True,
                "title": primary.get("title") or info.get("title") or "Medya",
                "uploader": primary.get("uploader") or primary.get("channel") or "Bilinmiyor",
                "platform": primary.get("extractor_key") or info.get("extractor_key") or "Web",
                "duration": primary.get("duration"),
                "thumbnail": primary.get("thumbnail") or info.get("thumbnail") or "",
                "webpage_url": primary.get("webpage_url") or url,
                "heights": sorted(heights, reverse=True),
            }
        except Exception as exc:
            return {"ok": False, "error": str(exc)}

    def download(self, raw_url: str, preset: str = "best_mp4") -> dict[str, Any]:
        try:
            url = validate_public_url(raw_url)
            ffmpeg_path = get_ffmpeg_location()

            opts: dict[str, Any] = {
                "quiet": True,
                "no_warnings": True,
                "nocheckcertificate": True,
                "noplaylist": True,
                "restrictfilenames": True,
                "outtmpl": str(self.downloads_dir / "%(title).80s.%(ext)s"),
            }
            if ffmpeg_path:
                opts["ffmpeg_location"] = ffmpeg_path

            if preset == "mp3":
                opts["format"] = "bestaudio/best"
                opts["postprocessors"] = [
                    {
                        "key": "FFmpegExtractAudio",
                        "preferredcodec": "mp3",
                        "preferredquality": "192",
                    }
                ]
            elif preset.startswith("height_") and preset.removeprefix("height_").isdigit():
                h = int(preset.removeprefix("height_"))
                opts["format"] = f"bestvideo[height<={h}]+bestaudio/best[height<={h}]/best"
                opts["merge_output_format"] = "mp4"
            else:
                opts["format"] = "bestvideo+bestaudio/best"
                opts["merge_output_format"] = "mp4"

            with yt_dlp.YoutubeDL(opts) as ydl:
                info = ydl.extract_info(url, download=True)
                prepared = Path(ydl.prepare_filename(info))
                if preset == "mp3":
                    saved = prepared.with_suffix(".mp3")
                elif prepared.with_suffix(".mp4").exists():
                    saved = prepared.with_suffix(".mp4")
                else:
                    saved = prepared

            self.last_saved_path = saved if saved.exists() else self.downloads_dir
            return {
                "ok": True,
                "filename": self.last_saved_path.name,
                "path": str(self.last_saved_path),
            }
        except Exception as exc:
            return {"ok": False, "error": str(exc)}

    def open_downloads(self) -> None:
        target = self.last_saved_path if (self.last_saved_path and self.last_saved_path.exists()) else self.downloads_dir
        if sys.platform == "win32":
            if target.is_file():
                subprocess.Popen(["explorer", "/select,", str(target)])
            else:
                os.startfile(str(target))
        elif sys.platform == "darwin":
            if target.is_file():
                subprocess.Popen(["open", "-R", str(target)])
            else:
                subprocess.Popen(["open", str(target)])


def main() -> None:
    api = DesktopAPI()
    html_file = resource_path("ui.html")
    webview.create_window(
        title="SocialDownload",
        url=html_file.as_uri(),
        js_api=api,
        width=820,
        height=680,
        min_size=(540, 520),
        background_color="#0b0d12",
    )
    webview.start(debug=False)


if __name__ == "__main__":
    main()
