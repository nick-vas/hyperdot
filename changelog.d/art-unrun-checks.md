Fixed: the `art` runner no longer passes a rule that did not run (#480). It is a skipped case with why (no table in docs/STYLE.md, no class in art.json that asks for it, turned off,
  nothing to judge), and a shapes or models run that Godot stopped before the end fails. The new `runnerResults[].notes` says what was not checked, with the models, binary files and
  JPG or WebP textures the material and albedo rules cannot read (all of them in `art/art-unread.json`). A model that cannot be loaded now counts against each rule its class asks for.
