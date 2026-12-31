## Bootstrap (Mac / Ubuntu)

Minimal, reproducible setup for new machines. Destructive actions always ask for confirmation.

### Quick Start

- macOS (apps + system defaults included)
  ```bash
  make -C bootstrap full
  ```

- Ubuntu 22.04 (requires sudo)
  ```bash
  make -C bootstrap full
  ```

### Make Targets

```bash
# Full setup: system packages/apps (including 1Password) + CLIs (with age) + dotfiles + mise install
make -C bootstrap full

# Standard: CLIs + dotfiles + mise install
# On Linux, only the optional Tailscale install uses sudo, and age arrives with
# `mise install` after the first apply (see "Encrypted files after standard")
make -C bootstrap standard

# Minimal: dotfiles only (chezmoi apply)
make -C bootstrap minimal

# Verify managed dotfiles, mise tools, and declared bootstrap state
make -C bootstrap verify
```

On macOS, `verify` checks the full declared state. Run it after the `full` plan; the `standard` plan intentionally leaves system defaults unapplied.

### Quick Setup

Set up a user-local environment on Linux. Requires `curl`, `git`, and `make`.

```bash
DOTFILES_SOURCE="$HOME/ghq/github.com/Ynakatsuka/dotfiles" && \
  { [ -d "$DOTFILES_SOURCE" ] || git clone https://github.com/Ynakatsuka/dotfiles.git "$DOTFILES_SOURCE"; } && \
  make -C "$DOTFILES_SOURCE/bootstrap" standard
```

### Pre‑clone Setup (Fresh Machines)

If the machine does not have Git yet, use one of these minimal flows to obtain this repository first.

- macOS
  ```bash
  xcode-select --install
  git clone https://github.com/Ynakatsuka/dotfiles.git "$HOME/ghq/github.com/Ynakatsuka/dotfiles"
  cd "$HOME/ghq/github.com/Ynakatsuka/dotfiles"
  make -C bootstrap full
  ```

- Ubuntu 22.04
  ```bash
  sudo apt-get update && sudo apt-get install -y git curl
  git clone https://github.com/Ynakatsuka/dotfiles.git "$HOME/ghq/github.com/Ynakatsuka/dotfiles"
  cd "$HOME/ghq/github.com/Ynakatsuka/dotfiles"
  make -C bootstrap full
  ```

### What It Does

- macOS
  - Installs Homebrew and mise, then the Xcode Command Line Tools when they are missing
  - Installs Homebrew apps from `macos/Brewfile` (Colima + Docker CLI, Claude, ChatGPT, Slack, etc.)
  - Applies system, pointer, trackpad, and Hot Corner settings declared in `home/private_dot_config/mise/config.toml`
  - Sets up dotfiles (prezto/tpm/chezmoi), runs `mise install`, installs gh-dash, then cleanup

- Ubuntu 22.04 (full)
  - Validates OS version, installs mise and the base packages
  - Installs 1Password (amd64), Docker + CLIs, cleans up
  - Detects NVIDIA GPU and offers driver/CUDA install with confirmation

- Ubuntu (standard, no sudo)
  - Skips base packages and system-level setup
  - Installs user-local CLIs (mise, Claude Code, Antigravity CLI, etc.), sets up dotfiles (prezto, tpm, chezmoi), then runs `mise install` for uv, gh, gcloud, direnv, and the rest

### What mise manages

Every plan needs mise 2026.11.16 or later. The bootstrap offers to install mise when it is missing, stops when you decline, and asks you to update an older version.

| Declared in | Content | Applied by |
|---|---|---|
| `home/private_dot_config/mise/config.toml` | chezmoi and other tools, prezto, tpm, login shell, macOS defaults, Command Line Tools | Bootstrap. chezmoi and jq come before the first `chezmoi apply` |
| `bootstrap/linux/packages/*.toml` | Ubuntu packages and their APT sources, one file per choice | Bootstrap only, for the plan or `--with-*` options you select |

The files in `bootstrap/linux/packages/` are not deployed to `~/.config/mise`, so `mise install`, `mise run maintenance`, and `mise run update-dotfiles` never change APT packages. Those commands do not change the login shell either. To see what is missing from one set without changing anything:

```bash
(cd / && MISE_GLOBAL_CONFIG_FILE="$HOME/ghq/github.com/Ynakatsuka/dotfiles/bootstrap/linux/packages/docker.toml" \
  mise bootstrap packages status)
```

prezto is cloned to `~/.zprezto`; `ZDOTDIR` is not supported. An existing prezto or tpm checkout with local edits or another origin stays as it is.

`make -C bootstrap verify` covers the first file only: it also fails when prezto, tpm, the login shell, or the Command Line Tools differ from the declaration.

### Existing machines

**chezmoi**: the bootstrap always uses the chezmoi installed by mise. In zsh, the mise shims also come before `~/.local/bin`. On an existing machine, the next `mise run update-dotfiles` or `mise run maintenance` installs the mise version. Then remove the old one:

```bash
mise which chezmoi            # must print a path under ~/.local/share/mise/installs
rm ~/.local/bin/chezmoi       # Linux, when it came from the official installer
brew uninstall chezmoi        # macOS; a login shell finds the Homebrew one first until then
```

**APT sources**: `apt-get update` fails when two files register one repository with different keys. When Docker, Tailscale, or NVIDIA Container Toolkit is already registered, for example in `docker.list`, the bootstrap renames that file to `docker.list.disabled`, which APT ignores, and writes `mise-docker.sources`. If the installation fails before the new file exists, the old name is restored. A file that also registers other repositories stops the bootstrap; remove the duplicate entry by hand. Nothing changes until you run the bootstrap with that option again, so an existing machine can stay as it is.

After `sudo apt-get update` succeeds, the `.disabled` files and the keys only they refer to can be deleted. To go back, delete `mise-<name>.sources` and remove the `.disabled` suffix.

### Dotfiles remote

Before `chezmoi init --apply`, the dotfiles step on macOS and Ubuntu asks whether to use SSH. HTTPS is the default and works without SSH auth; on Ubuntu it is also used when there is no input. Answer `y` only when SSH auth to GitHub already works. An existing checkout keeps its current remote.

### Encrypted files after standard

On Linux, the `standard` plan applies the dotfiles before mise installs age, so the first apply skips encrypted files. Once the plan finishes, run `chezmoi apply` twice: the first run asks for the passphrase and caches the age key, and the second deploys the encrypted files.

If the key cannot be decrypted, for example because of a wrong passphrase, `chezmoi apply` stops before it deploys anything, and so does the bootstrap. Run it again to retry; after the key is cached, one more `chezmoi apply` deploys the encrypted files. To deploy the other files without the key, run `chezmoi apply --exclude=scripts`.

### Customize

- macOS apps: edit `bootstrap/macos/Brewfile`
- Ubuntu packages and APT sources: edit `bootstrap/linux/packages/`
- Other Ubuntu system setup: edit `bootstrap/linux/modules/` and `bootstrap/linux/main.sh`
- macOS defaults: edit `home/private_dot_config/mise/config.toml`

### Manual Steps

- `gh auth login`, `tailscale up`
- Re-login after adding user to Docker group
- Google Japanese IME may require macOS restart

### Support

- macOS (Homebrew-based)
- Ubuntu 22.04 LTS (full setup)
- Ubuntu (any version, user-only mode; the optional Tailscale install needs 22.04 or later)

## Troubleshooting

- If a Brew cask name changes (e.g., third-party apps), update `bootstrap/macos/Brewfile` and re-run `brew bundle`.
- Use `--dry-run` with the Linux or macOS bootstrap to preview planned actions without executing.

### 1Password on Ubuntu

The `full` plan installs the desktop app on amd64 Ubuntu. The `standard` and `minimal` plans do not install it because they run without sudo. ARM installations are not managed by this bootstrap.

To install only 1Password (without running the rest of the full setup):

```bash
bash bootstrap/linux/modules/15_1password.sh --dry-run
bash bootstrap/linux/modules/15_1password.sh
```

The orchestrator also accepts `--with-1password` alongside other system modules. After installation, update it with `sudo apt-get update && sudo apt-get install --only-upgrade 1password`.

mise registers the APT source only for the first installation. The package then writes its own `1password.sources`, so the module deletes `mise-1password.sources` to avoid a duplicate. Installation follows the [official 1Password Linux instructions](https://support.1password.com/install-linux/#debian-or-ubuntu). Open the app and sign in manually after installation.

### 1Password CLI and developer tools

`op` is managed by mise on macOS and Linux. To install it after updating the dotfiles:

```bash
chezmoi diff ~/.config/mise/config.toml
chezmoi apply ~/.config/mise/config.toml
mise install op
op --version
```

Open and unlock 1Password, then enable **Settings > Developer > Integrate with 1Password CLI**. Enable Touch ID on macOS, or **Settings > Security > Unlock using system authentication** on Linux, to authenticate through the app. Run `op whoami` to verify authentication. For multiple accounts, select one with `op signin` or pass `--account` per command.

On Linux, app integration also requires PolKit, a running authentication agent, and the CLI permissions described in the [official installation guide](https://developer.1password.com/docs/cli/get-started/). For the mise-managed binary:

```bash
sudo groupadd -f onepassword-cli
sudo chgrp onepassword-cli "$(mise which op)"
sudo chmod g+s "$(mise which op)"
```

Repeat the permission commands after mise installs a new CLI version. On headless Linux, use the CLI's manual sign-in or a scoped service account instead of desktop integration.

For development, store credentials in 1Password and copy each field's secret reference from the app. Put references in a project-local `.env.op` file, for example:

```dotenv
DATABASE_PASSWORD=op://Development/database/password
```

The vault, item, and field names above are placeholders. Use your copied reference, then inject the secret only into the process that needs it:

```bash
op run --env-file=.env.op -- npm run dev
```

For tools that require a configuration file, use `op inject -i config.yml.tpl -o config.yml` with references such as `{{ op://Development/database/password }}` in the template. The generated file contains plaintext secrets: exclude it from Git and remove it when no longer needed.

For API keys shared across projects, `with-api-key` supplies the selected key to a command from any directory:

```bash
with-api-key openai python app.py
with-api-key claude python app.py
with-api-key deepseek python app.py
with-api-key notion python sync.py
```

Save the keys as **API Credential** items named **OpenAI API**, **Gemini API**, **Claude API**, **DeepSeek API**, and **Notion API** in the **Personal** vault, using each item's **credential** field. The command sets `OPENAI_API_KEY`, `GEMINI_API_KEY`, `CLAUDE_API_KEY`, `DEEPSEEK_API_KEY`, or `NOTION_API_KEY` to the corresponding secret reference and resolves it with `op run`. The `claude` option preserves the existing `CLAUDE_API_KEY` variable name; it does not set `ANTHROPIC_API_KEY`. Use it with consumers of that variable. The command preserves any other environment variables inherited from the calling shell. It does not fetch keys when a shell starts. After verifying the commands that use each key, remove the old plaintext assignments from their original configuration and restart those shells or applications.

GitHub Git access uses HTTPS with `gh auth login` (`gh auth git-credential`) rather than 1Password SSH agent or commit signing.

See the official guides for [app integration](https://developer.1password.com/docs/cli/app-integration/) and [loading secrets into an application](https://developer.1password.com/docs/cli/secrets-environment-variables/).

### age key backup and restoration

`age-key.sh` backs up the existing `~/.config/chezmoi/key.txt` as a Document named **chezmoi age key** in the **Personal** 1Password vault. Run it from the repository checkout in a terminal authorized for 1Password CLI:

```bash
bash bootstrap/age-key.sh backup
```

It verifies that the local identity decrypts the repository's encrypted SSH configuration, saves it when no document exists, then downloads and compares the backup. A conflicting or ambiguous document fails without overwriting it.

On a new machine, install and sign in to the 1Password desktop app and enable CLI integration. From the checkout, install the required tools (including Python for exclusive key-file creation) from the managed mise configuration and restore the key before running the bootstrap or `chezmoi apply`:

```bash
mise -C home/private_dot_config/mise install op age jq python
mise -C home/private_dot_config/mise exec op age jq python -- bash "$PWD/bootstrap/age-key.sh" restore
```

The downloaded identity must decrypt this repository's encrypted SSH configuration before it is installed with mode `600`. Existing destination files and symlinks are refused, including files created while the download is in progress. An optional second argument selects another key-file path for backup or restoration. The key contents are never printed.

The repository's passphrase-protected `.age-key.age` and initial decryption script also remain available for passphrase-based setup. Daily chezmoi operations use the cached local identity.
