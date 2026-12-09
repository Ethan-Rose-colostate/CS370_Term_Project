§1 Timing table (fills all four rows; the moisture rows came from the same run)

Sensor	Load	Readings	p50	p90	p99	max
light	idle	301	0.49 ms	0.54 ms	0.69 ms	0.82 ms
light	loaded	301	0.23 ms	1.83 ms	2.34 ms	9.42 ms
moisture	idle	301	0.56 ms	0.60 ms	0.76 ms	0.93 ms
moisture	loaded	301	0.29 ms	3.44 ms	4.15 ms	7.89 ms

Under the table:

Pi, test build (-i 1), about 5 minutes per load, measured with strace from the start of the sensor read to the end of the ring fsync. "Loaded" ran stress-ng on all cores. The loaded p50 is lower than idle, likely because the CPU stays at full clock speed under load. The load shows up in the tail: p90 to max is 3–10× higher. Every reading reached storage in under 10 ms. Raw data: pi-results/eval/timing/2026-12-08_155429/.

§2 48-hour soak table

Process	RSS start	RSS 24 h	RSS end	RSS max	CPU over 48 h
parent	1520 kB	1520 kB	1520 kB	1520 kB	
original child	1532 kB	1532 kB (killed)	n/a	1532 kB	
replacement child	1528 kB	n/a	1528 kB	1528 kB	

Proof of the 48-hour soak:

Pi. Started 2026-12-06 12:31 and stopped 2026-12-08 12:31 (48 h 0 min). The parent logged 48 hourly status entries with no gap over 65 min. The moisture child was killed with kill -9 at 24 h. The parent logged ERROR parent: child pid 1803 died (signal 9), re-fork #1 in 1 s and started pid 3623 within the same minute. At the end both processes got SIGTERM and exited 0, and the child was collected with status 0. RSS never grew. Raw data: pi-results/soak/2026-12-06_1231/ (plant.log, summary.txt, rss.csv, faults.txt).

§3a table

Sequence	Tests	Expected	Actual	False	Missed
BDB	5	0	0	0	0
BDDB	5	0	0	0	0
BDDDB	5	5	5	0	0
BDDDDDDDB	5	5	5	0	0
BDDFDDB	5	0	0	0	0

Pi, test build. Readings were fed from a script (B = bright, D = dark, F = fault), and each sequence ran 5 times. There were no false or missed alerts. A long dark run alerts only once, and a fault in the middle breaks the streak. Raw data: pi-results/eval/light_accuracy/2026-12-08_163147/.

§4 table rows 2, 3, 4, 7

#	Failure mode	Owner	Injected	What the system did	Where
2	Light sensor GPIO read error	ETHAN	chmod 000 /dev/gpiochip0 before start, restored after	Each read failed 3 times and stored a fault record. After 3 fault records it logged WARN light: sensor fault, and after access came back it logged INFO light: sensor recovered. Moisture readings kept going.	pi-results/eval/faults/row2b.log
3	Child crashes or is killed	ETHAN	kill -9 at 24 h in the soak, plus 10 kills in §5a	Re-forked every time, with no light readings missed	soak plant.log line 164; §5a
4	Parent crashes or is killed	ETHAN	kill -9 the light process	Light readings and status entries stopped. The child kept storing moisture readings until it was stopped.	pi-results/eval/faults/row5.log
7	System clock wrong after power cut	SHARED	Pi clock off from the phone by more than 2 min, then the status page opened	Logged WARN clock: inaccurate needs correction. Readings kept going, and stored times were not changed.	pi-results/eval/faults/row8.log

Check the row 7 "Injected" cell: I wrote it from the design, not from the log.

For §4.2, paste this excerpt from row2b.log:

2026-12-08 16:26 WARN light: open /dev/gpiochip0 failed (errno=13)
2026-12-08 16:26 WARN light: gpio read failed x3 (errno=13), skipped
2026-12-08 16:26 INFO light: bright=0 fault=1
2026-12-08 16:26 WARN light: sensor fault
2026-12-08 16:26 INFO light: sensor recovered

Add one line under it:

The first try (row2.log) changed permissions after start, which had no effect because the device was already open. Blocking it before start worked.

§5a

Kill #	Re-fork after (s)	Expected backoff
1	1.04	1
2	2.04	2
3	4.04	4
4	8.02	8
5	16.03	16
6	32.05	32
7	60.03	60
8	60.04	60
9	60.02	60
10	60.03	60
Mode	Moisture stored	Light stored	Light missed
restart	31	84	0
--no-restart	5	84	0

Pi, test build (-i 5), 420 s per mode. With restart on, every kill was re-forked within 0.05 s of its backoff time. With --no-restart, the child stayed dead after the first kill, so moisture stopped at 5 readings. Light monitoring was unaffected in both modes. Raw data: pi-results/eval/restart/2026-12-08_160431/.

§6 Limitations (your items)

Dusk alert: the soak logged NOTIFY light: too dark at 17:11 on both days. That's normal sunset, not a problem for the plant. The alert window should end earlier or follow sunset.
A hung child isn't detected, only one that exits. Hang detection was dropped.
Nothing restarts a dead parent, so light monitoring stops until a person restarts it (row 4).
The clock is only flagged, and stored timestamps are never corrected (row 7).
From the review of the moisture alert: the "notified" flag lives only in memory, so a restart can send a duplicate alert. Fast restarts (1, 2, 4 s) can also fake a 3-reading dry streak in about 3 s.
Accuracy and restart tests used a test build with scripted readings and short intervals, not the 20-minute deployed timing.