# 5G LDPC decoder on a small Artix-7

Every phone on 5G relies on LDPC codes to repair the bits that get damaged on the way through
the air. Decoding them is one of the heaviest jobs in a base station, and it is usually done on
large, expensive chips.

I wanted to see how far a small FPGA could go. This decoder runs on an Artix-7 100T, slowest
speed grade, at 312.5 MHz and decodes **10.1 Gb/s** with 10 iterations. That was measured on the
board, and 20 million frames came out bit for bit the same as in my software model.

As far as I could find, that is about twice the best published FPGA result, counted as
throughput × iterations. There is a catch, and it matters: mine handles **one fixed code**, the
others can switch codes while running. More on that [below](#is-that-a-fair-comparison).

## How it works

![The whole chip: host interface, clock control and the decoder with its test system](doc/arch.png)

The chip tests itself. It makes random 5G codewords, adds noise, decodes them and counts what
went wrong. A serial port at 1 Mbaud is far too slow to carry 10 Gb/s, so the PC only sends a
seed and reads back counters and a 64-bit signature of every decoded bit. The software model
starts from the same seed and has to end up with the same signature.

Inside the decoder, 48 check rows with up to 20 values each go through on every clock:

![Inside the decoder: twenty memory slots around one check node unit](doc/decoder.png)

Three ideas make it fit:

- **3-bit messages.** With so few levels, finding the two smallest of 20 values needs no sorting,
  only the question "does everyone reach level k, or all but one?"
- **No barrel shifter.** The data is written back in the order the next row needs it, so a small
  4:1 mux does the job of a large rotator.
- **Four frames take turns.** A result needs 23 clocks to come back, and a frame is only needed
  again after 24. The long pipeline never waits.

### The bug that wasn't logic

At 300 MHz the first run after loading was sometimes wrong, while restarting a running decoder
always worked. The logic was fine. Going from a stopped clock to full load is a step of about
7 A, the core voltage dipped, and bits flipped. Now the clock starts at 1/8 speed and ramps up
over 0.8 ms.

## Results

| Design | Chip | Clock | Iterations | Coded Gb/s | Gb/s × iterations | LUTs |
|---|---|---|---|---|---|---|
| [Altera 5G LDPC-V](https://docs.altera.com/r/docs/683670/24.1/5g-ldpc-v-ip-user-guide/g-ldpc-v-performance-and-resources) | Agilex 7 | 498 MHz | 8 | 6.27 | 50.1 | 74.9k ALMs |
| [Petrović et al. 2020](http://tnt.etf.bg.ac.rs/~petrovicv/publications/journal/2020_TCASI%20-%20Petrovic%20et.%20al.%20-%20Flexible%20High%20Throughput%20QC-LDPC%20Decoder.pdf) | UltraScale+ | 405 MHz | 10 | 4.92 | 49.1 | 96.6k |
| Petrović et al. 2020 | Virtex-7 | 261 MHz | 10 | 3.17 | 31.7 | 100.9k |
| **This one** | Artix-7 100T | 312.5 MHz | 10 | **10.125** | **101.2** | 50.8k |

It also uses 106,567 flip-flops, 96.5 block RAMs and 160 DSP blocks, which fills 99.9 % of the
slices. Timing is met, by 4 ps.

### Is that a fair comparison?

Only partly, so here is what to keep in mind:

- The others support many code sizes and rates. That costs them logic and clock speed, and it is
  my biggest advantage. This one does base graph 1, Z = 384, rate 0.88, and nothing else: no rate
  matching, no HARQ.
- 3-bit messages correct a little less, about 0.17 dB at a frame error rate of 10 %. At an equal
  error rate the lead is about 1.5 times, not 2. Altera's figure also includes a 15 % clock
  margin.
- 10.1 Gb/s is the peak. My board has no heat sink, so after 1.6 seconds the chip reaches 80 °C
  and pauses to cool down. Over five minutes it averages 2.8 Gb/s.
- At full speed the board's supply sags to about 0.96 V and dips below the specified 0.95 V for
  moments. The results stayed correct, but there they are measured, not guaranteed.

![Frame error rate against noise, compared with a conventional decoder](results/fer.svg)

All numbers, sources and caveats are in [results/comparison.txt](results/comparison.txt), the raw
board log is in [results/board.txt](results/board.txt).

## Try it

```
git clone https://github.com/misa-hw/nr-ldpc-decoder.git
cd nr-ldpc-decoder
```

### Without a board

You need Linux on a CPU with AVX2. On Debian or Ubuntu:

```
sudo apt install make g++ python3 verilator
make test-model     # fast model against the reference model
make fast-sim       # the whole on-chip system in Verilator against the software model
```

`fast-sim` takes a few minutes. I used Verilator 5.032.

### With a QMTech Wukong board (xc7a100t)

You also need Vivado (I used 2026.1) and `python3-serial`. Connect JTAG and the USB serial port,
then:

```
make demo
```

This loads the ready-made bitstream and takes about 45 seconds. It races the FPGA against your
CPU, shows the error rate drop as the noise goes down, and checks 40,000 frames against the
software model. Nothing is written to the flash, so a power cycle brings back whatever was there.

If Vivado is not in `~/Xilinx/2026.1/Vivado`, add `XILINX=/path/to/Vivado`. With the bitstream
loaded you can also run the host tool yourself:

```
python3 sw/host/ldpc.py speed                   # throughput from the cycle counter on the chip
python3 sw/host/ldpc.py verify --frames 1000000 # bit for bit against the software model
python3 sw/host/ldpc.py --help
```

### Build and simulate it yourself

| Command | What it does |
|---|---|
| `make regress` | model test, Verilator and all UVM tests in xsim |
| `make release` | builds the released bitstream again, about an hour |
| `make bit` | builds the current code, aiming for 306.25 MHz |
| `make project`, then `make gui` | Vivado project to look around in |
| `make measure` | repeats all board measurements, about 20 minutes |

At 312.5 MHz the router left two paths a few dozen picoseconds late. `make release` repairs them
with a script that only fits that one build, which is why `make bit` aims a little lower.

## Where things are

| Folder | |
|---|---|
| `rtl/core` | the decoder |
| `rtl/chan` | encoder, noise and error checker on the chip |
| `rtl/top`, `rtl/host` | clocks, run control, serial port, temperature guard |
| `model` | reference model, fast AVX2 model and a software twin of the chip |
| `verif` | UVM tests for the decoder and for the whole chip |
| `sw/host` | the demo and measuring tool |
| `results` | comparison, board log, error rates, report summary |

## What I would do next

Fit a heat sink, which is the cheapest way to more sustained speed. After that: a real parity
check for early stopping, then more code rates.

## License

[MIT](LICENSE)
