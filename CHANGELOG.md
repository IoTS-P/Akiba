# Changelog

What changed in Akiba, newest first. The five most recent releases are kept in full here;
anything older is in the git history. A section is written when that version is published,
so work in progress does not appear until it ships.

Entries are written for someone deciding whether to upgrade, so they describe what behaves
differently rather than which files were touched. The heading is the release tag, and the
date is the day that version was published.

## 4.9.0 — 2026-12-30

### Agent context and reliability

- A normal stop that only announced a tool action without calling a tool now gets a reminder
  and continues, up to two nudges per turn; the counter resets after a real tool call.
- Tool-call parsing accepts `<tool_call>`, `<tool call>`, `<function_call>` and `<tool_calls>`
  wrappers, flat `name`/`arguments` objects inside tags, and recovers calls from a complete
  `arguments` object when the surrounding JSON was truncated. The UI strips this markup from
  stored and streamed messages and hides assistant rows that contain no text.
- Context compaction starts at 50% of the window instead of 75%; profiles can set
  `compactThreshold` from 10% to 95% in Agent settings, and manual-agent runs apply the
  profile's `maxIterations` and compaction threshold.
- The composer understands `$compress` (chat sessions only): it manually compacts an idle
  conversation through `POST /agent/sessions/{id}/compact`; non-chat or busy sessions report
  the refusal instead of sending it as chat text.
- Provider prompt-cache usage (OpenAI, Anthropic, Gemini) is recorded as
  `agent_messages.cached_input_token_count`, returned as `lastCachedInputTokens`, and shown as
  `Cache hit: xx.x%` with a non-linear color scale.
- `run_shell` has been removed; `run_script` with `ProcessBuilder` remains for custom process
  execution, and prompts and guides no longer offer a shell tool.

### Timeouts and background work

- A resident worker turn that exceeds 10 minutes is cancelled and its worker (and child plan
  processes) is stopped; `run_plan` gets a 6-second cancellation grace period so the Ghidra
  project handle is released before the next tool runs.
- A background `run_plan` releases the conversation's project handle before launch, allowing
  other plans on the same project; program tools remain unavailable until the plan ends and
  the next turn reopens it. `reimportMany` waits up to 300 seconds for a busy project lock and
  reports progress and failures per program.

### Workspaces and sharing

- Workspace sharing: the Workspace panel header shows `Shared with N`, and the section below the
  tree adds a target conversation, switches R/RW and removes sharing. A source conversation's
  workspace is exposed to each target as the symlink `shared/<source-session-id>`; target agents
  can list and read it, while R shares reject writes, deletes, moves and uploads with 403 and
  R/W shares permit them. `shared/` and its direct links are managed by the panel, and shared
  read-only files open read-only in the editor.
- Sharing routes are `GET`/`POST /agent/sessions/{id}/workspace/shares` and
  `PUT`/`DELETE /agent/sessions/{id}/workspace/shares/{targetId}`; the instance records the
  source/target pairs and modes in `.workspace-shares.json` beside its workspaces.
- Workspace module builds accept a complete module directory (`src/` plus `resources/`) and
  write resources to the jar root; `compile_module` returns `resourceFiles`. Build, load, run,
  `callModule` and plan `ModuleSpec` resolution prefer `<workspace>/modules/build/*.jar` and fall
  back to the installed module library. The `module-dev` skill documents the layout and order.
- `delete_workspace_file` accepts a `paths` batch; deleting more than 10 files or entries
  requires explicit user confirmation and validates the whole request before changing anything.

### Imports, projects and plans

- File batch imports are serialized through one import JVM; uploads with the same name get
  separate temporary directories, the frontend sends large drops in roughly 90 MB multipart
  batches, and temporary upload directories are removed when the import finishes.
- Plan DSL adds `reimportPrograms(...)`: one project open for the batch, preserved program ids
  and workspaces, optional per-program `baseAddressFor`, and `syncMetadata` to update detected
  arch/format/compiler or skip the database write. `manage_program reimport` and the project
  re-import API also accept `syncMetadata`.
- Plan guidance tells agents to edit a failed saved plan with `write_workspace_file` and rerun
  by `path`; JVM current-directory behavior and `programWorkspaceRoot` /
  `AKIBA_PLAN_WORKSPACE_ROOT` are documented in prompts and skills.

### Modules and documentation

- `FunctionFinder` 1.10 is an architecture-agnostic implementation (including RISC-V/AArch64
  call decoding and gap cleanup); `ArmBaseLocator` 3.1, `MCUFirmwareBaseLocator` 1.7 and
  `VendorMcuIdentifier` 1.4 are new read-only locator modules with bilingual usage docs;
  `ARMBaseFinder` and `StringBaseFinder` remain as legacy modules.
- The bundled `akiba-environment` skill documents workspace/binary-store layout, catalog
  tables, plan handles and framework sources; `module-dev` and `plan-dsl` skills are updated
  for workspace-first modules, resource packaging, plan editing and workspace cwd rules.
- Framework and `akiba_mod_utils` Dokka builds are updated to 2.3.1 and generate HTML plus a
  custom `api.json` page index through the framework's build-time renderer; the JSON is not
  yet served or exposed through an agent query tool.

### Deployment

- `docker-compose.yml` and the Dockerfile `ARG VERSION` now default to `4.9.0` instead of
  `4.3.0` / `4.4.1`, so a plain `docker build` or `docker compose up` matches the release
  assets; `scripts/deploy.sh` still writes `current_version` from `build.gradle.kts`.

## 4.8.2 — 2026-12-22

### Multi-instance isolation

- Ghidra projects are stored under `ghidra_projects/<instance>/` and workspaces under
  `~/.akiba/workspace/<instance>/`; the same project name in two instances no longer shares a
  project, workspace, resident worker or log file.
- Project and workspace routes require `X-Akiba-Instance` and resolve paths, project indexes and
  locks inside that instance. Resident workers, the turn broker and background wake-ups are keyed
  by `(instance, project)`, so one instance never receives another instance's turn.
- The project index is reconciled and stale project locks are swept per instance; `project_entries`
  keeps its absolute `project_dir` as the isolation boundary.

### Workspaces and programs

- A conversation workspace maintains a `program-workspace` link to the current program's shared
  workspace. Workspace read/write/list/grep tools follow it, while creating, replacing or deleting
  the link itself is rejected; switching programs repoints it automatically.
- The worker reopens projects using the configured project root, including projects stored in an
  instance subdirectory. Deployment now also refreshes matching private
  `modules/<user>/<module>.jar` copies, so a resident worker no longer loads a stale per-user jar.

### Agent tools

- `web_search` searches the public web through Exa MCP / Parallel MCP with Bing RSS fallback. It
  strips scripts, styles, comments, HTML tags and entities, removes duplicate lines and keeps
  result count and total characters bounded (`maxResults`, `maxChars`); provider order is
  configurable with `AKIBA_WEB_SEARCH_PROVIDER` and optional `EXA_API_KEY` / `PARALLEL_API_KEY`.
- `query_ghidra_api` now uses the Ghidra 12.2 API documentation installed with the image instead of
  downloading a release at runtime. Missing documentation fails immediately, multi-keyword search
  uses a prebuilt class/member index, and the `find`/`grep` pipe deadlock is fixed.
- `script_library` and `run_script` accept `programPath` to target another program in the same
  project, including nested folders such as `asus-rt-ax57go/11-dns_ping`. The nested-folder
  resolution bug is fixed. Tool descriptions and skills now direct agents to use existing library
  scripts before writing custom scripts or compiling modules.
- Background tasks can be expanded while running to read live output, and stopped with **Stop**.
  Cancelled tasks report `cancelled`, retain their partial output, do not trigger completion wakes,
  and stale running tasks are settled if the worker no longer answers.
- Native tool-call arguments tolerate wrapper objects (`{"arguments": {...}}`), JSON-encoded
  strings and extra trailing braces; prompts tell models not to wrap arguments again. This removes
  the common `run_plan` / `run_script` argument failures.
- Stopping a turn while the model is thinking or streaming now propagates coroutine cancellation
  immediately instead of entering the LLM error/compaction/retry path, so sending a new message
  ends the old turn promptly.

### Agent context and streaming

- `## Relevant Memories` is no longer injected into the system prompt; memory remains stored and
  available through `query_memories`, but the prompt prefix stays stable between tool calls.
- Historical tool results are compacted by assistant batch: every result from the latest assistant
  reply (up to five batched calls) stays complete, while only older batches are shortened. This
  avoids both a sliding single-result window and premature truncation of parallel calls.
- Streaming commits render from the complete assistant text instead of the typewriter prefix, and
  committed segments/tool cards retire when their stored rows arrive. Finished live tool cards no
  longer accumulate for the whole turn.
- In the Agent UI, the running background-task list supports live output and **Stop**, finished
  tasks show `cancelled`, and the turn resets stream state when a late tool starts.
- Files import falls back to raw data (`DATA:LE:64:default`) when asked and explains when no load
  spec is found; the record editor keys cells by row identity; the project-tree context menu stays
  inside the viewport; module uploads show progress, ask before overwriting an existing module,
  and summarize batch results.

### Modules and database

- `ARMBaseFinder` 1.4 is updated with the shared base-matching helpers and IVT/matcher fixes.
- The database daemon stores malformed tool-call JSON as
  `{"invalidJson": true, "raw": ...}` instead of rejecting the whole statement, so one bad model
  argument no longer turns into a 500 that aborts the turn.

## 4.8.1 — 2026-12-21

### Module development

- `compile_module` now builds a module jar in the workspace at `modules/build/` and does not
  install it into the module library. It accepts a single file (`sourcePath`), inline source
  (`source`), or a directory (`sourceDir`), compiles every `.kt` file in a directory together,
  and embeds the sources in the generated jar.
- `run_module` accepts a workspace-relative `jarPath`; `className` can then be omitted and is
  read from the jar manifest. Plan scripts can do the same with `ModuleSpec(...).jar(...)`.
  Compiled module jars also see the installed module jars on their compile classpath.
- Workspace jars are loaded in a fresh class loader with their declared dependencies, so a
  rebuilt jar takes effect on the next run without touching the module library.
- `export_module_sources` copies the sources embedded in installed module jars into a
  workspace directory for inspection, reporting modules whose jars carry no sources.
- The `module-dev` skill documents the module contract, examples, workspace-jar workflow and
  troubleshooting. Module Gradle builds support `-PakibaPackSources=true`, which packages
  `sources/<ModuleName>/...` into every module jar.
- The workspace file tree offers **Load into module library** on a jar's context menu; the
  new `/workspace/load-module` endpoint validates the path and installs that jar for the user.
- The framework ships a read-only source tree in the container; `link_framework_sources`
  creates a read-only `framework-src` workspace symlink so agents can read framework APIs
  directly. Workspace read tools follow the link while writes, moves and deletes are rejected.

### Module dependency analysis

- Every `/modules` listing recomputes the dependency graph from each jar's manifest and
  `META-INF/module-deps`: it reports direct dependencies, dependents and issues
  (`missing-dependency` and `dependency-broken` propagated from broken dependencies).
- The latest analysis is saved in `modules/.module-health.json` and survives restarts.
  Adding, replacing or deleting a module recomputes the state for every affected module.
- Modules with dependency issues are shown with a translucent red background in the Modules
  sidebar. Their context menu offers **Show issue details**, and a resizable split pane below
  the list shows issues, dependencies and dependents; clicking a related module follows it.
- Missing dependencies no longer block upload/install; the module is marked with its issue so
  the UI can explain it. Runtime checks reject such a module before it starts, in `run_module`,
  agent calls and plan `runAll`, with the concrete missing/transitive dependency list.

### Workspace and plans

- Workspace uploads support directories and batch drops without duplicate entries, show files
  immediately, report progress in notifications with a Cancel action, and write via an atomic
  temporary file.
- A background `run_plan` no longer releases the worker's open project or clears its program;
  the plan waits for the project lock instead, so concurrent `run_module` calls keep working.
- `manage_program copy` immediately publishes the project index with the copied program's
  identity, and the index writer preserves explicit `binaryId` values.
- Selecting no programs for `importPrograms`/`createPrograms` now explains that no
  binaries/programs matched instead of reporting a missing `<none matched>` program.

### Fixes and removals

- `ProgramManager` passes the raw loader argument as `-loader-baseAddr`, so a requested base
  address is actually applied.
- Dependency failures report the missing module list and parent module; `list_modules` exposes
  `missingDependencies`, and `compile_module` hints at installed modules when compilation finds
  unresolved references. Uploaded module jars keep their original filename.
- Removed the marker-only `DataProducer` and `DataConsumer` annotations and all module/doc
  references to them.
- `ARMBaseFinder` and `FuzzwareGateway` no longer reference the removed `processedPath` metadata
  field, so all `akiba_modules` jars build successfully with embedded sources.
- `AutoAnalyzer` 1.1 adds the `aggressiveInstructionFinder` option and initializes analyzer
  options before reading them.

## 4.8.0 — 2026-12-17

### Background tools

- Any tool can be called with `background: true`: the call returns at once with a task id and
  output path, and the work continues independently of the turn.
- A collapsible Background tasks box above the composer lists running calls; a Completed
  background tasks box below keeps finished ones with start time, duration, status and
  on-demand output. Completed rows can be removed one by one or with Clear all.
- Finished tasks stay listed for 24 hours (at most 100), survive a page reload and can be read
  while they are still running.
- The agent rules now tell agents to run expected-long tasks in the background, keep working
  meanwhile and not busy-wait on a running task.
- When a background task finishes, a closed conversation gets a wake turn automatically: it
  reads the completion notice and output file and reports the result without the user sending
  another message. If the session was busy, the wake waits until the turn ends and only fires
  if the notice is still unread.

### Plans

- `run_plan` runs a plan script given either as a workspace-relative `.kts` path or as inline
  code; inline code is saved under `plans/` and the saved path is returned.
- The `plan-dsl` skill documents the plan language, batch `runAll`, module specs and when to
  run a plan in the background, with examples for read-only probing and automatic analysis.
- A plan that fails now exits with a non-zero status and prints the failure instead of
  reporting success; the plan CLI no longer creates or opens a project of its own.
- Plan journal values longer than 4,000 characters (and arguments over 1,000) are clipped with
  a total-length marker, so a `programs()` listing no longer writes megabytes into `run.jsonl`.

### Tool output

- Tool output is stored in the conversation's workspace under `tool-outputs/`; the database
  keeps the bounded context view the model saw instead of the full raw text.
- Output over 8,000 characters is shown as the first 2,000 and last 6,000 characters with a
  pointer to the file; files keep the first 300 KiB and last 700 KiB, and only the most recent
  50 runs per conversation are kept.
- Low-value tools (`background_tasks`, skill/module/workspace reads) no longer create output
  files or use the 50-file quota.
- Background task output is written live while the task runs and can be previewed as soon as
  the task starts; the preview shows at most 10 lines or 1,024 bytes.

### Workspace

- A resident agent worker resolves the workspace from the current conversation and project each
  time instead of caching the first one; later conversations no longer read or write another
  session's directory.
- Text files over 4 MB open as a read-only preview of the first and last 1 MB with a Download
  full file action; downloads go through the authenticated API.
- Refreshing the workspace reloads expanded folders and their file sizes, and switching
  conversations or programs clears the previous tree.

### Agent and database

- A resident worker whose daemon session expired while idle signs in again and reconnects its
  instance before retrying, instead of failing the next message with `Get session failed: null`.
- Post-turn project-index refresh is skipped while a background task is using the project, the
  plan runner retries a locked project for up to 60 seconds, and project program lists come from
  the index instead of opening the project in the server.
- Mailbox tools are registered in worker turns so background completion notices are
  acknowledged once instead of repeating as pending on every iteration.
- `manage_program list` is paginated with `limit`, `offset` and `filter`, and the new-session
  program picker sorts names naturally.
- The settings panel lists the signed-in user's installed skills, and the stale settings watch
  initialization error is fixed.
- `run_module` now honours `skipDbWrite` without touching the result table.

### Modules

- `AutoAnalyzer` in akiba_modules runs Ghidra automatic analysis and marks the program analyzed.
  It skips programs already marked unless `ignoreAnalyzedFlag=true`, and `checkOnly=true`
  reports without writing; it needs no result table.
- `ReadOnlyProbe` in akiba_modules is a read-only test module for exercising module runs and
  the plan DSL without modifying a program.
- `ZeroTrimmer` skips overlay and uninitialized blocks and commits only when bytes were removed.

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
