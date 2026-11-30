# Codex DFT setup

Install the personal `dft` and `reporting` skills with:

```bash
bash ~/dotfiles/codex/install.sh
```

The installer links the skills into `~/.agents/skills/`. Supply a directory
argument to install into a different skills directory. Each skill references
the existing workflow in `dotfiles/claude/skills/` so both assistants use the
same DFT conventions.

To reuse project `CLAUDE.md` files for automatic instruction discovery, add
`"CLAUDE.md"` to `project_doc_fallback_filenames` in the top-level section of
`~/.codex/config.toml`. For a one-off run from a material directory, use:

```bash
codex -c 'project_doc_fallback_filenames=["CLAUDE.md"]'
```

From a material directory on the cluster, start a fresh Codex session and ask
`Use $dft to check this project's job status read-only. Name the policy files you found.`
Check that the session reads `$WORK/CLAUDE.md` and the material's `CLAUDE.md`,
then uses `espresso status --json` to report the results. The pilot checks live
status without submitting jobs or updating files.
