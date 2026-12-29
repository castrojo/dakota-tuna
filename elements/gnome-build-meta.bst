kind: junction

sources:
- kind: git_repo
  url: gnome:gnome-build-meta.git
  track: gnome-51
  ref: 51.2-2-g8e34f984977d9dc8843b407649ea6dcc8b881c3c
- kind: patch_queue
  path: patches/gnome-build-meta

config:
  options:
    arch: '%{arch}'
    x86_64_v3: false
    # Compile inside each element's own sandbox. Compiler-level remote
    # execution makes buildbox-casd start a second sandbox per source file,
    # which limits the whole execution host to about one compile a second.
    # passthrough also keeps build sandboxes from writing compile results into
    # the shared action cache, unlike upload-local-build. See docs/ci.md.
    recc: passthrough
    (?):
    - arch == 'x86_64' and x86_64_v3:
        x86_64_v3: true

  overrides:
    # This along with the patches is required and has to match what gnome-build-meta is using
    freedesktop-sdk.bst: freedesktop-sdk.bst

    plugins/buildstream-plugins.bst: plugins/buildstream-plugins.bst
    plugins/buildstream-plugins-community.bst: plugins/buildstream-plugins-community.bst
