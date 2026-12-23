# serena-termux

Fast, zero-compile installation of [oraios/serena](https://github.com/oraios/serena) on **Termux (Android `aarch64`)** using prebuilt wheels compiled in GitHub Actions (`termux/termux-docker` under QEMU).

## Why this exists

Installing Serena directly via `uv tool install` or `pip install` on Termux hits several Android-specific blockers:
1. PyPI does not publish `android_24_arm64_v8a` binary wheels for native dependencies (`tiktoken`, `regex`, `pydantic-core`, `jiter`, `pyyaml`, `cryptography`).
2. Serena pins `psutil==7.0.0` (which rejects `sys.platform == 'android'`) and `cryptography==50.0.0`, preventing reuse of Termux's Android-patched `python-psutil` and `python-cryptography` packages.
3. Isolated PEP 517 builds recompile `maturin` from Rust source on the phone, taking 20–40+ minutes and risking OOM kills.
4. `~/.local/bin` is not on Termux's default `PATH`, so clients like OpenCode, Antigravity, or Claude Code fail to find `serena` unless linked into `$PREFIX/bin`.

This repository solves all four by building Android API-24 `aarch64` wheels in GitHub Actions and installing them in seconds with Termux's packaged system libraries.

## Quick Install (Termux)

```bash
curl -fsSL https://raw.githubusercontent.com/dzshowrav/serena-termux/main/install.sh | bash
```

Configure OpenCode MCP automatically while installing:

```bash
curl -fsSL https://raw.githubusercontent.com/dzshowrav/serena-termux/main/install.sh | bash -s -- --opencode --print-mcp
```

Then initialize Serena:

```bash
serena init
```

## Client Integration

- **Global binaries**: linked to `$PREFIX/bin/serena`, `$PREFIX/bin/serena-agent`, and `$PREFIX/bin/serena-hooks` (plus `~/.local/bin/`).
- **Antigravity / MCP clients**:
  ```json
  {
    "command": "/data/data/com.termux/files/usr/bin/serena",
    "args": ["start-mcp-server"]
  }
  ```
- **OpenCode** (`~/.config/opencode/opencode.json`):
  ```json
  {
    "mcp": {
      "serena": {
        "type": "local",
        "command": ["/data/data/com.termux/files/usr/bin/serena", "start-mcp-server"],
        "enabled": true
      }
    }
  }
  ```

## Rebuilding Wheels via GitHub Actions

Whenever `oraios/serena` updates or Termux bumps its Python minor version:

```bash
gh workflow run build-serena-wheels.yml -R dzshowrav/serena-termux -f serena_ref=main
```

All Rust/C compilation happens inside `termux/termux-docker:latest` (`linux/arm64`) on GitHub Actions runners — zero heavy compilation on your Android device.
