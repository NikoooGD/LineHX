;; LineHX init.scm - Steel entry
;; {{OBELISK_REQUIRE}} and {{OBELISK_KEYMAP}} are replaced by install.nim
;; --obelisk = include, no flag = commented out so Helix doesn't error if obelisk isn't installed

(require "forest/forest.scm")
(require "trail/trail.scm")
(require "showkeys/showkeys.scm")
(require "xit/xit.scm")
{{OBELISK_REQUIRE}}

;; --- LineHX keymaps ---
(keymap (global)
  (normal
    (space
      (e ":forest-open")       ; forest - file explorer
      (r ":trail")             ; trail - marks / jumps
      (m ":showkeys-toggle")   ; showkeys - show key presses
      (g ":Git")               ; xit - Git UI (status, stage, commit, branches, graph)
      (t ":terminal")          ; terminal - {{TERMINAL_CMD}}
      {{OBELISK_KEYMAP}})))

;; --- Obelisk (only if --obelisk) ---
;; Space o o = open vault, Space o f = follow [[link]], Space o n = new note, Space o d = daily note
;; See obelisk docs: https://github.com/NikoooGD/obelisk.hx
