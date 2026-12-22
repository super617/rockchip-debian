#!/bin/sh
# MushiPad desktop defaults: keep display awake and skip screen lock.
gsettings set org.gnome.desktop.session idle-delay 0 || true
gsettings set org.gnome.desktop.screensaver lock-enabled false || true
gsettings set org.gnome.desktop.screensaver idle-activation-enabled false || true
gsettings set org.gnome.settings-daemon.plugins.power idle-dim false || true
