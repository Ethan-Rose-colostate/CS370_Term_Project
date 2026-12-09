# Evaluation

## System under test [SHARED]

| Item | Value |
|---|---|
| Commit | `afbca92` (last change to `src/`) |
| Hardware | Raspberry Pi 4 Model B, 2 GB |
| OS | Raspberry Pi OS 2026-10-06 |
| Light sensor | LM393 photoresistor module, digital output on GPIO17 (`/dev/gpiochip0`) |
| Moisture sensor | AITRIP capacitive probe through an MCP3008 ADC, SPI0 CE0 channel 0 (`/dev/spidev0.0`) |

Key for result labels:

| Label | Meaning |
|---|---|
| Pi | Measured on the Pi 4 above |
| Pi, test build | Measured on the Pi 4 above, running a test build |
| atlanta | Measured on atlanta, not on the Pi |

## 1. Timing: sample to durable storage [ETHAN, moisture rows EVAN]

| Sensor | Load | Readings | p50 | p90 | p99 | max |
|---|---|---|---|---|---|---|
| light | idle | 301 | 0.49 ms | 0.54 ms | 0.69 ms | 0.82 ms |
| light | loaded | 301 | 0.23 ms | 1.83 ms | 2.34 ms | 9.42 ms |
| moisture | idle | 301 | 0.56 ms | 0.60 ms | 0.76 ms | 0.93 ms |
| moisture | loaded | 301 | 0.29 ms | 3.44 ms | 4.15 ms | 7.89 ms |

Pi, test build (`-i 1`), about 5 minutes per load, measured with `strace` from the start of the sensor read to the end of the ring `fsync`. "Loaded" ran `stress-ng` on all cores. The loaded p50 is lower than idle, likely because the CPU stays at full clock speed under load. The load shows up in the tail: p90 to max is 3–10× higher. Raw data: `pi-results/eval/timing/2026-12-08_155429/`. These runs kept the ring files in `/tmp`, which is a RAM disk (tmpfs) on this OS, so the times leave out the flash drive's `fsync` cost. §5b measured that cost on the flash drive: about 7 ms at p50 and 16 ms at worst, so sample to durable storage on the deployed drive is roughly 7–17 ms.

### Notification time

| Alert | Trials | p50 | p90 | p99 | max |
|---|---|---|---|---|---|
| light "too dark" | 12 | < 1 min | < 1 min | < 1 min | < 1 min |

Light: 10 alerts from §3a (Pi, test build) and 2 from the soak (Pi). Each alert was saved in the same loop pass as the 3rd dark reading, and every one has the same minute stamp as that reading. Logs are stamped to the minute, so time under a minute was not measured.

## 2. Resource footprint [SHARED]

### Steady state

| Process | Load | CPU time / elapsed | RSS |
|---|---|---|---|
| parent | idle | < 0.02% (0.00 s in 60 s) | 1540 kB |
| parent | loaded | < 0.02% (0.00 s in 60 s) | 1540 kB |
| child | idle | < 0.02% (0.00 s in 60 s) | 1532 kB |
| child | loaded | < 0.02% (0.00 s in 60 s) | 1528 kB |

Pi, deployed interval (`-i 1200`), 60 s per load, "loaded" under `stress-ng` on all cores. CPU time is read from `/proc/<pid>/stat` in 0.01 s ticks, and neither process used even one tick, so CPU use was under 0.02%. RSS did not change during either run and matches the soak (Figure 1).

### 48-hour soak

| Process | RSS start | RSS 24 h | RSS end | RSS max | CPU over 48 h |
|---|---|---|---|---|---|
| parent | 1520 kB | 1520 kB | 1520 kB | 1520 kB | not recorded |
| original child | 1532 kB | 1532 kB (killed) | n/a | 1532 kB | not recorded |
| replacement child | 1528 kB | n/a | 1528 kB | 1528 kB | not recorded |

![Figure 1: RSS over the 48-hour soak](docs/figure1_rss.png)

Figure 1: RSS of both processes at each hourly status entry (Pi, `pi-results/soak/2026-12-06_1231/rss.csv`). Both lines are flat. The child drops 4 kB at 24 h, when the killed child was replaced by a new one. The soak logged RSS only, not CPU time; CPU is measured in the steady-state table.

### Proof of the 48-hour soak

Pi. Started 2026-12-06 12:31 and stopped 2026-12-08 12:31 (48 h 0 min). The parent logged 48 hourly status entries with no gap over 65 min. The moisture child was killed with `kill -9` at 24 h. The parent logged `ERROR parent: child pid 1803 died (signal 9), re-fork #1 in 1 s` and started pid 3623 within the same minute. At the end both processes got SIGTERM and exited 0, and the child was collected with status 0. RSS never grew. Raw data: `pi-results/soak/2026-12-06_1231/` (`plant.log`, `summary.txt`, `rss.csv`, `faults.txt`).

## 3. Domain metric: detection accuracy [SHARED]

### 3a. Light "too dark" [ETHAN]

| Sequence | Tests | Expected | Actual | False | Missed |
|---|---|---|---|---|---|
| BDB | 5 | 0 | 0 | 0 | 0 |
| BDDB | 5 | 0 | 0 | 0 | 0 |
| BDDDB | 5 | 5 | 5 | 0 | 0 |
| BDDDDDDDB | 5 | 5 | 5 | 0 | 0 |
| BDDFDDB | 5 | 0 | 0 | 0 | 0 |

Pi, test build. Readings were fed from a script (B = bright, D = dark, F = fault), and each sequence ran 5 times. There were no false or missed alerts. A long dark run alerts only once, and a fault in the middle breaks the streak. Raw data: `pi-results/eval/light_accuracy/2026-12-08_163147/`.

## 4. Fault-injection results [SHARED]

| # | Failure mode | Owner | Injected | What the system did | Where |
|---|---|---|---|---|---|
| 1 | Moisture probe unplugged, or shorted by water | EVAN | Not injected | Not tested (see §6) | n/a |
| 2 | Light sensor GPIO read error | ETHAN | `chmod 000 /dev/gpiochip0` before start, restored after | Each read failed 3 times and stored a fault record. After 3 fault records it logged `WARN light: sensor fault`, and after access came back it logged `INFO light: sensor recovered`. Moisture readings kept going. | `pi-results/eval/faults/row2b.log` |
| 3 | Child (moisture monitor) crashes or is killed | ETHAN | `kill -9` at 24 h in the soak, plus 10 kills in §5a | Re-forked every time, with no light readings missed | soak `plant.log` line 164; §5a |
| 4 | Parent (light monitor) crashes or is killed | ETHAN | `kill -9` the light process | Light readings and status entries stopped. The child kept storing moisture readings until it was stopped. | `pi-results/eval/faults/row5.log` |
| 5 | Storage: power lost mid-write | EVAN | `kill -9` at a random point 20 times, then one record overwritten with junk to simulate a torn write | Every restart reopened the ring with 0 bad records and nothing logged as stored was missing. The junk record failed its CRC and was thrown out (108 valid, 1 bad); a bad record was never read as valid. | `eval/storage/2026-12-08_193338/row5/` on the Pi (not in the repo) |
| 6 | Storage: SD write fails | EVAN | `strace` made every `fsync` after the 4th fail with EIO | Logged `ERROR store: moisture.ring fsync failed (errno=5)` and `WARN moisture: reading not stored` for each of 14 readings, kept taking readings, and exited 0 on SIGTERM. The failed readings were not kept anywhere. | `eval/storage/2026-12-08_193338/row6/` on the Pi (not in the repo) |
| 7 | System clock wrong after power cut | SHARED | Status page clock check given a phone time more than 2 min off the Pi's clock | Logged `WARN clock: inaccurate needs correction`. Readings kept going, and stored times were not changed. | `pi-results/eval/faults/row8.log` |

### 4.1 Moisture probe unplugged, or shorted by water [EVAN]

Not injected; see §6.

### 4.2 Light sensor GPIO read error [ETHAN]

```
2026-12-08 16:26 WARN light: open /dev/gpiochip0 failed (errno=13)
2026-12-08 16:26 WARN light: gpio read failed x3 (errno=13), skipped
2026-12-08 16:26 INFO light: bright=0 fault=1
2026-12-08 16:26 WARN light: sensor fault
2026-12-08 16:26 INFO light: sensor recovered
```

The first try (`row2.log`) changed permissions after start, which had no effect because the device was already open. Blocking it before start worked.

### 4.3 Child (moisture monitor) crashes or is killed [ETHAN]

From the soak, at 24 h:

```
2026-12-07 12:31 INFO parent: heartbeat: child pid 1803 alive, rss parent=1520 kB child=1532 kB, light readings=31 faults=0 store_errors=0, restarts=0
2026-12-07 12:31 ERROR parent: child pid 1803 died (signal 9), re-fork #1 in 1 s
2026-12-07 12:31 INFO parent: started moisture child pid 3623
2026-12-07 12:31 INFO store: moisture.ring opened: 73 valid, 0 bad, next slot 73 seq 74
```

The new child reopened the ring and continued from record 74, so no stored moisture readings were lost. All 10 kills in §5a were also re-forked on schedule.

### 4.4 Parent (light monitor) crashes or is killed [ETHAN]

```
2026-12-08 16:23 INFO light: bright=1 fault=0
2026-12-08 16:23 INFO moisture: raw=500 fault=0
2026-12-08 16:23 INFO moisture: raw=500 fault=0
2026-12-08 16:23 INFO moisture: raw=499 fault=0
2026-12-08 16:23 INFO moisture: signal 15, exiting
2026-12-08 16:23 INFO moisture: exit 0
```

After the parent was killed, no more light readings were logged, while the child kept reading moisture until it was stopped with SIGTERM. Nothing restarts the parent (see §6).

### 4.5 Storage: power lost mid-write [EVAN]

Pi, ring on the flash drive. 20 rounds of `kill -9` at a random point 1–3 s into a run, each followed by a restart on the same ring; round 20 reopened with 106 valid, 0 bad. Then one record was overwritten with junk using `dd`:

```
ringdump before / after dd:  109 valid, 0 bad / 108 valid, 1 bad
restart opened:              108 valid, 1 bad
bad CRC ever read as valid:  no
```

`kill -9` stops the process but keeps the page cache, so it tests a crash, not a real power cut. The junk record stands in for a half-written record after a power cut.

### 4.6 Storage: SD write fails [EVAN]

Pi, 15 s run with every `fsync` after the 4th failing with EIO (injected with `strace`):

```
14x ERROR store: moisture.ring fsync failed (errno=5)
14x WARN moisture: reading not stored (raw=N fault=0)
```

The program kept running and logged 16 readings; 14 were not stored, and the ring held 3 records afterwards. It exited 0 on SIGTERM.

### 4.7 System clock wrong after power cut [SHARED]

```
2026-12-08 16:23 WARN clock: inaccurate needs correction
```

The warning is logged, readings continue, and the system clock and stored timestamps are not changed.

## 5. Mechanism comparisons [SHARED]

### 5a. E: restart vs --no-restart [ETHAN]

| Kill # | Re-fork after (s) | Expected backoff |
|---|---|---|
| 1 | 1.04 | 1 |
| 2 | 2.04 | 2 |
| 3 | 4.04 | 4 |
| 4 | 8.02 | 8 |
| 5 | 16.03 | 16 |
| 6 | 32.05 | 32 |
| 7 | 60.03 | 60 |
| 8 | 60.04 | 60 |
| 9 | 60.02 | 60 |
| 10 | 60.03 | 60 |

| Mode | Moisture stored | Light stored | Light missed |
|---|---|---|---|
| restart | 31 | 84 | 0 |
| --no-restart | 5 | 84 | 0 |

Pi, test build (`-i 5`), 420 s per mode. With restart on, every kill was re-forked within 0.05 s of its backoff time. With `--no-restart`, the child stayed dead after the first kill, so moisture stopped at 5 readings. Light monitoring was unaffected in both modes. Raw data: `pi-results/eval/restart/2026-12-08_160431/`.

### 5b. D: fsync vs no fsync [EVAN]

| Mode | Records stored | Write + fsync p50 | p90 | max |
|---|---|---|---|---|
| fsync | 61 | 7.17 ms | 10.93 ms | 16.33 ms |
| no fsync | 61 | 0.11 ms | 5.22 ms | 8.18 ms |

Pi, ring on the flash drive, `-i 1` for 60 s each under `strace -T`; "no fsync" used `strace -e inject=fsync:retval=0` so `src/` was not changed. `fsync` costs about 7 ms per reading, which is nothing next to a 20-minute reading interval. Without it, most writes return at once, but some still take up to 8 ms when the kernel flushes on its own. A `kill -9` mid-run lost nothing in either mode (35 of 35 and 39 of 39 logged records found on restart), because the page cache survives a killed process; only a power cut would show the difference, and that was not tested. Raw data: `eval/storage/2026-12-08_193338/` on the Pi (not in the repo).

## 6. Limitations [SHARED]

- Dusk alert: the soak logged `NOTIFY light: too dark` at 17:11 on both days. That's normal sunset, not a problem for the plant. The planned fix is to calculate sunset from the device's latitude and longitude and end the alert window a little before it.
- A hung child isn't detected, only one that exits. Hang detection was dropped.
- Nothing restarts a dead parent, so light monitoring stops until a person restarts it (row 4).
- The clock is only flagged, and stored timestamps are never corrected (row 7).
- From the review of the moisture alert: the "notified" flag lives only in memory, so a restart can send a duplicate alert. Fast restarts (1, 2, 4 s) can also fake a 3-reading dry streak in about 3 s.
- Moisture alert accuracy was not measured separately; the "time to water" rule uses the same 3-in-a-row logic as the light alert measured in §3a, and alerts only fire 10:00–18:00.
- Moisture probe unplugged or in water (row 1) was not injected; the rail-value fault check is in the code but was not tested on the Pi.
- No real power cut was tested; row 5 and §5b use `kill -9` and a junk record instead.
- When a write fails, the reading is lost; it is not held in memory and retried (row 6).
- Accuracy and restart tests used a test build with scripted readings and short intervals, not the 20-minute deployed timing.
