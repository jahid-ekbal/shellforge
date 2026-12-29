<h1 align="center">ShellForge</h1>

<p align="center">
  <strong>Modular Windows Terminal, Shell, WSL2, IDE &amp; T3 Code setup suite with a WinUtil-style WPF GUI and TUI.</strong><br>
  PowerShell 7 x64 MSI · Oh My Posh · Clink + Starship · WSL Kali Zsh · VS Code &amp; Visual Studio 18 · T3 Code
</p>

<p align="center">
  <a href="https://github.com/jahid-ekbal/shellforge/releases"><img src="https://img.shields.io/github/v/release/jahid-ekbal/shellforge?color=89B4FA&style=flat-square&label=release" alt="Release"></a>
  <img src="https://img.shields.io/badge/platform-Windows%2010%20%7C%2011-1E1E2E?style=flat-square" alt="Platform">
  <img src="https://img.shields.io/badge/PowerShell-5.1%20%7C%207%2B-7AA2F7?style=flat-square" alt="PowerShell">
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-MIT-A6E3A1?style=flat-square" alt="License"></a>
  <a href="https://github.com/jahid-ekbal/shellforge/stargazers"><img src="https://img.shields.io/github/stars/jahid-ekbal/shellforge?style=flat-square&color=F9E2AF" alt="Stars"></a>
  <a href="https://github.com/jahid-ekbal/shellforge/issues"><img src="https://img.shields.io/github/issues/jahid-ekbal/shellforge?style=flat-square&color=CBA6F7" alt="Issues"></a>
  <img src="https://komarev.com/ghpvc/?username=jahid-ekbal-shellforge&style=flat-square&color=94E2D5&label=views" alt="Repo Views">
</p>

---

## Preview

### WinUtil-Style WPF GUI

<p align="center">
  <img src="assets/shellforge-gui.png" alt="ShellForge WPF GUI showing prerequisite audit, sidebar sections, action buttons, and live console output" width="880">
</p>

### 4-Pane Pro Workspace (PowerShell · CMD · WSL Kali · VS Dev)

<p align="center">
  <img src="assets/terminal-4pane.png" alt="Windows Terminal 4-pane split layout running PowerShell 7 Tokyo Night, CMD Catppuccin Mocha, WSL Kali Zsh, and Visual Studio Developer Command Prompt Gruvbox" width="880">
</p>

---

## Setup Flow

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="assets/architecture-dark.svg">
    <img src="assets/architecture-light.svg" alt="ShellForge workflow: Audit & Prerequisites flow into Engines & Fonts, branching across Windows Terminal & Shells, WSL Kali Zsh, and Dev IDEs & T3 Code, then converging at Verify & Sync" width="860">
  </picture>
</p>

> `main.ps1` runs on both **Windows PowerShell 5.1** and **PowerShell 7+**. It audits prerequisites (installing **PowerShell 7 x64 MSI** and enabling **WSL2** with reboot-resume support when needed), installs prompt engines and **JetBrainsMono Nerd Font**, configures distinct per-profile themes across Windows Terminal, WSL, IDEs, and **T3 Code**, and verifies every shell cleanly.

---

## Highlights

- **Dual Interface (`WPF GUI` + `ANSI TUI`)**: Launches a responsive dark WPF dashboard with live prerequisite status, independent module checkboxes, real-time console streaming, and UAC-on-demand elevation, plus a `-Tui` fallback for headless/SSH terminals.
- **Smart Prerequisite Bootstrapping**:
  - Resolves and silently installs the latest stable **PowerShell 7 x64 MSI** directly from GitHub Releases (with `winget` fallback).
  - Detects missing **WSL2** Windows features (`Microsoft-Windows-Subsystem-Linux` + `VirtualMachinePlatform`), activates them elevated, persists a resume flag, and prompts for restart.
  - Installs **Windows Terminal**, **Git**, **GitHub CLI (`gh`)**, **Oh My Posh**, **Starship**, **Clink**, `clink-completions`, **Terminal-Icons**, and **JetBrainsMono Nerd Font**.
- **Distinct Per-Profile Themes & Tab Colors**: Every Windows Terminal profile opens with its own color scheme, `tabColor`, and prompt theme under acrylic translucency (`opacity: 84`) and **Nirmala UI** Bangla font fallback.
- **Zero-Subprocess Framework & Language Detection**: Cached manifest readers (`package.json`, `Cargo.toml`, `pyproject.toml`) in PowerShell `Set-PoshContext`, Clink `starship.lua`, and WSL `~/.zshrc` display **Next.js**, **React**, **Tailwind CSS**, **Prisma**, **Vue**, **Svelte**, **Vite**, **Tauri**, **FastAPI**, and **Django** alongside **Bun**, **Node**, **Rust**, **Python**, **Go**, **.NET**, **Java**, and **C/CMake** versions.
- **Dynamic Live Tab Switching (`wt-theme`)**: Change any active Windows Terminal tab's palette and prompt theme on the fly (`wt-theme next`, `wt-theme random`, `wt-theme nord`, `wt-theme dracula`, `wt-theme gruvbox`, `wt-theme tokyo`, `wt-theme catppuccin`, or `wt-theme auto on`).
- **IDE & T3 Code Integration**: Configures **VS Code** (`Tokyo Night`), **VS Code Insiders** (`Catppuccin Mocha` + `catppuccin-mocha` icons), **Visual Studio 18** (minimal dark mode + 4 dev terminal profiles), **T3 Code** (`T3CODE_HOME`, background service, PowerShell completions, GitHub repos), and Git `safe.directory` defaults.

---

## Profile & Theme Matrix

| Environment | Color Scheme | Tab Accent | Prompt Engine &amp; Addons |
| :--- | :--- | :---: | :--- |
| **PowerShell 7 (`pwsh`)** | Tokyo Night | `#7AA2F7` | Oh My Posh (`syntax-linux.omp.json`) · `Terminal-Icons` · `PSReadLine` · `t3` completions |
| **Windows PowerShell 5.1** | Dracula | `#BD93F9` | Oh My Posh (`syntax-dracula.omp.json`) · `Terminal-Icons` · `PSReadLine` |
| **Command Prompt (`cmd.exe`)** | Catppuccin Mocha | `#CBA6F7` | Clink `v1.9+` (inline autosuggest, no banner) + `clink-completions` + Starship (`starship.toml`) |
| **WSL2 (`kali-linux`)** | Kali Cyber | `#50FA7B` | Zsh `5.9` + `zsh-autosuggestions` + `zsh-syntax-highlighting` + Starship + Windows GCM |
| **VS 18 Dev Command Prompt** | Gruvbox Material | `#FE8019` | Clink + Starship (`starship-vs.toml`, auto-detected via `VSINSTALLDIR`) |
| **VS 18 Dev PowerShell** | Nord | `#88C0D0` | Oh My Posh (`syntax-nord.omp.json`, auto-detected via `VSINSTALLDIR`) |
| **VS Code (Stable)** | Tokyo Night | `#7AA2F7` | `material-icon-theme` · colored terminal profiles · `JetBrainsMono NF, Nirmala UI` |
| **VS Code Insiders** | Catppuccin Mocha | `#CBA6F7` | `catppuccin-mocha` icons · minimal workbench · colored terminal profiles |
| **Visual Studio 18** | Dark Minimal | — | Compact Solution Explorer · colorized output · 4 custom terminal profiles |

---

## Quick Start

### Option 1: One-Liner Launch (PowerShell)

```powershell
irm https://raw.githubusercontent.com/jahid-ekbal/shellforge/development/main.ps1 | iex
```

### Option 2: Clone &amp; Run Locally

```powershell
git clone https://github.com/jahid-ekbal/shellforge.git
cd shellforge

# Launch WPF GUI (default)
.\main.ps1

# Launch Interactive Terminal UI (TUI)
.\main.ps1 -Tui

# Run Non-Destructive Prerequisite Audit Only
.\main.ps1 -CheckOnly
```

> **Post-Setup Logins:** For privacy and security, ShellForge never automates OAuth credentials. After setup, run `gh auth login`, `claude auth login`, or `codex login` (or click their buttons in tab **5. T3 Code & Git Auth**).

---

## Live Controls &amp; 4-Pane Workspace Shortcuts

### Switch Tab Colors &amp; Themes Anytime (`wt-theme`)

```powershell
wt-theme list       # List available themes and active mode
wt-theme next       # Cycle to the next theme + OSC tab tint
wt-theme random     # Randomize this tab's colors & prompt theme
wt-theme nord       # Apply a specific theme (tokyo | nord | dracula | gruvbox | catppuccin)
wt-theme auto on    # Auto-pick a random theme on each new PowerShell tab (PowerShell only)
```

### Windows Terminal Split Panes Cheat Sheet

| Shortcut / Action | Result |
| :--- | :--- |
| `Alt + Shift + +` | Split pane vertically (side by side) |
| `Alt + Shift + -` | Split pane horizontally (top / bottom) |
| `Alt + Shift + D` | Smart auto-split along longest axis |
| `Shift + Click` in `+` menu | Open a **different profile** directly as a split pane |
| `Alt + Arrow Keys` | Move focus between panes |
| `Alt + Shift + Arrow Keys` | Resize active pane |
| `Ctrl + Shift + P` → `Toggle pane zoom` | Temporarily zoom active pane full-window |
| `Ctrl + Shift + P` → `Toggle broadcast input` | Type into all panes in the tab simultaneously |

---

## Collaboration &amp; Contributing

Contributions, theme presets, IDE adapters, and bug fixes are welcome.

1. Read [AGENTS.md](AGENTS.md) for strict **PowerShell 5.1 + 7** compatibility rules (`Invoke-NativeQuiet`, `StrictMode`, STA runspaces, JSONC preservation).
2. Fork the repository and create a short hyphenated branch from `development`:
   ```bash
   git checkout -b fix-wsl-detection
   ```
3. Run the full verification checklist in [AGENTS.md](AGENTS.md) (`Parser::ParseFile`, `pwsh -CheckOnly`, `powershell -CheckOnly`, SVG XML checks, and prompt render tests).
4. Open a pull request against `development` with a clear summary of changes and test output.

---

## Contributors &amp; Star History

<p align="center">
  <a href="https://github.com/jahid-ekbal/shellforge/graphs/contributors">
    <img src="https://contrib.rocks/image?repo=jahid-ekbal/shellforge" alt="Contributors">
  </a>
</p>

<p align="center">
  <a href="https://star-history.com/#jahid-ekbal/shellforge&Date">
    <picture>
      <source media="(prefers-color-scheme: dark)" srcset="https://api.star-history.com/svg?repos=jahid-ekbal/shellforge&type=Date&theme=dark">
      <img src="https://api.star-history.com/svg?repos=jahid-ekbal/shellforge&type=Date" alt="Star History Chart" width="680">
    </picture>
  </a>
</p>

---

## License

Licensed under the [MIT License](LICENSE). Copyright © 2026 Jahid Ekbal Mallick.
