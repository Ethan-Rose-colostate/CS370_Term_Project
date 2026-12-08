# PROMPTLOG: Ethan

The transcripts are in `transcripts/Ethan R/`. Times are local (Mountain).

## Episode 1 (Revised plan)

- **Session:** 6e6e6ed5, Oct 28, 11:07–11:24
- **Prompt:** Build the light reader, the ring storage layer (mechanism D), and a dump tool from the "Storage and data" section of DESIGN.md. Plan first.
- **What the agent did:** It read the repo before writing anything and came back with three questions. First, whose session this was, since the storage layer is Evan's area. Second, four places where my prompt and DESIGN.md disagreed (retention, I2C retries, read schedule, and what to do when a write fails). It also pointed out that since light is only read during the day, 2,160 slots would hold about 60 days of light data, not 30. Third, CLAUDE.md says a change is only done when build, test, and asan all pass, so it suggested adding a Makefile and unit tests.
- **What I decided:** I told it this was my session and that it could write `src/store/` with Evan reviewing it. I went with its suggestions on the four disagreements. I said no to the Makefile and tests for this milestone and had it compile with gcc directly.
- **What changed:** The plan got smaller: three pieces and a clean compile. The retention point went into the DESIGN.md changelog later (about 72 days once light reads were set to 8:00–18:00).

## Episode 2 (Rejected/modified diff)

- **Session:** 97744873, Nov 28, 08:12–08:19
- **Prompt:** Update DESIGN.md and the architecture diagram so the light monitor and parent process sections match the code. Don't change Evan's sections except where they mention light.
- **What the agent did:** It checked every number in the plan against the code, and most of it was right. It also noticed that Evan's storage section says records expire after 30 days, but the code never expires anything. The plan had two things I didn't ask for. It wanted to redo the storage box in the diagram, which is Evan's part and has nothing to do with light. It also planned to add a placeholder section for Evan in the changelog.
- **What I decided:** I approved the plan but left out the storage box change. When it started adding the Evan placeholder, I stopped it mid-edit and told it to only change my own lines and not leave notes for Evan.
- **What changed:** The storage box stayed the way Evan made it, and the changelog only has my changes. The 30-day expiry mismatch was left for Evan to fix in his own section.

## Episode 3 (Debugging with hardware feedback)

- **Session:** 90c7d961, Dec 8, 09:36–09:37
- **Prompt:** I gave the agent output from the 48-hour soak. `data/alerts.log` had a "too dark" alert at 17:11 on both Dec 6 and Dec 7, and the light readings showed bright through 16:11 and dark from 16:31 on both days. I asked why the alert fired, whether it was a bug or a design problem, and told it not to change any code because of the feature freeze.
- **What the agent did:** It walked through each reading in the code. The bright reading at 16:11 reset the streak, 16:31 and 16:51 were the first two dark readings, and 17:11 was the third, so the alert fired once. The 17:31 and 17:51 readings were still dark, but they didn't alert again because it only alerts once per streak. It said the code was doing exactly what DESIGN.md describes, and the problem is the design: the light window runs until 18:00, so any time it gets dark before about 17:20, the plant gets a "too dark" alert. Sunset in early December is around 16:35, so both alerts were just nightfall. It suggested calculating sunset on the device from the latitude and longitude and ending the alert window a little before it.
- **What I decided:** I didn't fix it because of the feature freeze; the soak and evaluation need to measure the code as it was frozen. I'm documenting it as a limitation in EVALUATION.md and as a changelog line in DESIGN.md. I chose the sunset calculation as the future fix over the agent's simpler options, because guessing dusk from past readings would break during a cloudy week.
- **What changed:** The two "too dark" alerts from the soak are explained as nightfall, not as the plant being shaded. Short test runs could never have shown this, since they never last through a sunset.

## Episode 4 (Review of partner's work)

- **Session:** 90c7d961, Dec 8, 09:26–09:28
- **Prompt:** In a new session, I asked the agent to review Evan's commit `afbca92` ("moisture monitor sends time to water after 3 dry readings") against the alert rules and restart behavior in DESIGN.md and the rules in CLAUDE.md. I asked for findings by file and line, most serious first, and which ones could matter during a restart or the soak. Review only, no changes.
- **What the agent did:** It built a copy of the commit (`make` and `make test` passed) and found nine issues. The three biggest:
  1. **Duplicate alerts after a restart.** The flag that says "already alerted" only lives in the child's memory, so every restarted child starts over at 0. If the soil is still dry, it sends a second "time to water" for the same dry spell.
  2. **Fast restarts can fake a dry streak.** A new child takes a reading as soon as it starts, and the parent restarts it after 1, 2, then 4 seconds. One real dry reading plus two quick restarts counts as "3 in a row" in about 3 seconds instead of 40 minutes.
  3. **DESIGN.md says something the code doesn't do.** The failure table says the last 2 readings are kept in memory if storage writes fail, but the code doesn't keep any readings in memory, so it would check old records instead.
- **What I decided:** Findings 1 and 2 matter most because they're where my part (restarting the child) and Evan's part (alerting once per dry spell) meet. I agreed with the agent that the fix belongs in the child's alert logic, not in slowing down the restarts. With the feature freeze I didn't change Evan's code.
- **What changed:** The review happened after the soak had already started, so there was no time to fix anything before it. The findings are recorded.

## Episode 5

- **Session:** f4eee56b, Nov 25, 07:28–07:31
- **Prompt:** Finish mechanism E in the parent (the fork was already done in c66c726): add a timestamp to every log line, restart the moisture child with a backoff when it dies, and replace the light heartbeat with an hourly parent heartbeat showing whether the child is alive and how much memory each process uses. Only change `src/light_main.c` and `src/log.c`.
- **What the agent did:** My first message got cut off partway through the restart step. Instead of guessing what the backoff limit should be, the agent said the message looked cut off and asked for the rest. Once I sent the full task, its plan asked me two things: whether to drop the fault and storage-error counters from the heartbeat (my list hadn't included them), and whether to add a compile-time option to make the heartbeat faster for testing. The plan also wrote each log line in one `write()` call, which fixed log lines from the parent and child getting mixed together in an earlier run.
- **What I decided:** I kept the counters, because the soak heartbeat has to show running event counts. I said yes to the test option, because otherwise the hourly heartbeat would never run during a short test.
- **What changed:** It went in as three separate commits (timestamps, restart, heartbeat). The heartbeat covers what the soak needs to log, and the one-write change fixed the mixed-up log lines.

## Episode 6

- **Session:** 97744873, Nov 28, 08:26–08:32
- **Prompt:** Build the Makefile (`make`, `test`, `asan`, `memcheck`), the status page, and the README.
- **What the agent did:** Its plan said the moisture monitor never sends an alert, so the page and README would only mention light alerts. That was true of the code that day, but Evan was building the moisture alert. After I approved, it wrote the Makefile while it was still in plan mode, caught the mistake itself, stopped, and asked again before committing.
- **What I decided:** I told it not to write anywhere that moisture never alerts. The status page shows every alert from either process, so Evan's would appear without changing the page. The README describes both alerts.
- **What changed:** The status page doesn't filter by sensor, so Evan's moisture alerts will appear on it with no code change. None fired during the soak, so that hasn't been seen on the page yet.

## Episode 7

- **Session:** 7168393b, Dec 7, 14:08–14:56
- **Prompt:** Write `tools/eval_restart.sh` for section 5a of EVALUATION.md: kill the moisture child 10 times, time how long each restart takes, then do the same with `--no-restart`.
- **What the agent did:** The first version worked, but the two modes ran for different amounts of time (418 s and 275 s), so the moisture counts couldn't be compared. After I asked for equal run times, the next run showed one missed light reading. The agent checked before trusting it and found the readings were evenly spaced, and the last one was due at the same moment the script stopped the program.
- **What I decided:** I had both modes run for the same 420 seconds and report moisture readings per minute. I also accepted its fix to leave out the last second of each run when counting.
- **What changed:** The comparison is now fair: in the test run on the lab machine, 4.43 moisture readings per minute with restart and 0.71 without, with no light readings missed in either mode. The Pi run uses the same script. Without that check, the report would have shown a missed light reading that never happened.

## Episode 8

- **Session:** 12f8b022, Dec 5, 17:38–17:41
- **Prompt:** Get everything ready for the Pi the next day: save alerts to `data/alerts.log` and show them on the status page with a 60-second refresh; build a soak launcher that keeps running after I log out, kills the child at 24 hours, and stops at 48 hours, plus a `soakcheck` summary; and write a Pi setup script.
- **What the agent did:** Before writing anything, it listed 10 problems my request would have caused. The important ones: the test option I asked for wouldn't compile for the moisture program, so it only used it on the light program; a 60-second refresh would send the phone's time on every reload and fill the log with clock warnings; showing the alerts file on top of the existing Notifications section would list every alert twice; two "LED" mentions in DESIGN.md were in Evan's section, which I'd said not to edit; and CLAUDE.md described `make soakcheck` differently than I did. It suggested leaving CLAUDE.md alone.
- **What I decided:** Check the phone's clock once per browser tab instead of on every refresh. Replace the old Notifications section with the new alerts list. Only edit my own lines in DESIGN.md and give Evan his two LED lines. Use the `M4:` prefix since this was for the soak. I didn't agree on CLAUDE.md: I had it update the `make soakcheck` line, because CLAUDE.md is our shared rulebook and it shouldn't disagree with the code.
- **What changed:** Four commits went in without the repeated clock warnings or the double alerts. The soak launcher started the 48-hour soak on the Pi the next day, and CLAUDE.md now matches the code.