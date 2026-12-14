# Changelog

What changed in Akiba, newest first. The five most recent releases are kept in full here;
anything older is in the git history. A section is written when that version is published,
so work in progress does not appear until it ships.

Entries are written for someone deciding whether to upgrade, so they describe what behaves
differently rather than which files were touched. The heading is the release tag, and the
date is the day that version was published.

## 4.7.0 — 2026-12-14

### Agent profiles

- A conversation can run on a profile: a saved set of limits the agent works under. Profiles decide
  which tools, skills and scripts a conversation has; a limit is applied where the tools are
  registered, so a tool a profile does not allow is not offered to the model at all.
- Profiles are created, duplicated, exported and imported from the settings panel. Importing a name
  that already exists returns a suggested name instead of overwriting what is there.
- The built-in default cannot be edited. Changing anything while looking at it saves a copy and
  hands this conversation to the copy, which is what pressing New or Duplicate does directly.
- A profile can set the iteration budget. The default rose from ten to fifty: ten stopped the agent
  in the middle of reading a binary, just as the work was becoming useful.
- Sections can be saved as presets and applied to another profile: the prompt, the loop together
  with its hook script, and the tool/skill/script selection. Assembling a profile from parts that
  already work no longer means rebuilding them by hand.

### Prompts and hooks

- The system prompt and the agent rules are editable. The rules are shown as one card per
  `<tag>` block; cards can be added, renamed and removed, and the tags themselves are written when
  saving, so the text box holds only a block's content.
- Blocks the runtime depends on — the protocol, the capability boundary, the tool-use policy, the
  truncation rule, error handling — are marked *mostly fixed*, and saving a change to one asks
  again. Any card can be restored to its built-in text, individually or all at once.
- The protocol block is now the first block of the default rules rather than a separate section
  nobody edited; a profile whose own text drops it gets it back.
- A profile can carry a hook script (`Hooks.kts`), compiled and dispatched at ten points of a turn.
  Each call gets two seconds; a hook that throws is logged and treated as having no opinion, so a
  hook can never fail a turn on its own.
- The script is compiled before it is saved and the compiler's complaints are shown with line
  numbers, instead of being stored to fail quietly on the next turn.
- `register_skill` and `register_script` let the agent save its own skills and scripts; both ask
  first, and take a batch.

### Scripts

- A profile can allow specific library scripts, and by default only the shipped library is open.
  Scripts an agent wrote in a workspace are scratch work for that conversation; they stay runnable
  as files through `run_script`, and a profile that wants them in the library lists them by name.
- The Scripts section shows which entries are official and which came from a workspace, and has an
  `Official only` shortcut back to the shipped set.

### Conversation

- Tool confirmations and choices appear inside the conversation that needs them, one frame per
  conversation, so several conversations can wait for an answer at once. Answering is immediate
  rather than waiting for the next poll.
- The turn's state is a single line: working, finished with how long it took, or the error. The
  stale "no program selected" notice is gone.
- The model's reasoning is streamed and stored with the message, collapsed under the answer.
- Selecting a conversation clears the previous one at once and shows that it is loading, instead of
  leaving the old messages on screen until the fetch returns.

### Deployment

- `index.html` is served without caching. It used to be cacheable when the app was opened at `/`,
  which made a deploy invisible until a hard refresh and left the browser on chunks that no longer
  existed; hashed assets are still cached for good.
- The database daemon's schema files are installed with its jar, so a new table or column is no
  longer missing from a container that was deployed over rather than rebuilt.

## 4.6.0 — 2026-12-08

### Programs

- A program can be re-imported as another architecture, format or compiler: the file is
  rebuilt from the binary it came from, and its id and workspace survive.
- The Projects sidebar shows the program above its workspace, with format, arch and
  compiler dropdowns; changing one and pressing Re-import rebuilds only when asked.
- The `binaries` row records what the loader actually chose, and the next import of that
  file follows it instead of detecting again; a setting the loader cannot honour falls
  back to detection rather than refusing the file.
- A program whose binary row was deleted is rebound to the row that still carries the same
  checksum before it is rebuilt.
- Deleting a binary a program came from is allowed again; the program keeps its own copy.

### Languages

- `GET /languages` lists every language Ghidra can open with the compiler specs each one
  accepts; `/languages/formats` and `/languages/processors` accompany it.
- Two requests that both open one project no longer race for its lock: a process that
  already holds a project lends its handle instead of opening a second one.

### Agent

- `manage_program` covers the project lifecycle: list, status, languages, open, copy,
  move, rename, delete, re-import and import, from one tool.
- Delete, re-import and switching the conversation's program ask the user first, through
  the same confirmation queue the shell tool uses.
- Re-importing the program the conversation is analysing releases this turn's handle,
  rebuilds it and says so, rather than refusing or silently analysing the old one.
- A tool result no longer claims success it did not achieve: an unused parameter is
  reported, a failed rename is reported, and deleting something that was not there says so.

### Files

- Files can be dragged in from the desktop again, onto the page or its sidebar.
- A file can be deleted from the page's own list, and both lists refresh together.
- The sidebar keeps a short notice bar of the work it started: imports, moves and
  deletions, with their outcome, wherever the user has navigated since.

### Sidebar and tabs

- The activity bar chooses the sidebar and the tabs choose the editor, so the two move
  independently; visiting an activity opens its tab once and only switches the sidebar
  afterwards.
- Tabs can be closed, and a new file or folder is named in place instead of in a dialog.
- A drop hint clears when the drag ends anywhere, not only on the zone that showed it.

### Fixed

- One drag imports into one project, not into every project the pointer crossed.
- The project root answers to `/` as well as to nothing.
- A shell tab no longer renders blank when the tab bookkeeping ran before the state it
  reads existed.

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
