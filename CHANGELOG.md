# Changelog

What changed in Akiba, newest first. The five most recent releases are kept in full here;
anything older is in the git history. A section is written when that version is published,
so work in progress does not appear until it ships.

Entries are written for someone deciding whether to upgrade, so they describe what behaves
differently rather than which files were touched. The heading is the release tag, and the
date is the day that version was published.

## 4.5.0 — 2026-11-19

### Workspace

- A conversation owns its directory; a program lends it a read-only copy of its binary
  through a single allowed symlink, and the guard checks the nearest existing parent when
  a path does not exist yet.
- A program's files live under its path in the project rather than under a database id, so
  a rename or a move carries them along, and deleting a program deletes its files.
- Conversations and programs can list, open, save, upload and delete files over HTTP.
- A workspace file can be created as a folder, not as a marker file.
- Skills are directories the same handlers can read, and the skills panel points at the
  directory a skill actually lives in.

### Projects

- A program's workspace follows it when it is deleted, moved or copied.
- A second concurrent run of the same module is refused instead of interleaved.

### Agent

- The agent learned to bring a file into a project and read it back from a plan
  (`binaries()`, `importBinary()`, `importBinaries()`).
- A stuck tool no longer holds the turn, and a long-running call asks for confirmation with
  a request that says what it is asking for.
- Agent routes are split one file per domain, with request shapes and helpers in their own
  files.

### Deployment and docs

- The Ghidra API javadoc ships with the deployment and is read from disk instead of being
  fetched on first use.
- The README states the toolchain that is actually used, points at the module repositories
  that are now open source, and links documents by their own repository URL.
- Documentation rules are written down: cross-repository links are absolute URLs, planning
  notes stay out of the published repository.

## 4.4.12 — 2026-11-18

### Agent

- A tool call has a limit and a person can stop it: the tool runs in a coroutine with a
  timeout, an interrupt endpoint stops one call, and both refusal and interruption are
  reported to the model in plain words.
- A finished answer is an answer: the turn no longer ends before the text is stored, and
  tool events outlive the generation that ran them.
- A failure that was ignored is still a failure — tool failures that were swallowed are now
  visible in the transcript.

### Chat

- The answer appears where it will be saved, and no card survives the end of its turn.
- A dialog asks before a long-running tool call, showing the command and its expiry.

### Plans and data

- A plan can import a file into a project and read it back, which makes the pipeline usable
  from a `.kts` plan as well as from the CLI.
- Binaries can be read by condition instead of by id.
- The agent graph schema is gone; sessions and messages are the model.

## 4.4.11 — 2026-11-18

- An answer that was cut off is still delivered as an answer instead of being dropped.
- Tool events outlive the generation that ran them, so a tool result no longer disappears
  from the transcript when the model starts a new generation.
- The transcript keeps its order, and the timers for a finished turn stop.

## 4.4.10 — 2026-11-18

- Tool limits belong to the deployment, not to the run: the four timeouts are read from the
  server configuration, so an operator can change them without a rebuild.
- A tool event is not answer text: tool arguments no longer leak into the conversation as
  if the model had written them.
- The chat shows the command that is running and offers to stop it.

## 4.4.9 — 2026-11-18

- A module run stores one binary and reads it read-only, so a module cannot rewrite the
  file it was given.
- A tool call that runs too long is bounded by a timeout, and a person can interrupt it.
