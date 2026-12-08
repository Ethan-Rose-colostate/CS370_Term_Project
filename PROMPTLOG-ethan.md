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

- **Session:** ⟨session id⟩, Dec 8, 09:35–09:36
- **Prompt:** Gave the agent real output from the 48-hour soak on the Pi: `data/alerts.log` showed `light: too dark` at 17:11 on both Dec 6 and Dec 7, and the light readings from 15:00–18:00 showed bright through 16:11 and dark from 16:31 on both days. Asked it to explain why the alert fired, using `src/light_main.c` and DESIGN.md, and whether it was a bug or a design limitation. No changes under `src/` because of the feature freeze.
- **What the agent did:** Traced each reading to the code that handled it: 16:11 bright reset the streak, 16:31 and 16:51 made 1 and 2 dark readings, and at 17:11 `too_dark()` found 3 dark, non-fault records inside the 10:00–18:00 window, so it alerted once. 17:31 and 17:51 were blocked by the once-per-streak flag. It concluded the code matched DESIGN.md exactly and the problem was the design: with a fixed window ending at 18:00, the alert fires every evening when dusk comes before about 17:20, which covers autumn through winter. Early-December sunset in Colorado is around 16:35, so both alerts were due to nightfall. It proposed computing sunset on the device from a configured latitude and longitude and ending the alert window a margin before it.
- **What I decided:** Not to patch it during the feature freeze, since the soak and evaluation have to measure the frozen code. I picked the computed-sunset fix as future work over the agent's cheaper alternatives, because a learned-dusk rule would break during a cloudy week.
- **What changed:** Two false "too dark" alerts in the soak are now explained and documented instead of counted as working detection. Real hardware showed something no lab-machine test could: a two-minute run never crosses a sunset, but a 48-hour soak in December crosses two.

## Episode 4 (Review of partner's work)

- **Session:** ⟨session id from transcripts/Ethan R/⟩, Dec 8, 09:26–09:28
- **Prompt:** In a fresh session, asked the agent to review Evan's commit `afbca92` ("moisture monitor sends time to water after 3 dry readings") against DESIGN.md's alert rules and mechanism-E restart behavior and CLAUDE.md's rules, with file:line findings ordered by severity, flagging which ones could change behavior during a child restart or the soak. Review only, no file changes.
- **What the agent did:** Built a copy of the commit (`make` and `make test` passed) and found nine issues. The three biggest are:
  1. Duplicate alerts after a restart. The "already alerted" flag is kept only in the child's memory, so every re-fork starts at 0 and, while the soil is dry, sends a second "time to water" for the same streak. Killing the child 10 times during a dry spell could produce 10 extra alerts.
  2. A crash loop fakes a dry streak. A new child takes a reading immediately on startup, and the parent re-forks after 1 s, 2 s, 4 s. One real dry reading plus two quick restarts makes "3 in a row" in about 3 seconds instead of 40 minutes.
  3. DESIGN.md promises a memory fallback that isn't there. The failure table says the last 2 readings are held in memory if storage writes fail, but the code keeps no readings in memory and checks stale records from the file instead, which could raise a false "time to water".

- **What I decided:** Findings 1 and 2 are the most important, because they're where my part (restarting the child) and Evan's part (once-per-streak alerts) meet. Neither of us would have seen them reviewing our own code. I agreed with the agent that the fix belongs in the child's alert logic, not in a slower backoff. None of these affected the soak, because the soil never went dry, so with the feature freeze in place I didn't change Evan's code.
- **What changed:** Unfortunately the review was done too late and there was little to no time between Evan's commit and when the soak had to start. As a result, the review got pushed back.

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
