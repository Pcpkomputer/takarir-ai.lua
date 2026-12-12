# Takarir AI — Aegisub Automation 4 Plugin

Translate ASS dialogue lines directly inside Aegisub into natural, idiomatic Indonesian using local AI CLIs (`agy`, `claude`, `codex`, `gemini`) or the Gemini REST API fallback. Supports **macOS**, **Linux**, and **Windows**.

## Prerequisites

1. **Aegisub** (Automation 4 / Lua 5.1).
2. **At least one supported AI CLI** (or a `GEMINI_API_KEY`):

   ### `agy` (Google AI Pro)
   - **macOS / Windows:** Install `agy`, then authenticate:
     ```bash
     agy login
     ```

   ### `claude` (Claude Code)
   - **macOS / Windows:** Install via npm or the native installer:
     ```bash
     npm install -g @anthropic-ai/claude-code
     ```
     Then run `claude` once in your terminal to sign in.

   ### `codex` (OpenAI Codex CLI)
   - **macOS / Windows:** Install via npm:
     ```bash
     npm install -g @openai/codex
     ```
     Then authenticate:
     ```bash
     codex login
     ```

   ### `gemini` (Gemini CLI)
   - **macOS / Windows:** Install via npm:
     ```bash
     npm install -g @google/gemini-cli
     ```
     Then run `gemini` once in your terminal to sign in.

   ### Gemini REST API Fallback
   - Export `GEMINI_API_KEY` in your environment or paste it into the **GEMINI_API_KEY** field in the plugin dialog. Uses `gemini-2.5-flash` via `curl` (`curl.exe` on Windows).

### Cross-Platform CLI Discovery

The plugin automatically discovers `agy`, `claude`, `codex`, and `gemini` even when Aegisub is launched from Finder/Dock or the Start Menu:
- **macOS / Linux:** `which <name>`, `/opt/homebrew/bin/<name>`, `/usr/local/bin/<name>`, `~/.local/bin/<name>`, `~/.npm-global/bin/<name>`.
- **Windows:** `where <name>`, `%LOCALAPPDATA%\Programs\<name>\<name>.exe`, `%LOCALAPPDATA%\<name>\<name>.exe`, `%APPDATA%\npm\<name>.cmd`, `%USERPROFILE%\.local\bin\<name>.exe`, `%USERPROFILE%\.local\bin\<name>.cmd` (invoked via PowerShell with UTF-8 encoding).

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
   - **Provider:**
     - `Auto (agy -> claude -> codex -> gemini -> API)` (default)
     - `agy CLI`
     - `claude CLI`
     - `codex CLI`
     - `gemini CLI`
     - `Gemini REST API`
   - **Model Preset:** Pick a preset for any supported provider (`Auto (Provider Default)`, `agy: gemini-4-neon-low` (default), `agy: gemini-4-neon-medium`, `agy: gemini-4-carbon-low`, `agy: gemini-4-hydrogen-low`, `agy: claude-sonnet-5-5-low`, `claude: haiku`, `claude: sonnet`, `claude: opus`, `codex: gpt-6-luna`, `codex: gpt-6.2-sol`, `codex: gpt-6.3-astra`, `gemini: flash`, `gemini: flash-lite`, `gemini: pro`, or `Custom (use box below)`). If you leave an `agy:` preset selected while switching Provider to `claude CLI`, `codex CLI`, or `gemini CLI`, the plugin automatically omits `--model`/`-m` so that CLI uses its own default.
   - **Custom Model (optional):** Enter any custom model name to override the preset (or when `Custom (use box below)` is selected).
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
