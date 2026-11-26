#!/usr/bin/env python3
"""Visual Guide backend: screenshot the configured monitor, ask NVIDIA NIM, emit boxes."""

import base64
import json
import logging
import os
import re
import subprocess
import sys
import urllib.error
import urllib.request

logging.basicConfig(
    level=logging.DEBUG,
    format="%(asctime)s [VisualGuide] %(levelname)s: %(message)s",
)
log = logging.getLogger("visualGuide")

# Local-only config (gitignored) holds the API key and the chosen monitor.
# Env vars are supported too, which is handy for the installer / CI.
try:
    import local_config as _local
except ImportError:
    _local = None

API_KEY = getattr(_local, "API_KEY", "") or os.environ.get("NVIDIA_API_KEY", "")
MONITOR = getattr(_local, "MONITOR", "") or os.environ.get("VISUAL_GUIDE_MONITOR", "")
MODEL = getattr(_local, "MODEL", "nvidia/nemotron-3.5-super-vl-120b-a12b")
URL = "https://integrate.api.nvidia.com/v1/chat/completions"
TMP_IMG = "/tmp/dms_visual_guide.jpg"


def shrink_image(path: str, max_width: int = 1280):
    """Downscale in place if needed. ImageMagick first, Pillow fallback."""
    try:
        subprocess.run(
            ["magick", path, "-resize", f"{max_width}x>", "-quality", "85", path],
            check=True,
            stdout=subprocess.DEVNULL,
            stderr=subprocess.DEVNULL,
        )
        return
    except Exception:
        pass

    try:
        from PIL import Image
        with Image.open(path) as img:
            if img.width > max_width:
                ratio = max_width / img.width
                img = img.resize((max_width, int(img.height * ratio)), Image.Resampling.LANCZOS)
            img.convert("RGB").save(path, "JPEG", quality=85, optimize=True)
    except Exception:
        pass


def list_outputs():
    """Return {name: (x, y, width, height)} across the common Wayland compositors."""
    outputs = {}

    # niri
    try:
        raw = subprocess.check_output(
            ["niri", "msg", "--json", "outputs"], text=True, stderr=subprocess.DEVNULL
        )
        for name, info in json.loads(raw).items():
            logical = info.get("logical") or {}
            outputs[name] = (
                int(logical.get("x", 0)), int(logical.get("y", 0)),
                int(logical.get("width", 0)), int(logical.get("height", 0)),
            )
        if outputs:
            return outputs
    except Exception:
        pass

    # wlroots generic (wlr-randr)
    try:
        raw = subprocess.check_output(
            ["wlr-randr", "--json"], text=True, stderr=subprocess.DEVNULL
        )
        for item in json.loads(raw):
            name = item.get("name")
            if not name:
                continue
            modes = item.get("modes") or []
            mode = next((m for m in modes if m.get("current")), modes[0] if modes else {})
            outputs[name] = (
                int(item.get("x", 0)), int(item.get("y", 0)),
                int(mode.get("width", 0)), int(mode.get("height", 0)),
            )
        if outputs:
            return outputs
    except Exception:
        pass

    # Hyprland
    try:
        raw = subprocess.check_output(
            ["hyprctl", "monitors", "-j"], text=True, stderr=subprocess.DEVNULL
        )
        for item in json.loads(raw):
            name = item.get("name")
            if name:
                outputs[name] = (
                    int(item.get("x", 0)), int(item.get("y", 0)),
                    int(item.get("width", 0)), int(item.get("height", 0)),
                )
        if outputs:
            return outputs
    except Exception:
        pass

    # X11 fallback
    try:
        raw = subprocess.check_output(["xrandr", "--query"], text=True, stderr=subprocess.DEVNULL)
        for line in raw.splitlines():
            m = re.match(r"^(\S+)\s+connected(?:\s+primary)?\s+(\d+)x(\d+)[+](\d+)[+](\d+)", line)
            if m:
                outputs[m.group(1)] = (
                    int(m.group(4)), int(m.group(5)), int(m.group(2)), int(m.group(3))
                )
        if outputs:
            return outputs
    except Exception:
        pass

    return outputs


def get_output_geometry(name: str):
    return list_outputs().get(name)


def capture_screen():
    """Always capture the whole configured monitor (no region/area mode)."""
    outputs = list_outputs()
    monitor = MONITOR

    if monitor and monitor not in outputs:
        log.warning("Configured monitor %s not found, auto-detecting", monitor)
        monitor = ""
    if not monitor:
        external = [n for n in outputs if not re.match(r"^(eDP|LVDS)", n, re.I)]
        monitor = external[0] if external else (next(iter(outputs)) if outputs else "")

    if monitor:
        _, _, width, height = outputs.get(monitor, (0, 0, 0, 0))
        try:
            log.debug("Capturing monitor %s (%dx%d)", monitor, width, height)
            subprocess.run(
                ["grim", "-t", "jpeg", "-q", "85", "-o", monitor, TMP_IMG], check=True
            )
            shrink_image(TMP_IMG, max_width=width or 2048)
            # The overlay is bound to this screen, so coordinates are screen-relative.
            return {
                "is_region": True,
                "ox": 0, "oy": 0,
                "ow": width or 1920, "oh": height or 1080,
                "monitor": monitor,
            }
        except Exception as e:
            log.warning("Monitor capture failed (%s), falling back to full desktop", e)

    subprocess.run(["grim", "-t", "jpeg", "-q", "85", TMP_IMG], check=True)
    shrink_image(TMP_IMG, max_width=2048)
    return {"is_region": False, "ox": 0, "oy": 0, "ow": 0, "oh": 0, "monitor": ""}


def ask_nim(prompt: str, img_path: str):
    if not API_KEY:
        raise RuntimeError(
            "No NVIDIA API key configured. Set API_KEY in local_config.py "
            "or export NVIDIA_API_KEY."
        )

    with open(img_path, "rb") as f:
        image_bytes = f.read()
    b64 = base64.b64encode(image_bytes).decode("utf-8")

    # Debug copies of exactly what was sent / received.
    with open("/tmp/visual_guide_sent.jpg", "wb") as dbg_img:
        dbg_img.write(image_bytes)

    system_prompt = (
        "You are a UI visual guidance assistant for a Linux desktop (Wayland / niri).\n"
        "The image is a real screenshot of a Linux desktop, NOT Windows or macOS. "
        "Do NOT assume a Windows taskbar, Start menu, or title bars at the bottom. "
        "Only describe UI elements you can actually see in the image.\n"
        "Locate the exact UI elements the user needs to click or interact with.\n"
        "Return ONLY valid JSON with normalized 0-1000 coordinates (ymin, xmin, ymax, xmax) "
        "and short action labels:\n"
        '{"boxes": [{"label": "Click Save", "ymin": 90, "xmin": 115, '
        '"ymax": 125, "xmax": 160}], "summary": "Short 1-sentence tip."}'
    )

    payload = {
        "model": MODEL,
        "stream": False,
        "chat_template_kwargs": {"enable_thinking": False},
        "messages": [
            {"role": "system", "content": system_prompt},
            {
                "role": "user",
                "content": [
                    {"type": "text", "text": prompt},
                    {"type": "image_url", "image_url": {"url": f"data:image/jpeg;base64,{b64}"}},
                ],
            },
        ],
        "max_tokens": 1024,
        "temperature": 0.1,
    }

    log.debug("POST %s", URL)
    log.debug("image: %d bytes base64", len(image_bytes))
    log.debug("model=%s monitor=%s", MODEL, MONITOR)

    req = urllib.request.Request(
        URL,
        data=json.dumps(payload).encode("utf-8"),
        headers={
            "Authorization": f"Bearer {API_KEY}",
            "Content-Type": "application/json",
            "Accept": "application/json",
            "User-Agent": "DMS-VisualGuide/1.0",
        },
        method="POST",
    )

    try:
        with urllib.request.urlopen(req, timeout=45) as resp:
            raw_text = resp.read().decode("utf-8", errors="replace")
            log.debug("HTTP %d %s", resp.status, resp.reason)
    except urllib.error.HTTPError as e:
        raw_text = e.read().decode("utf-8", errors="replace")
        log.error("HTTP %d %s: %s", e.code, e.reason, raw_text[:500])
        raise

    with open("/tmp/nim_debug.txt", "w") as dbg:
        dbg.write(raw_text)

    data = json.loads(raw_text)
    msg = data["choices"][0]["message"]
    content = msg.get("content") or msg.get("reasoning_content") or ""

    # Strip <think>...</think> reasoning, then find the last valid JSON object.
    clean = re.sub(r"<think>.*?</think>", "", content, flags=re.DOTALL).strip()
    decoder = json.JSONDecoder()
    for i in range(len(clean) - 1, -1, -1):
        if clean[i] == "{":
            try:
                obj, _ = decoder.raw_decode(clean[i:])
                if isinstance(obj, dict) and ("boxes" in obj or "summary" in obj):
                    return obj
            except json.JSONDecodeError:
                continue

    return {"boxes": [], "summary": clean[:180] or "No JSON returned (check /tmp/nim_debug.txt)"}


def main():
    prompt = sys.argv[1] if len(sys.argv) > 1 else "Where should I click?"
    geo = {"is_region": False, "ox": 0, "oy": 0, "ow": 0, "oh": 0, "monitor": ""}
    try:
        geo = capture_screen()
        result = ask_nim(prompt, TMP_IMG)
        result["geo"] = geo
    except urllib.error.HTTPError as e:
        body = e.read().decode("utf-8", errors="ignore")
        result = {"boxes": [], "summary": f"HTTP {e.code}: {body[:140]}", "geo": geo}
    except Exception as e:
        result = {"boxes": [], "summary": f"Error: {e}", "geo": geo}

    print(json.dumps(result))


if __name__ == "__main__":
    main()
