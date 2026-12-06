# GPU Command Processor: RTL Design and Image-Processing Verification

![Language](https://img.shields.io/badge/HDL-Verilog--2001-blue)
![Simulator](https://img.shields.io/badge/Simulator-Vivado%20XSim%20%7C%20Icarus-orange)
![Tests](https://img.shields.io/badge/Tests-10%2F10%20reported-brightgreen)

A Verilog RTL implementation of a **GPU Command Processor**, responsible
for fetching commands, decoding workload types, scheduling execution,
and dispatching threads.

The design uses a **256-thread compute workload** for image processing.
A 16 × 16 grayscale image contains 256 pixels, with one pixel assigned
to each compute thread in the testbench model.

------------------------------------------------------------------------

## Table of Contents

   No.  Section
  ----- -----------------------------
   01   Features
   02   Architecture
   03   Interface
   04   Command Encoding
   05   Verification
   06   Repository Structure
   07   Running the Simulation
   08   Results
   09   Waveform Guide
   10   Limitations and Future Work
   11   Author

------------------------------------------------------------------------

## 1. Features

-   Six-state **Moore FSM** with 3-bit binary state encoding.
-   Asynchronous, active-high reset.
-   Separate sequential, next-state, and output logic blocks.
-   Graphics and compute workload selection.
-   Compute launch configuration of **256 threads**.
-   Thread ID progression from 0 to 255.
-   Execution handshake using `engine_ready` and `execution_done`.
-   Host status signals using `busy` and `done`.
-   Phase indicators for command fetch, decode, scheduling, and
    execution.

------------------------------------------------------------------------

## 2. Architecture

### 2.1 State Machine

``` text
                   start
                     |
                     v
               +-----------+
               |   IDLE    |
               +-----------+
                     |
                     v
               +-----------+
               |   FETCH   |
               +-----------+
                     |
                     v
               +-----------+
               |  DECODE   |
               +-----------+
                     |
                     v
               +-----------+
               | SCHEDULE  | <--- waits for engine_ready
               +-----------+
                     |
                     v
               +-----------+
               |  EXECUTE  | <--- waits for execution_done
               +-----------+
                     |
                     v
               +-----------+
               | COMPLETE  |
               +-----------+
                     |
                     v
                    IDLE
```

### 2.2 FSM State Description

  -----------------------------------------------------------------------------
  State                   Encoding          Operation       Active Outputs
  --------------- ------------------------- --------------- -------------------
  `IDLE`                    `000`           Wait for        `busy = 0`
                                            `start`         

  `FETCH`                   `001`           Latch command   `command_fetch`,
                                            into            `busy`
                                            `command_reg`   

  `DECODE`                  `010`           Decode command  `command_decode`,
                                            type            `busy`

  `SCHEDULE`                `011`           Select engine   `graphics_enable` /
                                            and configure   `compute_enable`,
                                            compute         `busy`
                                            threads; wait   
                                            for engine      
                                            readiness       

  `EXECUTE`                 `100`           Dispatch        `dispatch`, `busy`
                                            workload;       
                                            thread ID       
                                            advances during 
                                            execution       

  `COMPLETE`                `101`           Clear thread    `done`
                                            counters        
  -----------------------------------------------------------------------------

### 2.3 Execution Timing

  Phase                                                    Clock Cycles
  ---------- ----------------------------------------------------------
  FETCH                                                               1
  DECODE                                                              1
  SCHEDULE                                         1 + engine wait time
  EXECUTE      256 in the intended one-thread-per-cycle testbench model
  COMPLETE                                                            1

**Timing note:** The exact execution duration depends on the RTL and
execution-engine handshake. The 256-cycle figure describes the intended
testbench model, not a general GPU timing guarantee.

------------------------------------------------------------------------

## 3. Interface

  ---------------------------------------------------------------------------------
  Signal                    Direction                Width          Description
  ------------------- ---------------------- ---------------------- ---------------
  `clk`                       Input                  1 bit          System clock

  `reset`                     Input                  1 bit          Asynchronous,
                                                                    active-high
                                                                    reset

  `start`                     Input                  1 bit          Starts a
                                                                    command;
                                                                    sampled in
                                                                    `IDLE`

  `command`                   Input                  8 bits         Command word,
                                                                    latched during
                                                                    `FETCH`

  `engine_ready`              Input                  1 bit          Indicates that
                                                                    the execution
                                                                    engine is ready

  `execution_done`            Input                  1 bit          Indicates
                                                                    workload
                                                                    completion

  `command_fetch`             Output                 1 bit          High during
                                                                    `FETCH`

  `command_decode`            Output                 1 bit          High during
                                                                    `DECODE`

  `graphics_enable`           Output                 1 bit          Selects
                                                                    graphics engine

  `compute_enable`            Output                 1 bit          Selects compute
                                                                    engine

  `dispatch`                  Output                 1 bit          Indicates
                                                                    dispatch phase

  `busy`                      Output                 1 bit          Indicates
                                                                    processor
                                                                    activity

  `done`                      Output                 1 bit          Indicates
                                                                    command
                                                                    completion

  `thread_count`              Output                 9 bits         Number of
                                                                    configured
                                                                    threads; 256
                                                                    for compute

  `thread_id`                 Output                 8 bits         Current thread
                                                                    ID, from 0 to
                                                                    255
  ---------------------------------------------------------------------------------

------------------------------------------------------------------------

## 4. Command Encoding

### 4.1 Workload Type

  Bits                  Workload              Description
  --------------------- --------------------- ----------------------
  `command[1:0] = 01`   Graphics              Graphics processing
  `command[1:0] = 10`   Compute               Parallel computation
  `command[1:0] = 00`   Invalid / no engine   No engine selected
  `command[1:0] = 11`   Reserved              No engine selected

### 4.2 Image-Processing Kernels

The testbench engine model uses `command[7:2]` as the kernel selector.

   Kernel ID  Kernel Name   Operation
  ----------- ------------- ------------------------------
       0      INVERT        `out = 255 - p`
       1      THRESHOLD     `out = (p >= 128) ? 255 : 0`
       2      BRIGHTEN      `out = min(p + 64, 255)`
       3      DARKEN        `out = max(p - 64, 0)`

A graphics command (`01`) is modelled as a framebuffer clear to zero in
the testbench.

------------------------------------------------------------------------

## 5. Verification

### 5.1 Testbench Architecture

``` text
       +--------------------------------------+
       |       TB_GPU_IMAGE_PROCESSING        |
       +--------------------------------------+
                       |
                       v
       +--------------------------------------+
       |       GPU COMMAND PROCESSOR          |
       |                                      |
       |  FETCH -> DECODE -> SCHEDULE         |
       |                  -> EXECUTE          |
       +--------------------------------------+
                       |
                       v
       +--------------------------------------+
       |       BEHAVIOURAL EXECUTION ENGINE   |
       |                                      |
       |       256 THREADS                    |
       |       IMAGE PROCESSING               |
       +--------------------------------------+
                       |
                       v
       +--------------------------------------+
       |       OUTPUT IMAGE MEMORY            |
       +--------------------------------------+
                       |
                       v
       +--------------------------------------+
       |       GOLDEN MODEL / SCOREBOARD      |
       +--------------------------------------+
                       |
                       v
                  PASS / FAIL
```

### 5.2 Test Plan

  ------------------------------------------------------------------------
              Test No.             Test Name           Purpose
  -------------------------------- ------------------- -------------------
                 01                INVERT              Inverts grayscale
                                                       pixels

                 02                THRESHOLD           Converts image into
                                                       binary output

                 03                BRIGHTEN            Increases
                                                       brightness with
                                                       saturation at 255

                 04                DARKEN              Decreases
                                                       brightness with
                                                       clamping at zero

                 05                GRAPHICS CLEAR      Tests framebuffer
                                                       clearing

                 06                NO-ENGINE           Checks invalid
                                                       command handling

                 07                BACK-TO-BACK        Tests consecutive
                                                       commands without
                                                       reset

                 08                START-WHILE-BUSY    Checks that a new
                                                       start is ignored
                                                       while busy

                 09                ASYNC RESET         Tests reset during
                                                       execution

                 10                RECOVERY            Tests operation
                                                       after a mid-run
                                                       reset
  ------------------------------------------------------------------------

### 5.3 Checking Strategy

  -----------------------------------------------------------------------
  Verification Method                 Description
  ----------------------------------- -----------------------------------
  Golden reference model              Compares all 256 output pixels
                                      against expected values

  Exactly-once dispatch               Checks that each thread is
                                      dispatched exactly once

  Protocol monitoring                 Checks control-signal behaviour and
                                      mutual exclusion

  Handshake checking                  Checks engine readiness and
                                      execution completion

  Image verification                  Writes input/output images as
                                      `.pgm` files

  Waveform verification               Checks internal signal transitions
  -----------------------------------------------------------------------

The supplied project notes report a 200,000-cycle randomized lockstep
comparison against the original RTL, with zero reported mismatches. This
result is recorded from the project description and has not been
independently rerun here.

------------------------------------------------------------------------

## 6. Repository Structure

``` text
GPU_Command_Processor/
│
├── rtl/
│   └── gpu_command_processor.v
│
├── tb/
│   └── tb_gpu_image_processing.v
│
├── docs/
│   ├── image_results.png
│   └── waveform.png
│
└── README.md
```

------------------------------------------------------------------------

## 7. Running the Simulation

### 7.1 Vivado GUI

1.  Create an RTL project. Any device part can be selected if the
    project is used only for simulation.
2.  Add `rtl/gpu_command_processor.v` as a design source.
3.  Add `tb/tb_gpu_image_processing.v` as a simulation source.
4.  Set `tb_gpu_image_processing` as the simulation top.
5.  In **Settings → Simulation**, set the simulation runtime to `all`.
6.  Run **Run Simulation → Run Behavioral Simulation**.

The project notes indicate that the full test run may require
approximately 25 µs. The default 1000 ns runtime may therefore be too
short.

### 7.2 Vivado Command Line

``` bash
xvlog rtl/gpu_command_processor.v tb/tb_gpu_image_processing.v

xelab tb_gpu_image_processing -s tb_sim --debug typical

xsim tb_sim -runall
```

### 7.3 Icarus Verilog

``` bash
iverilog -g2005 -o sim \
    rtl/gpu_command_processor.v \
    tb/tb_gpu_image_processing.v

vvp sim
```

------------------------------------------------------------------------

## 8. Simulation Results

The uploaded project README records the following results:

   Test No.  Test                                        Reported Result
  ---------- ------------------------------------------ -----------------
      01     INVERT                                           PASS
      02     THRESHOLD                                        PASS
      03     BRIGHTEN (+64, saturate)                         PASS
      04     DARKEN (-64, clamp)                              PASS
      05     GRAPHICS framebuffer clear                       PASS
      06     NO-ENGINE command leaves image unchanged         PASS
      07     BACK-TO-BACK INVERT                              PASS
      08     START-WHILE-BUSY ignored                         PASS
      09     ASYNC RESET during EXECUTE                       PASS
      10     RECOVERY after reset                             PASS

**Reported summary: 10 / 10 tests passed.**

> These are results transcribed from the supplied project description.
> They should be confirmed by running the actual RTL and testbench.

### 8.1 Processed Images

The original README refers to an image-results figure showing:

-   Gradient input → INVERT → THRESHOLD
-   Checkerboard input → BRIGHTEN → DARKEN

Expected repository image path: `docs/image_results.png`

### 8.2 Waveform

The original README refers to a Vivado waveform screenshot.

Expected repository image path: `docs/waveform.png`

------------------------------------------------------------------------

## 9. Waveform Guide

  Signal             Recommended Radix / Observation   Expected Behaviour
  ------------------ --------------------------------- ---------------------------------
  `state_name`       ASCII                             Displays FSM state names
  `thread_id`        Unsigned                          Counts from 0 to 255
  `pixel_in`         Unsigned                          Current input pixel
  `pixel_out`        Unsigned                          Processed pixel
  `pixel_expected`   Unsigned                          Golden reference pixel
  `pixel_match`      Binary                            Remains high when results match
  `errors`           Unsigned                          Should remain zero
  `test_no`          Unsigned                          Test progress from 1 to 10

The `.pgm` output files can be opened using GIMP, IrfanView, or `eog` on
Ubuntu.

------------------------------------------------------------------------

## 10. Known Limitations and Future Work

### 10.1 Known Limitations

  ------------------------------------------------------------------------
                No.                Limitation          Description
  -------------------------------- ------------------- -------------------
                 01                Fixed thread count  Compute workload is
                                                       configured for 256
                                                       threads

                 02                Thread ID width     `thread_id`
                                                       supports IDs from 0
                                                       to 255

                 03                External completion `execution_done` is
                                                       supplied by the
                                                       external engine

                 04                Graphics thread     `thread_count` is
                                   count               not configured for
                                                       graphics commands

                 05                Basic scheduling    The design does not
                                                       implement a
                                                       complete hardware
                                                       warp scheduler
  ------------------------------------------------------------------------

### 10.2 Future Enhancements

-   Parameterized thread count.
-   Command FIFO for queued workloads.
-   Multiple execution engines and arbitration.
-   Multi-workgroup scheduling.
-   Warp scheduling and execution tracking.
-   SystemVerilog assertions and functional coverage.
-   Synthesis and an RTL-to-GDSII implementation flow.

------------------------------------------------------------------------

## 11. Author

**Kapilan S**

B.E. Electronics Engineering -- VLSI Design and Technology

PSNA College of Engineering, Dindigul
