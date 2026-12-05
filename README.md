                                    Features
Six-state Moore FSM with 3-bit binary state encoding
Asynchronous, active-high reset
Separate sequential, next-state and output logic blocks (synthesis-friendly coding style)
Decodes graphics and compute workloads, each with its own engine-enable signal
Compute launch configures 256 threads, and thread_id advances one thread per clock
Two-signal handshake with the execution engine: engine_ready / execution_done
Host status through busy and done, plus phase strobes for each pipeline stage


                                          Architecture


State Machine
            start                                 engine_ready
   ┌──────┐ ────► ┌───────┐ ──► ┌────────┐ ──► ┌──────────┐ ────► ┌─────────┐
   │ IDLE │       │ FETCH │     │ DECODE │     │ SCHEDULE │       │ EXECUTE │
   └──────┘ ◄──── └───────┘     └────────┘     └──────────┘       └─────────┘
       ▲         ┌──────────┐                   (waits for          │
       └──────── │ COMPLETE │ ◄────────────────  engine)  ──────────┘
                 └──────────┘     execution_done        (1 thread / clock)


                 
State	Encoding	Action	Active outputs
IDLE	000	Wait for start	busy = 0
FETCH	001	Latch command into command_reg	command_fetch, busy
DECODE	010	Decode command type	command_decode, busy
SCHEDULE	011	Enable target engine; for compute set thread_count = 256, thread_id = 0; wait for engine_ready	graphics_enable / compute_enable, busy
EXECUTE	100	Increment thread_id each clock (saturates at 255) until execution_done	dispatch, busy
COMPLETE	101	Clear thread_count and thread_id	done
Timing (compute command)
Phase	Cycles
FETCH	1
DECODE	1
SCHEDULE	1 + engine wait time
EXECUTE	256 (threads 0–255)
COMPLETE	1



                                                           Interface
Signal	Dir	Width	Description
clk	in	1	System clock
reset	in	1	Asynchronous reset, active high
start	in	1	Start a new command (sampled in IDLE only)
command	in	8	Command word, latched in FETCH
engine_ready	in	1	Execution engine ready to accept work
execution_done	in	1	Execution engine has finished the workload
command_fetch	out	1	High during FETCH
command_decode	out	1	High during DECODE
graphics_enable	out	1	Graphics engine selected (in SCHEDULE)
compute_enable	out	1	Compute engine selected (in SCHEDULE)
dispatch	out	1	Threads being dispatched (in EXECUTE)
busy	out	1	Processor busy (FETCH to EXECUTE)
done	out	1	Command complete (one-cycle pulse)
thread_count	out	9	Number of threads launched (256 for compute)
thread_id	out	8	Current thread being dispatched (0–255)



                                                     Command Encoding
Bits	Field	Values
command[1:0]	Workload type	01 = Graphics, 10 = Compute, 00/11 = no engine
command[7:2]	Kernel select	Used by the testbench engine model (see below)

Image kernels (testbench engine model):

command[7:2]	Kernel	Operation
0	INVERT	out = 255 − p
1	THRESHOLD	out = (p ≥ 128) ? 255 : 0
2	BRIGHTEN	out = min(p + 64, 255)
3	DARKEN	out = max(p − 64, 0)

A graphics command (01) is modelled as a framebuffer clear to 0.



 
Verification
                                Testbench Architecture
                                
 ┌──────────────────────────── tb_gpu_image_processing ────────────────────────────┐
 │                                                                                 │
 │  Stimulus ──► gpu_command_processor (DUT) ──► dispatch, thread_id               │
 │  (10 tests)            ▲                              │                         │
 │                        │ engine_ready /               ▼                         │
 │                        │ execution_done     Behavioural execution engine        │
 │                        └────────────────── out_img[thread_id] = kernel(in_img)  │
 │                                                       │                         │
 │  Golden model (gold_img) ──────────► Scoreboard ◄─────┘                         │
 │  Protocol monitors (continuous)           │                                     │
 │                                           ▼                                     │
 │                        PASS/FAIL report + .pgm image dump                       │
 └─────────────────────────────────────────────────────────────────────────────────┘


                              Test Plan

#	Test	Purpose
1	INVERT	Compute kernel on a gradient image
2	THRESHOLD	Binarisation kernel
3	BRIGHTEN	Saturation at 255 (noisy checkerboard image)
4	DARKEN	Clamping at 0
5	GRAPHICS clear	Graphics path enables the correct engine and clears the image
6	No-engine command (00)	No engine enabled, so memory must stay unchanged
7	Back-to-back commands	Consecutive commands without reset
8	Start while busy	A stray start and command mid-execution must be ignored
9	Async reset during EXECUTE	Reset clears state, counters and command register immediately
10	Recovery after reset	Full compute run succeeds after a mid-run reset


                                    Checking Strategy
                                    
Golden reference model: every one of the 256 output pixels is compared against the expected value
Exactly-once dispatch: per-pixel counters confirm each thread runs exactly once, and dispatch lasts exactly 256 cycles
Protocol monitors (run continuously):
only one phase strobe active at a time
graphics_enable and compute_enable are never both high
done and busy are never both high
thread_count == 256 throughout compute dispatch
Handshake checks: the FSM holds in SCHEDULE until engine_ready and returns to a clean IDLE after done
Visual output: input and output images are written as .pgm files
X-free waveform: all testbench memories and engine state are initialised at time 0
RTL Equivalence

The RTL was refactored for readability and simulator compatibility (timescale, default_nettype none, named constants, explicit widths). It was checked against the original implementation in a lockstep comparison over 200,000 cycles of randomised stimulus (including random resets), with zero mismatches on all outputs and the state register.


                                                          Results
=== GPU command processor : image-processing testbench ===
PASS : Test 1  INVERT
PASS : Test 2  THRESHOLD
PASS : Test 3  BRIGHTEN (+64, saturate)
PASS : Test 4  DARKEN (-64, clamp)
PASS : Test 5  GRAPHICS framebuffer clear
PASS : Test 6  NO-ENGINE cmd leaves image
PASS : Test 7  BACK-TO-BACK INVERT
PASS : Test 8  START-WHILE-BUSY ignored
PASS : Test 9  ASYNC RESET during EXECUTE
PASS : Test 10  RECOVERY after reset

==========================================================
  ALL 10 TESTS PASSED
==========================================================
