#!/bin/zsh
# One command: build if needed, then start Purrsture in the menu bar.
exec "${0:A:h}/build.sh" --open
