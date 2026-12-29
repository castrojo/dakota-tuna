# xprop, for at-spi2-core's Xwayland session hook. The hook
# /etc/xdg/Xwayland-session.d/00-at-spi ends with `exec xprop -root ...` to
# publish AT_SPI_BUS on the X11 root window.
kind: autotools

sources:
- kind: git_repo
  url: freedesktop:xorg/app/xprop.git
  track: xprop-*
  ref: xprop-1.2.8-0-ga6906a8a067bbfaf2f4a47af1521a85340461714

build-depends:
- freedesktop-sdk.bst:public-stacks/buildsystem-autotools.bst
- freedesktop-sdk.bst:components/pkg-config.bst
- freedesktop-sdk.bst:components/xorg-util-macros.bst
- freedesktop-sdk.bst:components/xorg-proto-xorgproto.bst

depends:
- freedesktop-sdk.bst:public-stacks/runtime-minimal.bst
- freedesktop-sdk.bst:components/xorg-lib-x11.bst
