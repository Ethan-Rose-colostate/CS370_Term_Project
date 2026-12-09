# PROMPTLOG: Evan

The transcripts are in `transcripts/Evan H/`. Times are local (Mountain).

## Episode 1 (Revised plan)

- **Session:** 8b9120da, Dec 6, 11:03–11:06
- **Prompt:** Add the "time to water" alert to the moisture monitor. The README already said the moisture monitor sends it, but `moisture_main.c` only read, stored, and flagged faults.
- **What the agent did:** It followed the CLAUDE.md rule and wrote a plan before any code. The plan copied how Ethan's `too_dark()` works so both sensors behave the same: a reading above a threshold counts as dry, the last 3 records are read back from the ring file instead of kept in memory, the alert only goes out 10:00–18:00, and it fires once per dry streak. It picked 700 as the threshold from my calibration that morning (about 835 in dry air, about 355 in water). It also said Ethan should review it because he reviews my parts.
- **What I decided:** I approved the plan as written, with 700 as a starting threshold to tune in real soil.
- **What changed:** It became commit `afbca92`, changing only `src/moisture_main.c`.

## Episode 2 (Rejected/modified diff)

- **Session:** 8b9120da, Dec 6, 11:05–11:06
- **Prompt:** Same task as Episode 1, after I approved the plan.
- **What the agent did:** The Pi wasn't available, so it tested with a fake sensor that fed in a script of readings. The first version alerted correctly, but the test showed a single 1023 reading counted as "dry." 1023 is the rail value an unplugged or shorted probe gives, and the code only flags it as a fault after 3 in a row. So an unplugged probe could have sent a false "time to water," which our evaluation plan says must never happen. It changed the diff so rail readings never count as dry and don't reset the streak, reran the test, and reran `make`, `make asan`, and `make test`.
- **What I decided:** I kept the modified version.
- **What changed:** The rail fix is in `afbca92`. Ethan's review later (his Episode 4) found two more problems in this same diff that our testing didn't catch, both from restarts: the "already alerted" flag only lives in memory, so a restarted child can alert twice for one dry spell, and fast restarts can make 3 dry readings in a few seconds. Because of the feature freeze, they're recorded but not fixed.

## Episode 3 (Debugging with hardware feedback)

- **Session:** 8b9120da, Dec 6, 09:21–09:45
- **Prompt:** After rebuilding the MCP3008 wiring one stage at a time, the chip test (CH0 jumpered to 3.3 V) read `raw=0`. I told the agent and then pasted the log.
- **What the agent did:** At first it went through power, wiring, and the chip's label, and said that if everything checked out, the chip was probably damaged from earlier wiring mistakes. When I pasted the full output, it saw `spi open /dev/spidev0.0 failed (errno=2)`, which means SPI was turned off. I had reflashed the Pi's drive in October and SPI never got turned back on.
- **What I decided:** I turned SPI on with `raspi-config` and rebooted instead of buying a new chip.
- **What changed:** The same chip then read 1023 on the 3.3 V rail and 0 on ground. The chip was never broken. The real log was what solved it, not my description of the problem.

## Episode 4 (Review of partner's work)

- **Session:** _TODO: fill in if I review Ethan's code_
- **Prompt:**
- **What the agent did:**
- **What I decided:**
- **What changed:**

## Episode 5

- **Session:** 8b9120da, Oct 28, 13:13–13:48
- **Prompt:** I gave the agent our GitHub repo and asked it to change the light code to work with the sensor we actually had.
- **What the agent did:** It read `light_main.c` and found it was written for a BH1750 lux sensor over I2C. Our sensor was an LM393 photoresistor module that only has a digital on/off output, so the code could never read it. It rewrote only the sensor-reading part to read GPIO17 through `/dev/gpiochip0` and kept the timer, retries, fault records, and storage the same. It also pointed out that light is Ethan's part, that we'd lose the lux "too high/too low" range, that an unplugged module can't be detected anymore, and that DESIGN.md would need updating.
- **What I decided:** I went ahead with the change so we could test with the hardware we had, and committed it.
- **What changed:** Commit `06e8616`. The Pi logged `bright=1/0` as I covered the sensor and the readings showed up in `ringdump`. The README now describes the LM393 module on GPIO17.

## Episode 6

- **Session:** 8b9120da, Dec 6, 09:50–10:05
- **Prompt:** I put the moisture probe in water and told the agent it smelled like something was burning and the reading went up instead of down.
- **What the agent did:** It told me to unplug the Pi right away before anything else, then find which part was hot. When I said it was the moisture probe, it said the probe was shorted, either from VCC/GND being swapped or from water reaching the electronics above the white line, and that I should replace it rather than reuse it. It had me run the chip test again with the probe disconnected to make sure the MCP3008 survived.
- **What I decided:** I replaced the probe and wired it by the labels on the board instead of the wire colors.
- **What changed:** The new probe read about 835 in dry air and about 355 in water, with a fast clean drop. Those became the calibration points for the threshold in Episode 1. While testing, I also found the light sensor's DO wire wasn't plugged in, which explained the "too dark" alerts from earlier that morning.

## Episode 7

- **Session:** 8b9120da, Oct 27, 21:23–21:49
- **Prompt:** The light sensor and the MCP3008 both weren't working, and the agent kept giving me header pin positions like "inner row, 6th pin."
- **What the agent did:** When I sent a photo of the header, it pointed out that nothing was plugged into the power end. I asked if "inner row" meant the row closer to the middle of the board, and it said yes. I realized I'd been using the wrong row the entire time, including for the light sensor tests. It gave me a full pin map and warned that two of the outer pins are 5 V.
- **What I decided:** I pulled every wire off and rewired from the map.
- **What changed:** The light sensor's power LED came on for the first time. Before that, the agent had told me the light module was probably faulty, but it was my wiring. This is why I later rebuilt the moisture wiring in stages with a test after each one.

## Episode 8

- **Session:** 8b9120da, Dec 6, 09:01–09:04
- **Prompt:** I pasted the log from running the light monitor. It kept saying `exec build/moisture failed (errno=2)` and restarting the child.
- **What the agent did:** It pulled the latest repo and saw that Ethan had added a Makefile and made the light program start `build/moisture` as its child. I had only built the light program by hand with gcc, so the moisture program didn't exist. It also pointed out the light side was already working.
- **What I decided:** I used `make` and ran `build/light` like the README says.
- **What changed:** Both processes ran together, and the restart loop stopped.
