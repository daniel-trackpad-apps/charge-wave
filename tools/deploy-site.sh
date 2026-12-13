#!/bin/zsh
# Publishes site/ to the gh-pages branch (GitHub Pages serves it at daniel-trackpad-apps.github.io/charge-wave).
set -e
cd "${0:A:h}/.."
git push origin "$(git subtree split --prefix site main)":refs/heads/gh-pages --force
