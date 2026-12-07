# Evaluation

## System under test [SHARED]

| Item | Value |
|---|---|
| Commit | |
| Hardware | Raspberry Pi 4 Model B, 2 GB |
| OS | Raspberry Pi OS 2026-10-06 |
| Light sensor | |
| Moisture sensor | |

Key for result labels:

| Label | Meaning |
|---|---|
| Pi | Measured on the Pi 4 above |
| Pi, test build | Measured on the Pi 4 above, running a test build |
| atlanta | Measured on atlanta, not on the Pi |

## 1. Timing: sample to durable storage [ETHAN, moisture rows EVAN]

| Sensor | Load | Readings | p50 | p90 | p99 | max |
|---|---|---|---|---|---|---|
| light | idle | | | | | |
| light | loaded | | | | | |
| moisture | idle | | | | | |
| moisture | loaded | | | | | |

### Notification time

| Alert | Trials | p50 | p90 | p99 | max |
|---|---|---|---|---|---|
| light "too dark" | | | | | |
| moisture "time to water" | | | | | |

## 2. Resource footprint [SHARED]

### Steady state

| Process | Load | CPU time / elapsed | RSS |
|---|---|---|---|
| parent | idle | | |
| parent | loaded | | |
| child | idle | | |
| child | loaded | | |

### 48-hour soak

| Process | RSS start | RSS 24 h | RSS end | RSS max | CPU over 48 h |
|---|---|---|---|---|---|
| parent | | | | | |
| original child | | | | | |
| replacement child | | | | | |

Figure 1:

### Proof of the 48-hour soak

## 3. Domain metric: detection accuracy [SHARED]

### 3a. Light "too dark" [ETHAN]

| Sequence | Tests | Expected | Actual | False | Missed |
|---|---|---|---|---|---|
| BDB | | | | | |
| BDDB | | | | | |
| BDDDB | | | | | |
| BDDDDDDDB | | | | | |
| BDDFDDB | | | | | |

### 3b. Moisture "time to water" [EVAN]

## 4. Fault-injection results [SHARED]

| # | Failure mode | Owner | Injected | What the system did | Where |
|---|---|---|---|---|---|
| 1 | Moisture probe unplugged, or shorted by water | EVAN | | | |
| 2 | Light sensor GPIO read error | ETHAN | | | |
| 3 | Child (moisture monitor) crashes or is killed | ETHAN | | | |
| 4 | Parent (light monitor) crashes or is killed | ETHAN | | | |
| 5 | Storage: power lost mid-write | EVAN | | | |
| 6 | Storage: SD write fails | EVAN | | | |
| 7 | System clock wrong after power cut | SHARED | | | |

### 4.1 Moisture probe unplugged, or shorted by water [EVAN]

### 4.2 Light sensor GPIO read error [ETHAN]

### 4.3 Child (moisture monitor) crashes or is killed [ETHAN]

### 4.4 Parent (light monitor) crashes or is killed [ETHAN]

### 4.5 Storage: power lost mid-write [EVAN]

### 4.6 Storage: SD write fails [EVAN]

### 4.7 System clock wrong after power cut [SHARED]

## 5. Mechanism comparisons [SHARED]

### 5a. E: restart vs --no-restart [ETHAN]

| Kill # | Re-fork after (s) | Expected backoff |
|---|---|---|
| 1 | | |
| 2 | | |
| 3 | | |
| 4 | | |
| 5 | | |
| 6 | | |
| 7 | | |
| 8 | | |
| 9 | | |
| 10 | | |

| Mode | Moisture stored | Light stored | Light missed |
|---|---|---|---|
| restart | | | |
| --no-restart | | | |

### 5b. D: fsync vs no fsync [EVAN]

## 6. Limitations [SHARED]
