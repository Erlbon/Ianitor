# uefisettings for Ianitor

`uefisettings.exe` is the engine of the BIOS settings tool (`owntools\ianitor-bios.ps1`). It is on the LiberNT stick only.

It is [linuxboot/uefisettings](https://github.com/linuxboot/uefisettings) at commit `2c84492`, with `ianitor.patch`. Its
licence is BSD-3-Clause (`LICENSE.txt`).

The patch does two things:

- **It finds the list of settings that LiberNT keeps.** The list exists only until the system starts. LiberNT's boot loader
  saves it, and `uefisettings.exe` reads it from the registry. Without that entry it asks for its own driver, as before.
- **It adds `form_title` to each setting**: the name of the menu that shows it. A BIOS can use the same name for two settings
  in different menus.

## How to build it

You need Rust for Windows (the MSVC toolchain).

1. Clone the repository and check out commit `2c84492`.
2. Apply the patch: `git apply ianitor.patch`.
3. Set `RUSTFLAGS` so that the program holds no folder names of your PC: one `--remap-path-prefix=<folder>=<name>` for the
   source folder, for `.cargo` and for `.rustup`, and `-C link-arg=/PDBALTPATH:uefisettings.pdb`.
4. Run `cargo test --release`, then `cargo build --release`.

The program is `target\release\uefisettings.exe`. Upload it to a `tools-<date>` release of Ianitor. Then put its link, its
SHA-256 and its size in `dev\New-IanitorLiberNtOverlay.ps1`.
