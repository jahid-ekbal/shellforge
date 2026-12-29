# Repository Rules & Engineering Guide (`AGENTS.md`)

This document defines the architecture, invariants, compatibility rules, and mandatory verification checks for **ShellForge** (`main.ps1`). Any contributor or AI coding agent modifying this repository must follow these rules strictly.

---

## 1. Repository Layout

| Path | Purpose |
| :--- | :--- |
| `main.ps1` | Single-file, self-contained setup utility (WPF GUI, ANSI TUI, `-CheckOnly` audit, embedded prompt themes, and IDE/WSL/T3 configurators) |
| `assets/architecture-dark.svg` | GitHub Dark Mode animated workflow diagram (`860x268`) |
| `assets/architecture-light.svg` | GitHub Light Mode animated workflow diagram (`860x268`) |
| `assets/shellforge-gui.png` | Captured WPF GUI screenshot for `README.md` |
| `assets/terminal-4pane.png` | Captured 4-pane Windows Terminal screenshot for `README.md` |
| `README.md` | User-facing documentation, screenshots, architecture, usage, collaboration, and star history |
| `AGENTS.md` | Agent/contributor rules and pre-commit verification checklist |
| `LICENSE` | MIT License |

---

## 2. PowerShell 5.1 & PowerShell 7+ Dual-Compatibility Rules

`main.ps1` is designed to bootstrap fresh Windows 10/11 machines where only **Windows PowerShell 5.1 (`powershell.exe`)** exists, as well as run seamlessly on **PowerShell 7+ (`pwsh.exe`)**.

1. **Strict Mode & Error Handling:**
   - `Set-StrictMode -Version Latest` and `$ErrorActionPreference = 'Stop'` remain enabled at top level.
   - **Never** use PowerShell 7-only syntax: no `??`, `??=`, `&&`, `||`, ternary `? :`, `ConvertFrom-Json -AsHashtable`, or `ForEach-Object -Parallel`.
   - Always check optional JSON properties with `$obj.PSObject.Properties['key']` before reading them under StrictMode.
2. **External Native Executables (`Invoke-NativeQuiet`):**
   - In Windows PowerShell 5.1, `$ErrorActionPreference = 'Stop'` turns any native binary `stderr` line captured with `2>&1` into a terminating `NativeCommandError`.
   - **Always** run native CLI checks/installers (`gh`, `wsl`, `git`, `winget`, `clink`, `oh-my-posh`, `starship`, `t3`, `code`) through `Invoke-NativeQuiet` (or temporarily set `$ErrorActionPreference = 'Continue'` inside a `try/finally` block).
3. **One-Liner Execution (`irm ... | iex`):**
   - Inside `Invoke-Expression`, `$PSCommandPath` is empty.
   - **Always** resolve the script path via `Get-EffectiveScriptPath` before relaunching for `-Sta` or dot-sourcing inside background `[powershell]::Create()` runspaces.

---

## 3. WPF GUI, Threading & TUI Parity Rules

1. **STA Apartment Requirement:**
   - WPF requires Single-Threaded Apartment (`STA`). `Start-WpfGui` checks `[System.Threading.Thread]::CurrentThread.ApartmentState` and relaunches `-Sta` via `Get-EffectiveScriptPath` when needed.
2. **Non-Blocking Startup & Background Runspaces:**
   - Initial prerequisite scanning runs in `Add_ContentRendered` so the WPF window displays immediately.
   - Background work runs via `[powershell]::Create()` streaming log lines to `[System.Collections.Concurrent.ConcurrentQueue[string]]` polled by a `DispatcherTimer`.
   - **Never** reference `$using:` inside `[powershell]::Create()` scriptblocks (`$using:` is invalid outside `Start-Job` / `ForEach-Object -Parallel`). Pass parameters explicitly via `$ps.AddArgument(...)`.
3. **XAML Safety:**
   - Escape XML entities (`&amp;`, `&lt;`, `&gt;`) inside XAML strings.
   - Every checkbox in the GUI must independently control its matching installer parameter (no coarse OR-merging that ignores individual checkboxes).
4. **TUI Fallback Parity:**
   - Keep `Start-TuiMenu` aligned with every capability exposed in the WPF GUI so headless/SSH sessions and `-Tui` runs stay feature-complete.

---

## 4. Non-Destructive & Cross-Shell Config Rules

1. **JSON / JSONC Preservation:**
   - Always strip comments and trailing commas with `Invoke-StripJsonComments` before parsing VS Code, VS Code Insiders, and Visual Studio 18 settings.
   - Merge `workbench.colorCustomizations` and Windows Terminal `schemes` rather than discarding unrelated user-defined themes or profiles.
2. **Safe PowerShell Profile Startup (`init.ps1`):**
   - Guard `Set-PSReadLineOption -PredictionSource` and `-PredictionViewStyle` with `$psrlVersion -ge [version]'2.2.0' -and -not [Console]::IsOutputRedirected -and $Host.Name -eq 'ConsoleHost'`. Otherwise PS 5.1 (`PSReadLine 2.0.0`) and headless/redirected runners will throw startup errors.
   - Keep zero-subprocess manifest caching (`package.json`, `Cargo.toml`, `pyproject.toml`) in `Set-PoshContext`, Clink `starship.lua`, and WSL `~/.zshrc`.
3. **WSL Script Line Endings:**
   - Always normalize CRLF to LF (`-replace "\`r\`n", "\`n"`) before piping shell scripts into `wsl.exe ... bash -s`.
4. **Security & Secrets Hygiene:**
   - Never hardcode or commit API keys, GitHub tokens, Clerk tokens, `.env` files, or personal credential artifacts.
   - Never bypass UAC or interactive OAuth flows (`gh auth login`, `claude auth login`, `codex login`).

---

## 5. Diagrams & Assets Rules

- Keep `assets/architecture-dark.svg` and `assets/architecture-light.svg` valid XML with matching dimensions (`860x268`), `prefers-reduced-motion: reduce` support, and stages matching `main.ps1`.
- Whenever changing WPF UI controls or prompt layouts, update `assets/shellforge-gui.png` and `assets/terminal-4pane.png`, and visually inspect both images to ensure zero clipping or stray background windows.

---

## 6. Mandatory Pre-Commit Verification Checklist

Run **every** check below after editing `main.ps1`, `assets/*`, or documentation, and verify all exit cleanly with zero errors before committing:

```powershell
# 1. PowerShell AST syntax check (must report 0 errors)
$t = $null; $e = $null
[void][System.Management.Automation.Language.Parser]::ParseFile("$PWD\main.ps1", [ref]$t, [ref]$e)
if ($e.Count -ne 0) { $e | Format-List; throw "Syntax errors detected" }

# 2. Dual-runtime CheckOnly audit (both PS 7 and PS 5.1 must pass without NativeCommandError)
pwsh -NoProfile -ExecutionPolicy Bypass -File .\main.ps1 -CheckOnly
powershell -NoProfile -ExecutionPolicy Bypass -File .\main.ps1 -CheckOnly

# 3. Validate SVG XML well-formedness
foreach ($svg in @('assets\architecture-dark.svg', 'assets\architecture-light.svg')) {
    [void][xml](Get-Content $svg -Raw)
}

# 4. Validate Oh My Posh generator & Starship prompt rendering
pwsh -NoProfile -Command ". .\main.ps1 -Mode Check | Out-Null; `$j = Get-OmpThemeJson -Theme tokyo; `$tmp = [IO.Path]::GetTempFileName() + '.omp.json'; [IO.File]::WriteAllText(`$tmp, `$j, [System.Text.UTF8Encoding]::new(`$false)); oh-my-posh print primary --shell=pwsh --config `$tmp; Remove-Item `$tmp -Force"
$env:TERM = 'xterm-256color'
foreach ($f in @('starship.toml','starship-vs.toml','starship-dracula.toml','starship-nord.toml')) {
    $env:STARSHIP_CONFIG = Join-Path $env:USERPROFILE ".config\$f"
    starship prompt --status=0
}
Remove-Item Env:STARSHIP_CONFIG -ErrorAction SilentlyContinue

# 5. Verify WPF GUI starts cleanly under both PS 7 (-Sta) and PS 5.1
# (Launch briefly, verify MainWindowHandle != 0 and HasExited == False, then close)

# 6. Check git status & diff cleanliness
git status -sb
```
