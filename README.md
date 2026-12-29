# arch-ppa-push

Build, GPG-sign (`debsign`), and upload Debian/Ubuntu source packages to Launchpad PPAs directly from Arch Linux using an ephemeral rootless Podman container—no Ubuntu VM, chroot, or local `debhelper`/`dput` setup required.

## Installation

### Arch User Repository (AUR)
```bash
yay -S arch-ppa-push
```

### From Source
```bash
git clone https://github.com
cd arch-ppa-push
sudo install -Dm755 arch-ppa-push /usr/bin/arch-ppa-push
```

## Prerequisites on Arch Linux

1. **Install runtime dependencies:**
   ```bash
   sudo pacman -S --needed podman gnupg tar bash
   ```
2. **Register your OpenPGP key on Launchpad:**
   - Upload your public key to `https://ubuntu.com` and verify its 40-character fingerprint under **OpenPGP keys** in your Launchpad profile (`https://launchpad.net<your-username>/+editpgpkeys`).
   - Ensure the `Maintainer:` email in `debian/control` and `debian/changelog` matches your GPG key (or pass `-k <key-id>`).

## Usage

From any project directory containing a valid `debian/` packaging folder:

```bash
# Build, sign, and upload to your Launchpad PPA
arch-ppa-push ppa:your-username/your-ppa

# Specify a custom GPG key ID, repo path, or Ubuntu container version
arch-ppa-push -k 0123456789ABCDEF -d ./my-project -u 24.04 ppa:your-username/your-ppa

# Dry-run (builds and signs .dsc / _source.changes into ./dist without uploading)
arch-ppa-push --dry-run ppa:your-username/your-ppa
```

## Uninstalling

Remove the package cleanly with `pacman` or `yay` (no residual files or system configs are left behind):
```bash
yay -Rns arch-ppa-push
```

## License

This project is licensed under the [MIT License](LICENSE).
