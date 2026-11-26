# DMS Visual Guide

A DMS widget that screenshots your chosen monitor, asks an NVIDIA NIM vision model where to click, and draws animated highlight boxes on a click-through overlay.

## Install (one line)

```bash
curl -fsSL https://raw.githubusercontent.com/Frqme21/dms-visual-guide/main/install.sh | bash
```

The installer will:

1. Clone the repo to `~/.local/share/dms-visual-guide`
2. Detect your connected monitors and let you pick one
3. Ask for your NVIDIA API key and write a gitignored `local_config.py`
4. Symlink the repo into `~/.config/dms/plugins/visualGuide`

Then reload DMS/Quickshell.

### Non-interactive

```bash
MONITOR=HDMI-A-1 NVIDIA_API_KEY=nvapi-YOUR_KEY_HERE \
  curl -fsSL https://raw.githubusercontent.com/Frqme21/dms-visual-guide/main/install.sh | bash
```

## Usage

Click **Guide** in the bar, type what you want to find (e.g. "where is the save button"), and press Enter or **Ask**. The text box clears every time the popup opens.

The widget always captures the full selected monitor — there is no area/region mode.

## Config

`local_config.py` is local only and gitignored:

```python
API_KEY = "nvapi-YOUR_KEY_HERE" # never commit this
MONITOR = "HDMI-A-1"           # from the installer
# MODEL = "nvidia/nemotron-3.5-super-vl-120b-a12b"
```

You can also use environment variables `NVIDIA_API_KEY` and `VISUAL_GUIDE_MONITOR` instead.

## Requirements

- DMS with Quickshell
- `grim` (Wayland screenshot)
- `python3`, `curl`, `git`
- Optional: ImageMagick `magick` or Pillow for downscaling large monitors
- An NVIDIA NIM API key with access to `nvidia/nemotron-3.5-super-vl-120b-a12b`

Supported monitor detection: niri, wlr-randr, Hyprland, xrandr.

## Debug files

- `/tmp/dms_visual_guide.jpg` — last screenshot
- `/tmp/visual_guide_sent.jpg` — exact image sent to the model
- `/tmp/nim_debug.txt` — raw API response
