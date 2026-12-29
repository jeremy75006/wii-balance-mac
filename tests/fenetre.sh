#!/bin/zsh
# Essaie le survol et les clics sur une vraie fenêtre, avec une souris simulée (environ 20 s).
cd "${0:A:h}/.."
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
swiftc -O -parse-as-library src/Shutter.swift tests/fenetre.swift -o $T/fenetre || exit 1
$T/fenetre
