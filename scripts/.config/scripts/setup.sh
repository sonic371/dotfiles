#!/usr/bin/env bash
# Bootstrap a fresh Arch install from the dotfiles repo.
# Safe to re-run: every step skips work that is already done.

set -euo pipefail

DOTS="$HOME/dotfiles"
REPO="https://github.com/sonic371/dotfiles.git"

echo "==> System update and bootstrap packages"
sudo pacman -Syu --noconfirm
sudo pacman -S --needed --noconfirm base-devel git git-lfs stow zsh

echo "==> Dotfiles"
git lfs install
if [ ! -d "$DOTS" ]; then
    git clone --recurse-submodules "$REPO" "$DOTS"
else
    echo "$DOTS exists, skipping clone"
    git -C "$DOTS" submodule update --init --recursive
fi
git -C "$DOTS" lfs pull

echo "==> Packages from .pkglist"
# Install what the official repos provide; AUR packages are listed for paru.
pkglist="$DOTS/.pkglist/pkglist.txt"
mapfile -t repo_pkgs < <(comm -12 <(sort -u "$pkglist") <(pacman -Slq | sort -u))
mapfile -t aur_pkgs < <(comm -23 <(sort -u "$pkglist") <(pacman -Slq | sort -u))
sudo pacman -S --needed --noconfirm "${repo_pkgs[@]}"
if [ "${#aur_pkgs[@]}" -gt 0 ]; then
    echo "Not in official repos (install with paru -S --needed): ${aur_pkgs[*]}"
fi

echo "==> Stow home packages"
# Packages containing etc/ belong under / and are handled below;
# pc-b-* packages are PC B only, also handled below
home_pkgs=()
for p in "$DOTS"/*/; do
    p=${p%/}
    [ -d "$p/etc" ] && continue
    case ${p##*/} in pc-b-*) continue ;; esac
    home_pkgs+=("${p##*/}")
done
# Move aside the skeleton .bashrc a new account gets, or stow aborts
if [ -f "$HOME/.bashrc" ] && [ ! -L "$HOME/.bashrc" ]; then
    mv "$HOME/.bashrc" "$HOME/.bashrc.orig"
fi
stow -d "$DOTS" -t "$HOME" "${home_pkgs[@]}"

echo "==> System packages"
# Copied rather than symlinked so they don't depend on /home being mounted
sudo cp -r --no-preserve=ownership "$DOTS/xorg-conf/etc/." /etc/
sudo cp -r --no-preserve=ownership "$DOTS/systemd-system/etc/." /etc/
sudo cp -r --no-preserve=ownership "$DOTS/sshd/etc/." /etc/   # keys only, see the file
sudo sshd -t && sudo systemctl try-reload-or-restart sshd.service

echo "==> PC B packages (pc-b-*, only on hostname archlinux)"
# A pc-b-* package with etc/ or usr/ is copied to /; any other is stowed into
# $HOME. A top-level setup.sh runs after the copy. Then every system unit with
# an [Install] section is enabled. User units (opend.service) stay manual.
is_pc_b=false
[ "$(cat /etc/hostname 2>/dev/null)" = archlinux ] && is_pc_b=true
if $is_pc_b; then
    for p in "$DOTS"/pc-b-*/; do
        p=${p%/}
        if [ -d "$p/etc" ] || [ -d "$p/usr" ]; then
            for d in etc usr; do
                if [ -d "$p/$d" ]; then
                    sudo cp -r --no-preserve=ownership "$p/$d/." "/$d/"
                fi
            done
        else
            stow -d "$DOTS" -t "$HOME" "${p##*/}"
        fi
        if [ -f "$p/setup.sh" ]; then
            bash "$p/setup.sh"
        fi
    done
fi
sudo systemctl daemon-reload
sudo systemctl enable auto-cpufreq.service disable-mic-led.service
if $is_pc_b; then
    for u in "$DOTS"/pc-b-*/etc/systemd/system/*; do
        if grep -q '^\[Install\]' "$u"; then
            sudo systemctl enable "${u##*/}"
        fi
    done
fi

echo "==> User services"
# *.wants/ links are gitignored, so enable units explicitly
systemctl --user daemon-reload
# dunst and the portal ship without [Install], so attach them directly
systemctl --user add-wants graphical-session.target \
    dunst.service xdg-desktop-portal-gtk.service
systemctl --user enable \
    change-wallpaper.service dwmblocks.service dwmblocks-musicup.service \
    dwmblocks-bluetoothup.service \
    fcitx5.service mega-sync.service picom.service sxhkd.service \
    unclutter.service xidlehook.service xss-lock.service \
    battery-alert.timer change-wallpaper.timer

echo "==> Source trees in ~/.local/src/suckless"
# st, dwm, dwmblocks-async and dmenu (sonic371 forks); skips any already cloned
sh "$DOTS/scripts/.config/scripts/get_repos.sh"

echo "==> Claude Code: shared CLAUDE.md/memory/skills from ~/MEGASync/Claude, rules guard"
bash "$DOTS/scripts/.config/scripts/setup-claude.sh"

echo "==> Login shell"
[ "$(getent passwd "$USER" | cut -d: -f7)" = /usr/bin/zsh ] || chsh -s /usr/bin/zsh

echo "Setup complete. Log out and back in, then build dwm/st with: rebuild"
