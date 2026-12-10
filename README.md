# Takarir AI — Aegisub Automation 4 Plugin

Translate ASS dialogue lines directly inside Aegisub into natural, idiomatic Indonesian using the local `agy` CLI (with optional Gemini REST API fallback). Supports **macOS**, **Linux**, and **Windows**.

## Prerequisites

1. **Aegisub** (Automation 4 / Lua 5.1).
2. **`agy` CLI** installed and authenticated:
   ```bash
   agy login
   ```
   The plugin automatically discovers `agy` across platforms:
   - **macOS / Linux:** checks `which agy`, `/opt/homebrew/bin/agy`, `/usr/local/bin/agy`, and `~/.local/bin/agy` (works even when Aegisub is launched from Finder or the Dock).
   - **Windows:** checks `where agy`, `%LOCALAPPDATA%\Programs\agy\agy.exe`, `%LOCALAPPDATA%\agy\agy.exe`, `%APPDATA%\npm\agy.cmd`, `%USERPROFILE%\.local\bin\agy.exe`, and `%USERPROFILE%\.local\bin\agy.cmd` (invoked via PowerShell with UTF-8 encoding).
3. **Optional fallback:** A `GEMINI_API_KEY` (either exported in your environment or entered in the plugin dialog). If `agy` is unavailable or fails and an API key is provided, the plugin falls back to Gemini `gemini-2.5-flash` via `curl` (`curl.exe` on Windows).

## Installation

### macOS

Copy `takarir-ai.lua` into Aegisub's `autoload` directory:

```bash
mkdir -p ~/Library/Application\ Support/Aegisub/automation/autoload/
cp takarir-ai.lua ~/Library/Application\ Support/Aegisub/automation/autoload/
```

Or create a symlink so updates are picked up automatically:

```bash
mkdir -p ~/Library/Application\ Support/Aegisub/automation/autoload/
ln -sf "$(pwd)/takarir-ai.lua" ~/Library/Application\ Support/Aegisub/automation/autoload/takarir-ai.lua
```

### Windows

Copy `takarir-ai.lua` into Aegisub's `autoload` directory:

```powershell
New-Item -ItemType Directory -Force -Path "$env:APPDATA\Aegisub\automation\autoload" | Out-Null
Copy-Item .\takarir-ai.lua "$env:APPDATA\Aegisub\automation\autoload\takarir-ai.lua"
```

### Linux

Copy `takarir-ai.lua` to `~/.aegisub/automation/autoload/`.

After installing, restart Aegisub (or click **Automation → Automation... → Rescan Autoload Dir**).

## Usage

1. Open an `.ass` subtitle file in Aegisub.
2. (Optional) Select specific lines in the grid if you only want to translate a subset.
3. Go to **Automation → Takarir AI: Translate to Indonesian**.
4. Configure the options in the dialog:
   - **Scope:** Choose between *All eligible lines* or *Selected lines only* (defaults to *Selected lines only* when more than 1 line is selected).
   - **Model (agy):** `gemini-4-neon-low` (default), `gemini-4-neon-medium`, `gemini-4-carbon-low`, or `gemini-4-hydrogen-low`.
   - **Batch size:** Number of lines per request (`20`–`80`, default `70`).
   - **GEMINI_API_KEY:** Pre-filled from `GEMINI_API_KEY` env var if set; optional fallback.
   - **Styles to translate:** Non-dialogue styles (`Signs`, `Sign`, `Romaji`, `Kanji`, `OP`, `ED`) are unchecked by default.
5. Click **Translate**. Progress is shown per batch and can be cancelled at any time.
6. Translated text is written back directly to the Aegisub grid with a single Undo point (`Cmd+Z` / `Ctrl+Z` / `Edit → Undo` reverts the entire translation).

## Features

- Zero external Lua dependencies (includes a pure-Lua 5.1 JSON encoder/decoder).
- Skips commented lines and ASS drawing lines (`{\p1}`).
- Preserves speaker context (`actor`), ASS override tags (`{\i1}`, `{\pos(...)}`, `{\an8}`, etc.), inline `{comments}`, and `\N` line breaks.
- Validates exact JSON array length and `id` alignment for every batch, retrying up to 2 times (3 attempts total) on transient errors.
