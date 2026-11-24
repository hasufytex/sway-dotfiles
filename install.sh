#!/bin/bash
# Link this repo's system layers into place. See README.md.
set -euo pipefail
umask 022

usage() {
    cat <<'EOF'
usage: install.sh [--root DIR --host NAME] [--distro ID] [--dry-run]
       install.sh --uninstall [--root DIR] [--dry-run]

Layers, each a mirror of / (two layers may not provide the same path):
  common/          every machine
  distros/<ID>/    ID from <root>/etc/os-release, or --distro
  hosts/<NAME>/    NAME from uname -n; required with --root

Files under etc/skel/ are copied, because useradd copies skel into each new
home and every user must own their copy. Everything else becomes a relative
symlink into this repo, so links resolve the same from a live USB
(--root /mnt/gentoo) and after boot, wherever the repo sits under the root.

A file that is replaced is kept under <root>/var/lib/sway-dotfiles/backup/
(not next to it: /etc/skel is copied whole into new homes, and config.d
globs would load it). What was installed is recorded in
<root>/var/lib/sway-dotfiles/manifest: installing again removes links for
files that left the repo, updates /etc/dconf/db when dconf files are present,
and --uninstall restores the previous state.

  --root DIR    install into the system mounted at DIR (default /)
  --host NAME   host layer to use
  --distro ID   distro layer to use
  -n, --dry-run print what would change, change nothing
  --uninstall   remove everything recorded in the manifest
EOF
}

die() { echo "install.sh: $*" >&2; exit 1; }
warn() { echo "warning: $*" >&2; }

repo=$(dirname "$(readlink -f "$0")")
root=/
host=
host_explicit=0
distro=
distro_explicit=0
dry=0
action=install

while [ $# -gt 0 ]; do
    case $1 in
    --root) root=${2:?--root needs a directory}; shift 2 ;;
    --host) host=${2:?--host needs a name}; host_explicit=1; shift 2 ;;
    --distro) distro=${2:?--distro needs an ID}; distro_explicit=1; shift 2 ;;
    -n | --dry-run) dry=1; shift ;;
    --uninstall) action=uninstall; shift ;;
    -h | --help) usage; exit 0 ;;
    *) usage >&2; exit 2 ;;
    esac
done

[ -d "$root" ] || die "no such directory: $root"
root=$(readlink -f "$root")
prefix=${root%/}   # "" for the running system
manifest=$prefix/var/lib/sway-dotfiles/manifest
backups=$prefix/var/lib/sway-dotfiles/backup

if [ "$dry" = 0 ] && [ ! -w "${prefix:-/}" ]; then
    die "cannot write to ${prefix:-/}: run as root, or use --dry-run"
fi
if [ -n "$prefix" ]; then
    case $repo/ in
    "$prefix"/*) ;;
    *) die "the repo ($repo) must be inside --root ($root), or the links would dangle after boot" ;;
    esac
else
    case $repo/ in
    /home/* | /root/*) warn "the repo is in a home directory; every user's desktop will depend on it" ;;
    esac
fi

say() { printf '%-8s %s\n' "$1" "$2"; }
run() { [ "$dry" = 1 ] || "$@"; }

# Old manifest: mode<TAB>path, one per line.
declare -A old_mode=()
if [ -r "$manifest" ]; then
    while IFS=$'\t' read -r mode path; do
        [ -n "$path" ] && old_mode[$path]=$mode
    done <"$manifest"
fi

# A link of ours points into the repo (even if that file is gone now).
is_our_link() {
    [ -L "$1" ] || return 1
    case $(readlink -m "$1") in "$repo"/*) return 0 ;; esac
    return 1
}

prune_dirs() {
    local d
    d=$(dirname "$1")
    while [ "$d" != "${prefix:-/}" ] && [ "$d" != / ] && rmdir "$d" 2>/dev/null; do
        d=$(dirname "$d")
    done
}

# Recompile or clean up the dconf local binary database when we manage /etc/dconf/db/.
sync_dconf() {
    local had_dconf=$1 has_dconf=$2
    local dbdir=$prefix/etc/dconf/db
    if [ "$has_dconf" = 1 ]; then
        if command -v dconf >/dev/null 2>&1; then
            say update /etc/dconf/db
            run dconf update "$dbdir"
        else
            warn "dconf not installed; /etc/dconf/db/local not compiled"
        fi
    elif [ "$had_dconf" = 1 ]; then
        if [ -d "$dbdir/local.d" ]; then
            if command -v dconf >/dev/null 2>&1; then
                say update /etc/dconf/db
                run dconf update "$dbdir"
            fi
        elif [ -e "$dbdir/local" ]; then
            say remove /etc/dconf/db/local
            run rm -f "$dbdir/local"
            [ "$dry" = 1 ] || prune_dirs "$dbdir/local"
        fi
    fi
}

# Undo one manifest entry: remove our file, then restore the backup.
remove_one() {
    local mode=$1 path=$2 dest=$prefix$2
    if [ "$mode" = link ]; then
        if is_our_link "$dest"; then
            say remove "$path"
            run rm -f "$dest"
        elif [ -e "$dest" ] || [ -L "$dest" ]; then
            warn "$path no longer links into the repo; left alone"
            return
        fi
    elif [ -L "$dest" ]; then
        warn "$path was replaced by a symlink; left alone"
        return
    elif [ -e "$dest" ]; then
        say remove "$path"
        run rm -f "$dest"
    fi
    local backup=$backups$path
    if [ -e "$backup" ] || [ -L "$backup" ]; then
        say restore "$path"
        run mkdir -p "$(dirname "$dest")"
        run mv "$backup" "$dest"
        [ "$dry" = 1 ] || prune_dirs "$backup"
    elif [ "$dry" = 0 ]; then
        prune_dirs "$dest"
    fi
}

# Check whether make_room would hit an existing backup before mutating anything.
check_room() {
    local path=$1 dest=$prefix$1
    [ -e "$dest" ] || [ -L "$dest" ] || return 0
    is_our_link "$dest" && return 0
    [ "${old_mode[$path]:-}" = copy ] && return 0
    local backup=$backups$path
    if [ -e "$backup" ] || [ -L "$backup" ]; then
        die "a backup of $path already exists in ${backups#"$prefix"}; move one of them away first"
    fi
}

# Move whatever is at dest aside, unless it is already ours.
make_room() {
    local path=$1 dest=$prefix$1
    [ -e "$dest" ] || [ -L "$dest" ] || return 0
    is_our_link "$dest" && return 0
    [ "${old_mode[$path]:-}" = copy ] && return 0
    local backup=$backups$path
    if [ -e "$backup" ] || [ -L "$backup" ]; then
        die "a backup of $path already exists in ${backups#"$prefix"}; move one of them away first"
    fi
    say backup "$path -> ${backup#"$prefix"}"
    run mkdir -p "$(dirname "$backup")"
    run mv "$dest" "$backup"
}

install_one() {
    local path=$1 src=$2 dest=$prefix$1 target mode
    case $path in
    /etc/skel/*)
        [ -x "$src" ] && mode=0755 || mode=0644
        if [ -f "$dest" ] && [ ! -L "$dest" ] && cmp -s "$src" "$dest" &&
            { { [ "$mode" = 0755 ] && [ -x "$dest" ]; } || { [ "$mode" = 0644 ] && [ ! -x "$dest" ]; }; }; then
            say ok "$path"
            return
        fi
        make_room "$path"
        say copy "$path"
        run mkdir -p "$(dirname "$dest")"
        run install -m "$mode" "$src" "$dest"
        ;;
    *)
        target=$(realpath -m --relative-to="$(dirname "$dest")" "$src")
        if [ -L "$dest" ] && [ "$(readlink "$dest")" = "$target" ]; then
            say ok "$path"
            return
        fi
        make_room "$path"
        say link "$path -> $target"
        run mkdir -p "$(dirname "$dest")"
        run ln -sfn "$target" "$dest"
        ;;
    esac
}

[ "$dry" = 1 ] && echo "(dry run: nothing is changed)"

old_paths=()
had_dconf=0
if [ "${#old_mode[@]}" -gt 0 ]; then
    mapfile -t old_paths < <(printf '%s\n' "${!old_mode[@]}" | sort -r)
    for path in "${old_paths[@]}"; do
        case $path in /etc/dconf/db/*) had_dconf=1; break ;; esac
    done
fi

if [ "$action" = uninstall ]; then
    [ -r "$manifest" ] || die "nothing installed: $manifest not found"
    for path in "${old_paths[@]}"; do
        remove_one "${old_mode[$path]}" "$path"
    done
    sync_dconf "$had_dconf" 0
    say remove "${manifest#"$prefix"}"
    run rm -f "$manifest"
    [ "$dry" = 1 ] || prune_dirs "$manifest"
    exit 0
fi

# Pick the layers.
if [ -z "$distro" ] && [ -r "$prefix/etc/os-release" ]; then
    distro=$(sed -n 's/^ID=//p' "$prefix/etc/os-release" | head -n1 | tr -d "\"'")
fi
if [ -z "$host" ]; then
    [ -z "$prefix" ] || die "--host is required with --root (the live system's hostname is not the target's)"
    host=$(uname -n)
fi
layers=("$repo/common")
if [ -n "$distro" ]; then
    if [ -d "$repo/distros/$distro" ]; then
        layers+=("$repo/distros/$distro")
    elif [ "$distro_explicit" = 1 ]; then
        die "no distros/$distro layer in the repo"
    else
        warn "no distros/$distro layer in the repo; skipping it"
    fi
fi
if [ -n "$host" ]; then
    if [ -d "$repo/hosts/$host" ]; then
        layers+=("$repo/hosts/$host")
    elif [ "$host_explicit" = 1 ]; then
        die "no hosts/$host layer in the repo"
    else
        warn "no hosts/$host layer in the repo; skipping it"
    fi
fi
echo "layers: ${layers[*]#"$repo"/}"

# Collect every file, refusing duplicates across layers.
declare -A src_of=()
for layer in "${layers[@]}"; do
    while IFS= read -r -d '' f; do
        path=${f#"$layer"}
        if [ -n "${src_of[$path]:-}" ]; then
            die "$path is provided by both ${src_of[$path]#"$repo"/} and ${f#"$repo"/}"
        fi
        src_of[$path]=$f
    done < <(find "$layer" \( -type f -o -type l \) -print0)
done

new_paths=()
has_dconf=0
if [ "${#src_of[@]}" -gt 0 ]; then
    mapfile -t new_paths < <(printf '%s\n' "${!src_of[@]}" | sort)
    for path in "${new_paths[@]}"; do
        case $path in /etc/dconf/db/*) has_dconf=1; break ;; esac
    done
fi

# Check repo permissions and ownership: everything here runs in every user's
# session (and /etc/profile.d runs in root login shells).
top_dirs=("$repo")
for d in "$repo/distros" "$repo/hosts"; do
    [ -d "$d" ] && top_dirs+=("$d")
done
check_perm() {
    local msg=$1; shift
    local p
    while IFS= read -r -d '' p; do
        warn "$msg: ${p#"$repo"/}"
    done < <("$@")
}
check_perm "world-writable (security risk for system-wide config)" \
    find "${top_dirs[@]}" -maxdepth 0 -perm -o+w -print0
check_perm "world-writable (security risk for system-wide config)" \
    find "${layers[@]}" -not -type l -perm -o+w -print0
check_perm "not world-readable, other users cannot use it" \
    find "${top_dirs[@]}" -maxdepth 0 ! -perm -o+r -print0
check_perm "not world-readable, other users cannot use it" \
    find "${layers[@]}" -not -type l ! -perm -o+r -print0
check_perm "directory not world-traversable, other users cannot access it" \
    find "${top_dirs[@]}" -maxdepth 0 -type d ! -perm -o+x -print0
check_perm "directory not world-traversable, other users cannot access it" \
    find "${layers[@]}" -type d ! -perm -o+x -print0
for path in "${new_paths[@]}"; do
    case $path in
    /usr/local/bin/*)
        src=${src_of[$path]}
        if [ ! -L "$src" ] && ! find "$src" -maxdepth 0 -perm -o+x | grep -q .; then
            warn "not world-executable, other users cannot run it: ${src#"$repo"/}"
        fi
        ;;
    esac
done
if [ "$(id -u)" = 0 ]; then
    non_root=$(find "${top_dirs[@]}" -maxdepth 0 ! -user 0 -print -quit)
    [ -n "$non_root" ] || non_root=$(find "${layers[@]}" ! -user 0 -print -quit)
    [ -z "$non_root" ] || warn "repo has files not owned by root (e.g. ${non_root#"$repo"/}); run: chown -R root:wheel $repo"
fi

# Pre-flight backup conflicts before mutating anything on disk.
for path in "${new_paths[@]}"; do
    check_room "$path"
done

# Drop what left the repo since the last install, then install the rest.
for path in "${old_paths[@]}"; do
    [ -n "${src_of[$path]:-}" ] || remove_one "${old_mode[$path]}" "$path"
done
for path in "${new_paths[@]}"; do
    install_one "$path" "${src_of[$path]}"
done
sync_dconf "$had_dconf" "$has_dconf"

if [ "$dry" = 0 ]; then
    mkdir -p "$(dirname "$manifest")"
    for path in "${new_paths[@]}"; do
        case $path in /etc/skel/*) mode=copy ;; *) mode=link ;; esac
        printf '%s\t%s\n' "$mode" "$path"
    done >"$manifest.new"
    mv "$manifest.new" "$manifest"
fi

# On the running system, point out commands the configs expect.
if [ -z "$prefix" ]; then
    missing=
    check_path="$PATH:/usr/local/bin"
    for cmd in sway swaymsg swayidle swaylock foot wmenu-run grim slurp wl-copy \
        wpctl playerctl dconf dolphin dbus-update-activation-environment \
        gnome-keyring-daemon flock bar; do
        PATH=$check_path command -v "$cmd" >/dev/null || missing="$missing $cmd"
    done
    if [ "$distro" = gentoo ]; then
        for cmd in dbus-run-session gentoo-pipewire-launcher; do
            PATH=$check_path command -v "$cmd" >/dev/null || missing="$missing $cmd"
        done
        for helper in /usr/libexec/xdg-desktop-portal /usr/libexec/xdg-desktop-portal-wlr \
            /usr/libexec/polkit-gnome-authentication-agent-1; do
            [ -x "$helper" ] || missing="$missing $helper"
        done
    elif [ "$distro" = fedora ]; then
        for helper in /usr/libexec/xdg-desktop-portal /usr/libexec/xdg-desktop-portal-wlr; do
            [ -x "$helper" ] || missing="$missing $helper"
        done
        polkit_ok=0
        for agent in /usr/libexec/kf6/polkit-kde-authentication-agent-1 \
            /usr/libexec/polkit-mate-authentication-agent-1 \
            /usr/libexec/lxqt-policykit-agent \
            /usr/libexec/polkit-gnome-authentication-agent-1; do
            [ -x "$agent" ] && polkit_ok=1 && break
        done
        [ "$polkit_ok" = 1 ] || missing="$missing polkit-agent"
    fi
    if [ -n "$(ls -A /sys/class/backlight 2>/dev/null)" ]; then
        PATH=$check_path command -v light >/dev/null || missing="$missing light"
    else
        PATH=$check_path command -v ddcutil >/dev/null || missing="$missing ddcutil"
    fi
    [ -z "$missing" ] || warn "commands used by the configs but not installed:$missing"
fi
