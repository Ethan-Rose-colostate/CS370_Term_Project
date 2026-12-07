# PROMPTLOG: Ethan

The transcripts are in `transcripts/Ethan R/`. Times are local (Mountain).

## Episode 1 (Revised plan)

- **Session:** 6e6e6ed5, Oct 28, 11:07–11:24
- **Prompt:** Build the light-sensor path into our custom storage layer (D): ring storage, the light reader, and a dump tool, from DESIGN.md's "Storage and data" section. Plan first.
- **What the agent did:** The agent read the repo before planning and came back with three questions. 1 whose session this was, since the storage layer is Evan's area in the ownership map. 2 four places where my spec and DESIGN.md disagreed (retention, I2C retries, read schedule, write failure), and it pointed out that light reading only in daylight makes 2,160 slots hold about 60 days instead of 30. 3 CLAUDE.md defines "done" as build + test + asan, so it proposed a Makefile and unit tests.
- **What I decided:** Confirmed it was my session and that it could write `src/store/` with Evan reviewing. I took its recommendations on the four conflicts. I also turned down the Makefile and test files for that milestone and had it compile directly with gcc.
- **What changed:** The plan shrank to the three pieces plus a clean compile. The retention gap went into DESIGN.md's changelog later. Skipping tests broke CLAUDE.md's "done" rule. I did that knowingly, and we added `make test` and `make asan` in M5.

## Episode 2 (Rejected/modified diff)

- **Session:** 97744873, Nov 28, 08:12–08:19
- **Prompt:** Update DESIGN.md and the architecture diagram so my areas (light monitor, parent process) match the code; don't change Evan's sections except where they mention light.
- **What the agent did:** Its plan checked every number against the code and was mostly right. It also flagged that Evan's ring storage has no 30-day expiry, although his section says it does. But the plan included two things outside my scope: rewriting the storage box in the diagram, which is Evan's area and has nothing to do with light, and adding an Evan section with a placeholder to the changelog.
- **What I decided:** Approved the plan without the storage-box edit. When it started writing the changelog with an Evan placeholder, I interrupted the edit and told it to change only my own lines and not leave notes telling Evan to make his part.
- **What changed:** The diagram's storage box stayed as Evan wrote it, and the changelog only lists my changes. I passed the expiry mismatch to Evan instead of having the agent fix his text.

## Episode 3 (Debugging with hardware feedback)

- **Session:** (Tuesday Dec 8, Pi measurement session; to be filled in)
- **Prompt:**
- **What the agent did:**
- **What I decided:**
- **What changed:**

## Episode 4 (Review of partner's work)

- **Session:** (tonight: review of Evan's `afbca92`; to be filled in)
- **Prompt:**
- **What the agent did:**
- **What I decided:**
- **What changed:**

## Episode 5

- **Session:** f4eee56b, Nov 25, 07:28–07:31
- **Prompt:** Finish mechanism E in the parent (the fork was already done in c66c726): timestamp every log line, re-fork the moisture child with backoff when it dies, and replace the light heartbeat with an hourly parent heartbeat showing liveness and RSS. Only change src/light_main.c and src/log.c.
- **What the agent did:** I messed up typing and my first message was cut off partway through the re-fork step, at "… up to". Instead of guessing the backoff cap, the agent said the message looked truncated and asked for the rest. Once I sent the full task, its plan raised two choices for me: whether to drop the faults and store-error counters from the heartbeat (my field list hadn't included them), and whether to add a compile-time hook to shorten the heartbeat interval for testing. The plan also sent each log line with a single `write()`. The agent pointed out this fixed lines from the parent and child getting mixed together, which had shown up in an earlier run.
- **What I decided:** Kept the counters, because the soak heartbeat has to show cumulative event counts. Said yes to the test hook, since otherwise the hourly heartbeat code would never run in a short test.
- **What changed:** Three separate commits (timestamps, re-fork, heartbeat). The heartbeat meets the soak's logging requirement, and the single-write change fixed the mixed log lines, which neither of us had planned for.

## Episode 6

- **Session:** 97744873, Nov 28, 08:26–08:32
- **Prompt:** Build the Makefile (`make`, `test`, `asan`, `memcheck`), the LAN status page, and the README.
- **What the agent did:** Its plan said moisture never sends a NOTIFY and that the page and README would describe only light alerts. That was true of the code that day, but Evan was building the moisture alert. After I approved, it wrote the Makefile while plan mode was still on, then caught that itself, stopped, and asked again before committing.
- **What I decided:** Corrected the plan: don't write anywhere that moisture never notifies. The status page shows every NOTIFY line from any process, so Evan's alert appears with no change to the page. The README describes both alerts.
- **What changed:** The status page doesn't filter by sensor, so Evan's later commit showed up on it with no code change.

## Episode 7

- **Session:** 7168393b, Dec 7, 14:08–14:56
- **Prompt:** Write `tools/eval_restart.sh` for EVALUATION.md 5a: kill the moisture child 10 times, time each re-fork from outside the program, then repeat with `--no-restart`.
- **What the agent did:** The first version worked, but the two modes ran for different lengths (418 s vs 275 s), so the moisture counts couldn't be compared. After I asked for equal durations, the rerun showed "1 light reading missed." The agent investigated before trusting it. The agent found that the readings were evenly spaced, and the last one was due at exactly the moment the script sent SIGTERM.
- **What I decided:** Required both modes to run the same fixed time (420 s) and report moisture readings per minute. I accepted its fix to leave the final second out of both the stored and expected counts.
- **What changed:** A fair comparison: 4.43 vs 0.71 moisture readings per minute, with 0 light readings missed in both modes. Without the artifact check, the report would have claimed a missed light reading that never happened.

## Episode 8

- **Session:** 12f8b022, Dec 5, 17:38–17:41
- **Prompt:** Get the system ready for the Pi the next day, in three parts: save alerts to `data/alerts.log` and show them on the status page with a 60-second refresh; a soak launcher that runs detached, injects a `kill -9` at 24 h, and stops at 48 h, plus a `soakcheck` summary; and a Pi setup script.
- **What the agent did:** Read the code before planning and listed 10 problems my spec would have caused. The ones that mattered: the moisture program hard-codes its heartbeat interval, so the test hook I asked for would fail to compile under `-Werror` (it rebuilt only the light program with the hook instead); a 60-second page refresh would resend the phone's clock on every load, writing a clock warning to the log once a minute whenever the clock was off; showing `alerts.log` on top of the existing Notifications section would list every alert twice; two "LED" mentions in DESIGN.md were in Evan's moisture text, which my saved rule says not to edit; and CLAUDE.md described `make soakcheck` differently from my spec. It recommended leaving CLAUDE.md as it was.
- **What I decided:** Check the phone's clock once per browser tab instead of on every refresh. Replace the old Notifications section with the new Alerts list. Edit only my own lines of DESIGN.md and list Evan's two LED lines for him. Use the `M4:` prefix, since these parts were for the soak. On CLAUDE.md I disagreed: I had it update the `make soakcheck` description, because CLAUDE.md is the team's shared rulebook and having it contradict the code is worse than a one-line edit.
- **What changed:** Four commits went in without the repeating clock warnings or double alerts. The soak launcher it built started the real 48-hour soak on the Pi the next day. CLAUDE.md matches the code.
