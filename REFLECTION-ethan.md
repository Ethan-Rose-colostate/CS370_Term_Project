# REFLECTION: Ethan


## How the project went

The software side went faster than the hardware side. By late November, the majority of the software had been built but had not been run on the Pi. When I finally had the Pi at my place, getting it running took most of a day. It was still set up for my partner's Wi-Fi, so it never joined my network and I couldn't reach it until I added my Wi-Fi to its boot drive. Once I could connect, the moisture sensor read 0 every time because a wire had come loose in transport. I had to rework the breadboard to find where the wire went but got it working in the end. After I got everything working, I set up a boot-time script so it would start the soak the next time it got power. After it was set up and had power, I was able to connect to it via wifi and confirmed its successful startup and data logging.


## Where Claude Code worked well

The agent worked well when writing code. It made mistakes, but most of them it caught itself by running its own tests before committing. In one session it fixed three bugs in a measurement script on its own.


## Where Claude Code was least reliable (against real hardware)

Claude was the weakest against real hardware because it could only test in VS Code which was also on an SSH. This caused every sensor read to fail as it had no sensor to read. This meant everything had to be simulated untill I could test it on the PI.


## A bug the agent introduced that I caught, and how

When writing the restart-vs-no-restart test, Claude had introduced an error. The test ran the two modes for different lengths: 418 s with restart and 275 s without. This difference was because the no-restart run kept waiting out a 75-second timeout for a child that would never come back. The script printed '31 vs 5 moisture readings', which was not a useful comparison. I caught it by reading the run times in the output table. I had it run both modes for the same fixed 420 s and report readings per minute, which made the numbers comparable (4.43 vs 0.71 per minute).


## What I'd do differently


If I were to do this project again, I would set up the PI and get both people's code onto it faster. This would help with the errors, as many of the problems were hardware or networking rather than the code. I would also have made sure both partners were working more often and consistently, as it sometimes felt unbalanced.
