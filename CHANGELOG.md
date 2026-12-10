# Changelog — MarksRetro

## v3.7.4 (2026-12-10)
- `/wait on|off` - the on-screen silence heartbeat is now switchable and
  persists to settings.txt (field feedback: "knowing it is alive: good,
  the line every 4s: noisy"). Default stays ON. The bridge's 5s progress
  trail in bridge.log is permanent by design and unaffected.
- Reminder: thinking content display already exists - /thinking full keeps
  the live [thinking] block open, /thinking brief collapses it, /expand
  re-prints the last collapsed block

## v3.7.3 (2026-12-10)
- Rate-limit self-heal: provider burst-throttle replies ("Request rate
  increased too quickly", 429, "throttl...") now back off (5s, then 15s,
  max 3 retries, visible stage line) instead of landing in history as a
  dead turn (field: five fast tool rounds tripped token-plan mid-task)
- Request pacing: minimum 1s between outbound API calls - token-plan
  explicitly asks clients to scale bursts smoothly; the agent loop is now
  a gentle metronome by construction
- file_write enforces the encoding iron rule at tool level: .ps1 written
  with UTF-8 BOM + CRLF, .bat/.cmd folded to CRLF - a model-authored
  finalize.ps1 (no BOM, Chinese comments) had exploded PowerShell 5.1's
  ANSI parser mid long-task
- Tests: 32/32 (normalizeScriptBytes + isRateLimitError suites)

## v3.7.2 (2026-12-10)
- Bridge connection hygiene (root cause of two "eternal streaming" field
  stalls the same day): pooled upstream connections are evicted after 60s
  idle - Go 1.10 used to reuse sockets the provider had long dropped, so
  every POST after a few minutes of quiet was written into a black hole;
  ResponseHeaderTimeout 45s; and every read carries a 90s deadline, so a
  mid-stream stall now surfaces as the standard "connection dropped" error
  instead of hanging forever
- Interrupt watchdog thread: while a turn runs, the console input buffer is
  peeked every 100ms for raw ESC/Ctrl+C KEY_EVENT records - fixes "Ctrl+C
  does nothing on Windows 11 + Windows Terminal" (conpty does not reliably
  deliver CTRL_C_EVENT to SetConsoleCtrlHandler; classic conhost keeps
  using the old path). The buffer is flushed after acting (type-ahead is
  dropped; one press = one interrupt)
- Per-tool-round checkpoint saves: killing the agent mid-turn now costs at
  most the round in flight (lost a whole 16:40-16:41 tool chain today)
- Liveness UX (v3.7.2b): bridge now logs a progress trail DURING streaming
  (max one line per 5s: elapsed, bytes, chunks, gapmax) - before, silence
  until the completion line made slow-vs-dead indistinguishable; and the
  agent draws a dim heartbeat line every 4s when the provider goes quiet
  >8s into a turn ("... waiting - provider silent Ns (ESC or Ctrl+C
  interrupts)"), refreshed by per-chunk activity timestamps

## v3.7.1 (2026-12-10)
- NEW TOOL view_image: the model can finally look at images BY ITSELF - it
  passes a path, the agent validates the magic, encodes it and injects a
  user-role message carrying the picture (tool messages are text-only in
  all three dialects), visible to the model in the next round. Read-only
  (plan-mode safe), whitelist + 3MB limit enforced, same loader as /img.
  Root cause of the "FileTooBig on jpg" field report: file_read used
  readToEndAlloc(64KB) and LEAKED error.FileTooBig for every real
  screenshot, before the binary guard could even speak.
- file_read: cap now TRUNCATES (marker text) instead of failing - covers
  large text files with the same disease; image magic is sniffed from a
  12-byte header first and redirects the model to view_image
- loadImageFile/detectImageMime moved to agent.zig, shared by /img,
  auto-attach and view_image (terminal keeps only its per-message cap)
- Tests: 30/30 (looksLikeImage suite added)

## v3.7 (2026-12-10)
- Exec stdout truncation cap 1MB -> 32KB with an actionable marker (field
  incident: one 1MB volume-table tool_result saddled every later turn with
  ~550K real tokens -> streaming stalls, manual session surgery needed)
- Compaction summary request gets its own 2048-token output cap (it used to
  inherit the user's max_tokens through a path with no clamp-retry)
- Transcript tail cut is UTF-8 aligned (a raw byte slice could split a CJK
  sequence -> strict providers reject the summary forever -> silent
  auto-compaction death)
- No-op compactions are skipped: boundary hygiene leaving <4 summarizable
  messages no longer burns a provider round or prints "compacted"
- Context-length overflow 400s now force one compaction and retry the call
  once (OpenAI/dashscope/anthropic wordings, case-insensitive; timeouts and
  key errors deliberately do not trigger it)
- --version reports the fork lineage (v3.7 vs stock v0.1.0) for field triage
- Tests: 29/29 (utf8TailAlign + isOverflowError suites added)

## v3.6e (2026-11-20)
- Stream forensics: SSE-embedded provider failures (`response.incomplete`,
  `response.failed`, mid-stream `error` events, chat-dialect error objects)
  are no longer silently dropped. "stream produced no content" now reports
  the provider's own reason plus an event tally of what actually arrived
  (e.g. `provider said: max_output_tokens [events: think_deltax812,
  incomplete x1]`). Field symptom: intermittent empty replies on the
  responses API with thinking=high.

## v3.6d (2026-11-20)
- New `/rounds <2..100>` command: tool-call budget per reply (default 30),
  live + persisted to settings.txt (was file-edit-only)
- Fixed "panic: Invalid free" when starting with the bridge DOWN: the v3.6c
  banner's Upstream lookup freed a static string on the admin-error path
  (contract now: AdminResult.detail is always allocator-owned). Affected
  /model, /upstream and startup-heal whenever no retrobridge was listening.

## v3.6c (2026-11-13)
- Fixed Ctrl+C: v3.6 used wrong event codes (CTRL_C_EVENT is 0, not 1), so
  Ctrl+C never interrupted a turn and always killed the agent - the field
  "打断没生效" report. Now Ctrl+C/ESC interrupt the current reply; window
  close (CTRL_CLOSE_EVENT=2) terminates again; a lone Ctrl+C while idle is
  swallowed, pressing it twice within ~2.5s quits.
- Fixed /upstream persistence across sessions: a retrobridge window can
  survive the agent window close and agent.bat reuses it without re-reading
  upstream.txt, so the switch silently reverted on next start ("invalid
  api key"). The choice is now persisted agent-side in settings.txt and
  re-applied to the live bridge at startup (heal).
- Banner + /info now show the bridge's ACTUAL upstream URL, not just the
  localhost endpoint; agent.bat banner prefers upstream.txt over retro.ini.

## v3.6b (2026-11-13)
- Runtime OS detection (RtlGetVersion + env + computer name) injected into the
  system prompt; banner/title/defaults de-hardcoded from "Windows XP"
- Fixed: non-streaming (batch) path always failed with a masked
  "could not reach provider (OutOfMemory)" — stale alias into the client's
  header buffer after the body read; error text now carries the real error name
- Fixed: `debug_mode` was never parsed from config.json (fork-original bug)

## v3.6
- Plain black/white console default (Win7 white-background scheme fix),
  `/color on|off` persisted
- Thinking blocks collapsed by default (`/thinking brief|full`, `/expand`)
- ESC / first Ctrl+C interrupts the current reply (partial kept in history,
  `continue` resumes); idle Ctrl+C still quits
- Tool-round cap 10 -> 30 (`max_tool_rounds`), wrap-up hint before the cap,
  cap message always reaches the screen (was silently swallowed)
- Strip leaked think-tags from provider content; UI strings pure ASCII

## v3.5b
- Console codepage bootstrap: force GBK (936) for input+output during a
  session, restore on exit — fixes Chinese paste/input on non-Chinese locales
- Fixed use-after-free in session auto-save; interrupted generations are
  recorded and persisted like normal turns

## v3.5
- Fixed exec pipe deadlock (stderr merged into stdout, single-pipe design)
- Oversized command output truncated at 1 MB instead of failing
- check_disk_space via GetDiskFreeSpaceExW (no cmd/wmic/admin)

## v3.4
- Fixed double-free in streamed tool-call finalization (delayed heap
  corruption -> access violation after multi-round tool use)
- Image paths typed in a message are auto-attached (no /img needed)
- file_read binary guard (images/executables point to /img)
- qwen3.8-flash confirmed natively multimodal; test baseline switched

## v3.3
- Model list fallback: sibling compatible-mode endpoint borrow via bridge
  admin API + on-disk cache keyed by upstream URL (anthropic-style endpoints
  without GET /v1/models still get the full catalog)

## v3.2
- `/key` command (live swap + rewrites key.txt)
- Fixed per-fragment newlines in streaming (delta block semantics),
  StreamTooLong on long SSE lines (2 MB transfer buffer), double-comma in
  session JSON, GBK truncation on piped input, console-vs-system codepage
  selection (GetConsoleCP/OutputCP), bad model-name / window-scale max_tokens
  guards

## v3.1
- max_tokens auto-clamp to provider-reported ceiling
- sessions marked unreadable instead of silently 0 msgs

## v3.0 (2026-11-11)
- GBK box-drawing UI layer (CP437 artifacts on Chinese consoles gone)
- SSE streaming with live tool lines + thinking display (chat/responses/
  anthropic dialects)
- Automatic context compaction + /compact
- Plan/Build modes with mutating-tool gating
- Session persistence: /sessions /save /new, auto-save, resume
- /model live provider catalog, /upstream hot-swap (bridge admin endpoint +
  upstream.txt), /api style switch, /think levels, /context /maxtok /usage
- Image input (/img, data URLs per style)
- Bridge: upstream.txt override + runtime switch endpoint (Go 1.10)

## v2.x (2026-11-11)
- XP-safe launcher scripts (zero nested cmd blocks; silent-death root cause)
- Bridge -ping/-log/-check; clock guard with NTP retry

## v0.1.0-fork (base)
- Upstream micro-agent v0.1.0 (MIT), winxp build; first patches:
  GBK<->UTF-8 console round-trip (terminal.zig), max_tokens/context_window
  config plumbing, /model switching
