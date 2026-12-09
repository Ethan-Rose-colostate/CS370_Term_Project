## Architecture

![Architecture](docs/architecture.svg)

At boot the light monitor calls `fork()` and the child execs the moisture program: the parent process is the light monitor and the child process is the moisture monitor, each single-threaded and sleeping on a 20-minute timer (`timerfd`). When the child's timer fires, it reads the moisture probe over SPI through an MCP3008 ADC (`/dev/spidev0.0`), day or night. If the reading is in the expected range, or out of range while either of the previous 2 readings was in range (treated as a one-off), it is stored. If it is the 3rd out-of-range reading in a row and the time is between 10 am and 6 pm, the child also saves a "time to water" alert to `data/alerts.log`, where it is shown on the LAN status page; it is never sent to the internet. In every case the value and its time are stored.

| Component | Job | Menu mechanism |
|---|---|---|
| Parent (light monitor) | Reads a photoresistor module's digital output on GPIO17 (`/dev/gpiochip0`) every 20 min between 8:00 and 18:00 only; each reading is bright (1) or dark (0) compared to the module's trimmer threshold. 3 dark readings in a row (fault records don't count and break the streak) mean "too dark", notified once per dark streak between 10:00 and 18:00. On `SIGCHLD` it logs the exit and re-forks the moisture child with backoff 1 s, 2 s, 4 s … up to 60 s, reset after 10 minutes of child uptime (`--no-restart` leaves the child dead). Writes an hourly heartbeat line: child liveness, RSS of both processes, light readings, faults, store errors, and restarts | E |
| Child (moisture monitor) | Reads moisture over SPI (MCP3008, `/dev/spidev0.0`), day and night, every 20 min; same check, notifies "time to water" 10 am–6 pm | E (isolated, so a water-damaged sensor can't stop light monitoring) |
| Storage layer (shared code) | One fixed-size ring file per sensor (30 days × 72 slots, 16 B records + CRC); if a record must be stored and no slot is free, the oldest is overwritten; append + `fsync` per record; reads the last 2 records for the check | D |

### Data-flow rates

| Flow | Rate / size |
|---|---|
| Sensor reads | Moisture: 1 per 20 min, day and night (72/day, 3 B each). Light: 1 per 20 min, 8:00–18:00 only (30/day, one bright/dark bit stored in a 2 B field) |
| Storage writes | 1 record (16 B, `fsync` each) per sensor read: moisture 72/day; light 30/day |
| Storage reads | Moisture: last 2 records (32 B), only when a reading is out of range. Light: the ring is scanned for the newest records on each dark reading |
| SD card writes | Moisture 1,152 B/day + light 480 B/day (~1.6 KB/day total) |
| SD card footprint | ~70 KB total, fixed (2 rings × 2,160 slots × 16 B) |
| Notifications | Moisture: at most 1 per 20 min, 10 am–6 pm only. Light: at most 1 "too dark" per dark streak, 10:00–18:00 only |
| `fork()` | Once at boot, again with backoff (1 s, 2 s, 4 s … max 60 s) whenever the child dies, unless started with `--no-restart` |

**Known gap:** nothing restarts the parent if it crashes; a small separate supervisor process is planned to cover this.

## Mechanism mapping

D: Custom storage layer

Component: the shared storage layer used by both processes. It keeps one fixed-size ring file per sensor (30 days × 72 slots), with 16-byte records that each carry a CRC, and it fsyncs after every record.

Justification: Our alert rule only fires after three out-of-range readings in a row, so every decision depends on the last two stored readings being present and correct. A device sitting on a windowsill gets bumped, unplugged, and power-cycled. If a power cut lost the history, a dry plant’s alert would be delayed by up to another hour. If it left a half-written record that read back as valid, it could send a false “water now,” and a plant owner who waters on a false alarm is overwatering, the exact failure we exist to prevent. That rules out a plain append file, hence a crash-consistent log with a CRC on every record and an fsync after each write. Because the device runs unattended for months, the file is a fixed-size ring: if a record must be stored and no slot is free, the oldest is overwritten, so the SD card can never fill.

E: Multi-process architecture with restart

Component: the program fork()s at boot. The parent process monitors light, and the child process monitors moisture. The parent receives SIGCHLD when the child exits, logs it, and forks a new child with backoff (1 s, 2 s, 4 s … up to 60 s, reset after 10 minutes of child uptime); `--no-restart` turns this off. The parent only notices the child exiting: a child that hangs without exiting is not detected.

Justification: The moisture probe sits in soil that the owner waters, so it’s the part most likely to short out or return garbage. Sunburn on a windowsill happens within hours, so light monitoring has to keep running when the moisture side fails. If both sensors ran in one process, one bad probe would silence the whole device, and plant owners would keep trusting a monitor that had stopped watching. Hence each sensor gets its own process, and the parent restarts the moisture child automatically, because plant owners aren’t watching a status page waiting to restart it themselves.

Known gap: if the parent itself crashes, nothing restarts it. A small separate supervisor process is planned to close this.

## Failure-mode table

| Component | What fails | How we detect it | What the system does | What the log shows |
|---|---|---|---|---|
| Moisture probe | Unplugged, or shorted by water | ADC reads at a rail (0–5 or 1018–1023) on 3 reads in a row | Store the reading with a fault flag. It is not traeted/counted as a real reading. The status page shows the sensor fault | `WARN moisture: raw=1023 at rail x3, sensor fault` |
| Light sensor | GPIO read error | The GPIO read on `/dev/gpiochip0` fails 3 times (retries 100 ms apart, reopening the line) | Store a fault record (not counted as dark), try again in 20 min. 3 fault records in a row log a sensor fault; the next good reading logs recovery. Child moisture monitoring is continued. An unplugged module can't be detected: the input still reads 0 or 1 | `2026-11-28 14:20 WARN light: sensor fault`, then `2026-11-28 15:20 INFO light: sensor recovered` |
| Child (moisture monitor) | Crashes or is killed | Parent receives `SIGCHLD`; `waitpid()` gives the exit status | Re-fork with backoff (1 s, 2 s, 4 s … max 60 s, reset after 10 min of uptime); not re-forked with `--no-restart`. Light monitoring keeps running | `2026-11-28 14:20 ERROR parent: child pid 812 died (signal 9), re-fork #2 in 2 s` |
| Parent (light monitor) | Crashes or is killed | Light readings stop appearing in storage, and the hourly heartbeat lines stop | Light monitoring stops; the child keeps monitoring moisture | No new light readings, and no heartbeat check lines after the crash |
| Storage | Power lost mid-write | On boot, every slot's CRC is checked | A slot with a bad CRC is treated as empty; at most the record being written is lost | `INFO store: light.ring slot 1407 bad CRC, discarded` |
| Storage | SD write fails (`write()`/`fsync()` returns an error) | Return value checked on every call | Keep running; the reading is lost (it is not held in memory); the next reading tries again | `ERROR store: moisture.ring fsync failed (errno=5)`, then `WARN moisture: reading not stored (raw=N fault=0)` |
| System clock | Wrong clock after power cut | When the status page is opened from a phone, the device clock is checked against the phone's clock (off by more than 2 minutes) | Keep taking and logging measurements, and log a clock warning. Stored timestamps are not corrected | `WARN clock: inaccurate needs correction` |

## Storage and data

**What is stored:** every sensor reading and the time it was taken, in independent light/mositure files.

**Rate:** moisture 1 record every 20 min, day and night (72/day). Light 1 record every 20 min between 8:00 and 18:00 only (30/day). About 1.6 KB/day total.

**Format:** fixed-size 16-byte binary records: sequence number (4 B), timestamp (4 B), reading (2 B), fault flag (1 B), unused (1 B), CRC32 (4 B).

**Retention:** 30 days (72 slots × 30 days per sensor, about 70 KB total, fixed). Light only fills 30 slots a day (3 readings per hour for 10 hours), so its 2,160 slots hold about 72 days of light data. If a record must be stored and no slot is free, the oldest is overwritten. The SD card can never fill.

**Power loss mid-write:** each record is `fsync`ed as soon as it is written. On boot, every record's CRC is checked, and any record with a bad CRC is treated as empty. At most the one record being written when power died is lost.

## Constraints and substitutions

| Ideal | What we're using | What the gap costs |
|---|---|---|
| PAR (quantum) light sensor, about $300, measures the light plants actually use | Photoresistor module, about $2 | It only knows bright vs dark at one threshold (set by the module's trimmer), so only "too dark" can be detected, not too much light or how much light the plant gets |
| Calibrated soil moisture sensor, $100+ | Capacitive probe + MCP3008 ADC, about $8 | Readings are relative and change with soil type and pot. We compare against an expected range, not an absolute moisture level |
| Battery-backed clock (RTC) | No clock battery; the clock is checked against the owner's phone | After a power cut, timestamps can be wrong. When the phone opens the status page, the wrong clock is detected and a warning is logged, but stored timestamps are not corrected |
| Push notifications to the owner's phone from anywhere | Alerts saved to `data/alerts.log` on the drive and shown on the LAN status page; no LED, no phone push | The owner only sees alerts when at home or on the same network |
| Waterproof enclosure | Electronics kept above the soil line | Water can still reach the electronics; probe failures are handled in the failure-mode table |
| Months of real dry-out cycles to test with | A few real cycles, plus test builds with scripted readings and short intervals | No recorded data was replayed. Scripted readings are labeled as a test build in the report. The 48-hour soak and the demo use live sensors |

**Narrowed claim:** for one plant in one pot, the device alerts when moisture has been out of the expected range, or light has been dark, for 3 readings in a row (40 minutes), between 10 am and 6 pm.

## Evaluation plan

| Measurement | Method | Target |
|---|---|---|
| Read-to-storage time | Timestamp before each sensor read and after its `fsync`, for every reading in the 48-hour soak (~250 readings), once idle and once under `stress-ng` CPU load | 99% under 50 ms, both idle and loaded |
| Notification time | Time from storing the 3rd bad reading to the notification appearing | Under 1 s |
| CPU and memory per process | Hourly heartbeat lines over the 48-hour soak | Each process under 1% CPU; memory grows less than 100 KB over 48 h |
| Domain: dry-out detection | Let the pot dry out 5 times; check the soil by hand every hour and write down when it is dry | "Time to water" within 1 h of the soil being dry by hand, all 5 times; 0 false water alerts |
| Domain: one-off filtering | Shade the light sensor or splash the probe for a single reading, 10 times | 0 notifications |
| Fault: moisture probe unplugged | Unplug it for 1 hour | "Moisture sensor fault" shown; no "time to water"; light keeps working |
| Fault: light sensor unplugged | Unplug it for 1 hour | Not detected (the input still reads 0 or 1); recorded as a known limitation; moisture keeps working |
| Fault: child killed | `kill -9` the moisture process 10 times | Re-forked every time; 0 light readings missed |
| Fault: parent killed | `kill -9` the light process | Child keeps storing moisture readings; light readings and heartbeats stop |
| Fault: power cut | Pull the power 10 times, including during writes | 0 bad records read back; at most 1 record lost per cut |
| Fault: SD write fails | Make the data file read-only | Error logged; the reading is lost and the next reading tries again |
| Fault: clock wrong | Pull the power for 1 hour, then open the status page from a phone | Clock warning logged; stored timestamps unchanged. |
| D comparison | Repeat the 10 power cuts with `fsync` turned off | Report bad and lost records with vs without `fsync` |
| E comparison | Run both sensors in one process and crash the moisture side 10 times | Report light readings missed: one process vs two |

## Ownership map

| Partner | Owns |
|---|---|
| Ethan | Light monitor (parent process), `fork()` and child restart (E), light sensor wiring |
| Evan | Moisture monitor (child process), storage layer (D), moisture probe and ADC wiring |
| Shared | Notifications and status page, evaluation runs |

Each partner reviews every change to the other's parts.

## AI-use plan

**What we use Claude Code for:** planning each part before writing it, we plan to work with claude to make these plans. We also expect claude to write the code and implement withn supervison

**What we don't use it for:** anything in the running product. The device makes no AI or cloud calls and contains no pretrained models

**How the boundary is visible in the repo:** the only network code in the product is the LAN status page. No other file opens a network connection. This was no outside calls or connections are made to any AI.

## Changelog (what M2 got wrong)

- The BH1750 lux sensor on I2C was replaced by a photoresistor module's digital output on GPIO17 (bright or dark only).
- Sunrise-to-sunset reading was replaced by fixed hours, 8:00–18:00.
- The "too high / too low" light alerts were replaced by "too dark" only (3 dark readings in a row, once per dark streak, 10:00–18:00).
- Hang detection was dropped: the parent only notices the moisture child exiting (`SIGCHLD`), not hanging.
- Light retention is about 72 days, not 30 (30 readings a day across 2,160 slots).
- LED alert dropped; alerts are saved to data/alerts.log instead.
- The 10:00–18:00 "too dark" alert window runs past sunset in winter: the soak sent "too dark" at 17:11 on Dec 6 and Dec 7, which was just nightfall. Not changed because of the feature freeze; the planned fix is to calculate sunset from the device's latitude and longitude and end the alert window a little before it (see EVALUATION.md §6).
- Storage has no 30-day expiry: the ring overwrites the oldest slot when it is full, and slots are never cleared or marked free.
- A failed write is not held in memory: the error is logged, that reading is lost, and the next reading tries again (EVALUATION.md row 6).
- No recorded data was replayed: the soak used live sensors, and accuracy and restart tests used test builds with scripted readings.
