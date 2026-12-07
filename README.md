# Plant Monitor

A Raspberry Pi watches one potted plant. A parent process monitors light and
forks a child process that monitors soil moisture. Every reading is stored in a
crash-safe ring file per sensor, and alerts are saved to `data/alerts.log` on
the drive and shown on a status page served on the local network. There is no
LED and no phone push. Nothing talks to the internet.

- **Light:** an LM393 photoresistor module's digital output on GPIO17, read
  every 20 minutes between 8:00 and 18:00 local time. Each reading is bright (1)
  or dark (0) compared to the threshold set by the module's trimmer.
- **Moisture:** a capacitive probe read through an MCP3008 ADC (channel 0) on
  SPI0 CE0, every 20 minutes, day and night. Each reading is the raw 10-bit
  value (0–1023). The probe reads higher when the soil is drier.
- **Alerts:** `too dark` (light) and `time to water` (moisture), each after 3
  out-of-range readings in a row, once per streak, between 10:00 and 18:00.
  Each alert is appended to `data/alerts.log` as one timestamped line, e.g.
  `2026-12-06 10:20 light: too dark`, and `fsync`ed. Both monitors save alerts
  through `notify_alert()` in `src/log.c`: the light monitor calls
  `notify_alert("light", "too dark")`, and the moisture monitor reports
  `time to water` with `notify_alert("moisture", "time to water")`.
- **Restart:** if the moisture child dies, the parent re-forks it with backoff
  (1 s, 2 s, 4 s … up to 60 s, reset after 10 minutes of uptime).

The steps below take a clean Raspberry Pi OS install to the running system.

## 1. Hardware

- Raspberry Pi 4 Model B (2 GB) running Raspberry Pi OS
- LM393 photoresistor module, 3 pins: VCC, GND, DO
- AITRIP capacitive soil moisture sensor (analog output)
- MCP3008 10-bit ADC (DIP-16)
- Breadboard and jumper wires

## 2. Wiring

> **Confirm against the actual wiring.** Our partner wired the hardware; check
> each connection below against the board before powering on.

Everything runs from **3.3 V**. Do not power the light module from 5 V: its DO
pin connects directly to a GPIO pin, and GPIO pins are not 5 V tolerant.

Pi pin numbers are physical header pins. Run `pinout` on the Pi to print a map
of the header.

**Light: LM393 photoresistor module**

| Module pin | Pi pin |
|---|---|
| VCC | pin 1 (3.3 V) |
| GND | pin 6 (GND) |
| DO | pin 11 (GPIO17) |

**MCP3008 ADC on SPI0, CE0**

| MCP3008 pin | Connects to |
|---|---|
| 16 VDD | Pi pin 17 (3.3 V) |
| 15 VREF | Pi pin 17 (3.3 V) |
| 14 AGND | Pi pin 25 (GND) |
| 13 CLK | Pi pin 23 (GPIO11, SCLK) |
| 12 DOUT | Pi pin 21 (GPIO9, MISO) |
| 11 DIN | Pi pin 19 (GPIO10, MOSI) |
| 10 CS/SHDN | Pi pin 24 (GPIO8, CE0) |
| 9 DGND | Pi pin 25 (GND) |
| 1 CH0 | moisture sensor AOUT |

**Moisture: AITRIP capacitive sensor**

| Sensor pin | Connects to |
|---|---|
| VCC | 3.3 V (Pi pin 17, shared with the MCP3008) |
| GND | GND (Pi pin 25, shared with the MCP3008) |
| AOUT | MCP3008 pin 1 (CH0) |

Keep the electronics above the soil line; only the probe goes in the pot.

## 3. Set up the Pi

On a fresh Raspberry Pi OS Lite, copy or clone the repository onto the Pi, then
from the repository root run the setup script twice:

```sh
sh tools/setup_pi.sh     # 1st run: installs packages, enables SPI
sudo reboot
sh tools/setup_pi.sh     # 2nd run: checks, builds, tests
```

The script stops with a `SETUP FAILED: ...` message at the first problem. It:

1. installs `gcc make python3 valgrind git` with `apt-get` (uses `sudo`);
2. enables SPI with `raspi-config nonint do_spi 0`. If SPI was off, it tells
   you to reboot and run it again, and stops there;
3. checks that `/dev/gpiochip0` and `/dev/spidev0.0` exist;
4. prints the date and time zone, and stops unless the time zone is
   `America/Denver`. The light read window (8:00–18:00) and the alert window
   (10:00–18:00) use local time. To fix it:
   `sudo timedatectl set-timezone America/Denver`, then run the script again;
5. runs `make` and `make test`;
6. creates `data/`.

If a program later can't open `/dev/gpiochip0` or `/dev/spidev0.0`, check
`groups` includes `gpio` and `spi`; if not, run
`sudo usermod -aG gpio,spi $USER`, then log out and back in.

## 4. Build

`tools/setup_pi.sh` already did this. To rebuild after a change, from the
repository root:

```sh
make            # builds build/light, build/moisture, build/ringdump
mkdir -p data   # the ring files live here
```

## 5. Start the system

Run these from the repository root. The programs use relative paths:
`build/moisture` for the child and `data/` for the ring files.

```sh
build/light 2>>plant.log &
```

That one command starts everything. `build/light` is the light monitor, and it
forks and runs `build/moisture` itself, so do not start the moisture program
separately. Both processes log to stderr, so both append to `plant.log`. Each
line is timestamped to the minute:

```
2026-11-28 14:20 INFO light: bright=1 fault=0
2026-11-28 14:20 INFO moisture: raw=512 fault=0
2026-11-28 15:00 INFO parent: heartbeat: child pid 812 alive, rss parent=1234 kB child=1100 kB, light readings=3 faults=0 store_errors=0, restarts=0
```

To keep it running after you log out, start it with
`nohup build/light >/dev/null 2>>plant.log &` instead.

Options for `build/light` (see `build/light -h`):

| Option | Meaning |
|---|---|
| `-i SECONDS` | read interval, 1–1200 (default 1200 = 20 min); passed on to the moisture child |
| `-f FILE` | light ring file (default `data/light.ring`) |
| `-m PROGRAM` | moisture program to run as the child (default `build/moisture`) |
| `--no-restart` | leave the child dead if it exits |

What to expect in the log:

- Each light reading: `INFO light: bright=<0|1> fault=<0|1>`. Outside 8:00–18:00
  no light readings are taken, and the log says `readings paused`.
- Each moisture reading: `INFO moisture: raw=<0-1023> fault=<0|1>`.
- Alerts: `NOTIFY light: too dark` and `NOTIFY moisture: time to water`. The
  same alert is also appended to `data/alerts.log` (see below). If that file
  can't be written, `ERROR alert: ...` is logged with the errno.
- A light sensor fault: 3 failed GPIO reads in a row log
  `WARN light: sensor fault`, and `INFO light: sensor recovered` when a read
  succeeds again. An unplugged light module can't be detected, because the
  input still reads 0 or 1.
- A moisture sensor fault: 3 readings in a row at a rail (≤ 5 or ≥ 1018) log
  `WARN moisture: raw=<n> at rail x3, sensor fault`.
- A child restart: `ERROR parent: child pid <n> died (...), re-fork #<k> in <s> s`.
- Both processes write a heartbeat line every hour.

## 6. Start the status page

In a second terminal, from the repository root:

```sh
python3 ui/status.py --log plant.log &
```

Find the Pi's address with `hostname -I`, then open `http://<that address>:8080/`
from a phone or laptop on the same network. The page reloads itself every 60
seconds and shows:

- at the top, the last 20 alerts from `data/alerts.log`, newest first;
- the latest light and moisture readings, with their times and whether each was
  a fault;
- the most recent WARN lines from `plant.log`.

The first time the page loads in a browser tab, it sends the phone's clock to
the Pi (the 60-second reloads don't repeat the check). If the two differ by
more than 2 minutes, the status page appends
`WARN clock: inaccurate needs correction` to `plant.log`. It never changes the
system clock or any stored readings.

The page only answers clients on private, loopback, or link-local addresses,
and it makes no outbound connections.

| Option | Default |
|---|---|
| `--log FILE` | `plant.log` |
| `--port N` | `8080` |
| `--bind ADDR` | `0.0.0.0` |
| `--data DIR` | `data` (ring files and `alerts.log`) |
| `--ringdump PROGRAM` | `build/ringdump` |

## 7. Read the stored data

Each sensor has a fixed-size ring file: `data/light.ring` and
`data/moisture.ring`. Each file has 2,160 slots of 16 bytes, about 34 KB. When
every slot is full, the oldest record is overwritten. Every record carries a
CRC and is `fsync`ed as soon as it is written. Records whose CRC fails are
skipped when the file is read.

`ringdump` prints every valid record, oldest first. It only reads the file, so
it is safe to run while the system is running:

```sh
build/ringdump data/light.ring
build/ringdump data/moisture.ring
```

Example output:

```
       seq  time                 reading  fault
         1  2026-11-28 08:00:00        1  0
         2  2026-11-28 08:20:00        0  0
ringdump: 2 valid, 0 bad slots
```

- `reading`: for light, 1 = bright and 0 = dark; for moisture, the raw 0–1023
  ADC value (higher = drier).
- `fault`: 1 means the read failed (light) or was at a rail (moisture), so the
  reading is not a real value.
- The summary line goes to stderr, so `build/ringdump data/light.ring > light.txt`
  saves just the table.

## 8. Stop the system cleanly

Send SIGTERM to the parent (the light monitor):

```sh
pkill -TERM -x light
```

The parent sends SIGTERM to the moisture child, waits for it, closes its files,
and exits 0. The log ends with:

```
INFO light: signal 15, exiting
INFO moisture: signal 15, exiting
INFO moisture: exit 0
INFO parent: child pid <n> exited with status 0
INFO light: exit 0
```

Stop the status page the same way. It logs `exit 0` to its stderr:

```sh
pkill -TERM -f ui/status.py
```

Exit codes for `light`, `moisture`, and `status.py`: 0 on SIGTERM or SIGINT, 1
on a fatal error, 2 on bad usage.

## 9. Tests

These do not need the sensors attached. Without the sensors, the logs show read
failures, which is expected. Each test runs in a temporary directory, so it
never touches `data/` or `plant.log`.

| Command | What it does |
|---|---|
| `make test` | Builds, runs `build/light -i 2` for 10 s, kills the moisture child with `kill -9` once, then SIGTERMs the parent. Passes only if the child was re-forked, and both the parent and the new child exited 0. |
| `make asan` | Builds the same three programs with AddressSanitizer and UBSan into `build/asan/`. `BIN=build/asan sh tools/test_restart.sh` runs the restart test against them. |
| `make memcheck` | Runs `build/light -i 5` (and its child) under valgrind for 30 s, then SIGTERMs it. Fails if either process reports memory errors or leaks. |
| `make soakcheck SOAK=soak/<dir>` | Summarizes a soak run (see section 10). |
| `make clean` | Removes `build/`. |

If `make asan` fails to link because `libasan`/`libubsan` is missing, use
`make asan CC=clang`.

## 10. 48-hour soak run

From the repository root on the Pi, after `make`:

```sh
tools/soak.sh start          # creates soak/<YYYY-MM-DD_HHMM>/ and starts build/light
tools/soak.sh status         # parent and child alive?, last heartbeat line
tools/soak.sh stop           # SIGTERM the parent early (normally not needed)
```

`start` runs `build/light` fully detached (`setsid nohup`, stdin from
`/dev/null`), so it keeps running after you log out of SSH. Its stderr goes
unedited to `soak/<dir>/plant.log`. A detached helper then:

- after `FAULT_AFTER` seconds (default 86400 = 24 h) runs `kill -9` on the
  moisture child and appends the date and time to `soak/<dir>/faults.txt`;
- `SOAK_SECONDS` after the start (default 172800 = 48 h) sends SIGTERM to the
  parent and appends the stop time to `faults.txt`.

The pids are in `soak/<dir>/pids`. Options after `start` are passed to
`build/light` (the real soak passes none). `status` and `stop` act on the
newest soak unless you give a directory. `soak/` is in `.gitignore`; commit the
real run by hand with `git add -f soak/<dir>`.

### How the real soak was started

The real soak was started unattended at boot, so the Pi could be moved to the
plant first. This is the crontab entry, exactly as installed on the Pi:

```
@reboot cd /home/eholland/CS370_Term_Project && for i in $(seq 60); do [ "$(timedatectl show -p NTPSynchronized --value)" = yes ] && break; sleep 5; done; [ -f soak_autostart ] && rm soak_autostart && tools/soak.sh start >> soak_boot.log 2>&1
```

At every boot it waits up to 5 minutes (60 × 5 s) for the clock to sync
(`NTPSynchronized=yes`), then goes on either way. Only if the file
`soak_autostart` exists in the repository root does it delete that file and run
`tools/soak.sh start`, with the output appended to `soak_boot.log` in the
repository root. Deleting the file first means the soak starts once. The entry
stays in the crontab, but later boots do nothing unless `soak_autostart` is
created again.

Setup, from the repository root on the Pi:

```sh
cd ~/CS370_Term_Project
mv data data_before_soak && mkdir data    # start from empty rings and alerts
touch soak_autostart
(crontab -l 2>/dev/null; echo '<the line above>') | crontab -
crontab -l                                # check the entry
sudo shutdown now
```

Then the Pi was moved, the probe put in the soil, and the Pi powered on. The
soak started at 2026-12-06 12:31.

To check that it started:

```sh
tools/soak.sh status    # parent and child alive, last heartbeat line
ls soak/                # a new soak/<YYYY-MM-DD_HHMM>/ directory
cat soak_boot.log       # output of tools/soak.sh start
```

When it has finished, summarize it:

```sh
make soakcheck SOAK=soak/<dir>
```

This prints and writes `soak/<dir>/summary.txt`: the first and last log lines,
the duration, the number of parent heartbeats and any gap between them over 65
minutes (`GAP_MIN` to change), parent and child RSS at the first and last
heartbeat and their maximum, child restarts, fault counts (injected `kill -9`,
light and moisture fault readings, `sensor fault` lines), the alert count, the
ERROR count, the WARN lines grouped by message, and whether both processes
logged `exit 0`. It also writes `soak/<dir>/rss.csv` (time, parent RSS kB,
child RSS kB) for plotting.
