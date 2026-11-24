# Let XDG-aware apps (foot, Qt/KDE via kdeglobals, xdg-open via mimeapps.list)
# find the desktop defaults installed in /usr/local/etc/xdg before the distro's
# /etc/xdg. Users' own ~/.config still wins over both.
case ":${XDG_CONFIG_DIRS:=/etc/xdg}:" in
    *:/usr/local/etc/xdg:*) ;;
    *) XDG_CONFIG_DIRS="/usr/local/etc/xdg:$XDG_CONFIG_DIRS" ;;
esac
export XDG_CONFIG_DIRS

# Put ~/.local/bin on PATH for non-root users when it exists.
if [ "$(id -u)" -ne 0 ] && [ -n "${HOME:-}" ] && [ -d "$HOME/.local/bin" ]; then
    case ":$PATH:" in
        *":$HOME/.local/bin:"*) ;;
        *) PATH="$HOME/.local/bin:$PATH" ;;
    esac
    export PATH
fi
