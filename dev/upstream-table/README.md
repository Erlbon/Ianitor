# Upstream table

Which open-source programs Ianitor uses, which version of each, and how far upstream has moved on.

- `programs.json`: edited by hand. One entry per program: the GitHub repo, the version or commit we use (`ours_ref`), our patches, what went upstream, whether its open issues were read. When `tools-manifest.json` changes a pinned version, update the entry. The script warns when a `manifest_token` is gone from the manifest, or when a new tool id appears.
- `update.py`: `python -I dev/upstream-table/update.py` (needs `gh`, logged in; every call is read-only). `--offline` rebuilds the pages from the last data.
- Output, in `out/` (not in git): `index.html` (open it in a browser), `TABLE.md`, `CHANGES.md` (what moved since the last run), `data.json`.

Numbers are GitHub's own (`compare` ahead_by, newest release, newest commit on the default branch). "Release only" means we know only a release number, no commit.
