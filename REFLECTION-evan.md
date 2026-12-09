# REFLECTION: Evan


## How the project went

Most of my time went into the hardware, not the code. I started with a brand-new Pi and no OS, so the first night was flashing a USB stick, getting SSH working over Windows (the `.local` name almost never resolved, so I used the IP), and learning the header layout. For weeks the light sensor and the MCP3008 both looked broken. The real problems were that I had the header rows backwards, then that SPI was off after I reflashed the drive, and then on Dec 6 a moisture probe that shorted and overheated. Once SPI was on, the same MCP3008 I had almost replaced worked first try, and the new probe read about 835 in dry air and 355 in water. After that, writing the "time to water" alert was quick. My code is in `06e8616` (light reads the photoresistor on GPIO17) and `afbca92` (moisture time-to-water alert).


## Where Claude Code worked well

It was best when it had the real code or real output in front of it. It read our repo and noticed right away that the light code was written for a BH1750 over I2C when our sensor was an LM393 on a GPIO pin. For the moisture alert, it wrote a plan first like CLAUDE.md says, copied how Ethan's light alert works so both sides match, and tested with a fake sensor when I didn't have the Pi. That test caught a bug in its own first version. It was also good at slowing me down on hardware. The stage-by-stage rewiring with a test after each stage is how we narrowed the zeros down to SPI.


## Where Claude Code was least reliable (against real hardware)

It couldn't see or touch the board, so it depended on my descriptions, and when my description was wrong, its answer was wrong. Twice it decided a part was dead when it wasn't. In October it said the light module was faulty, but I was on the wrong header row. On Dec 6 it said the MCP3008 was probably damaged, but SPI was turned off. Both times the fix came from me giving it real evidence, a photo of the header and the actual log, instead of saying "it reads 0." That's the same thing our CLAUDE.md says about hardware bugs needing real evidence, and I see why now.


## A bug the agent introduced that I caught, and how

The most serious bug in my code is one I didn't catch. Ethan's review of `afbca92` found that the "already alerted" flag only lives in the child's memory. When the parent restarts the child, it can send a second "time to water" for the same dry spell. Fast restarts (1 s, 2 s, 4 s) can also make "3 dry readings in a row" in a few seconds. My fake-sensor test only ran one process, so it never restarted. The bug I did catch was the agent's wrong "the chip is dead" diagnosis. I pasted the full log, and the `spi open ... failed (errno=2)` line showed SPI was off, which saved me from replacing a working chip.


## What I'd do differently

I'd get the whole system (both processes, the Makefile, SPI, and the setup script) running on the Pi much earlier, and test my code the way it actually runs (as a child that gets restarted), not as a standalone program. I'd also paste real logs and photos from the start instead of describing problems, and save my Pi password and IP somewhere so I don't lose time getting back in.
