# Packaging tools staged from Freedesktop SDK 26.08 so exo workflows stay
# 100% FSDK/Dakota with zero Ubuntu/Debian images or apt-get calls.
kind: stack
depends:
- freedesktop-sdk.bst:components/erofs-utils.bst
- freedesktop-sdk.bst:components/gnupg.bst
