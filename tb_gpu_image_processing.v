`timescale 1ns / 1ps
// =====================================================================
// Testbench : tb_gpu_image_processing   (Vivado xsim / Icarus compatible)
// DUT       : gpu_command_processor
//
// A 16x16 8-bit grayscale image = 256 pixels = 256 GPU threads.
// A behavioural "shader engine" in this testbench processes
// pixel[thread_id] on every dispatch cycle and asserts execution_done
// on the last thread (thread_id == 255).
//
// Command encoding:
//   command[1:0] : 2'b10 = compute, 2'b01 = graphics, 00/11 = no engine
//   command[7:2] : image kernel  0 INVERT, 1 THRESHOLD, 2 BRIGHTEN, 3 DARKEN
//   Graphics (01) is modelled as a framebuffer clear to 0.
//
// VIVADO: set xsim.simulate.runtime = all (the run ends with $finish,
// about 25 us). Results print in the Tcl Console; .pgm images are
// written to <project>.sim/sim_1/behav/xsim/.
// Waveform tip: add "state_name" and set its radix to ASCII.
// =====================================================================
module tb_gpu_image_processing;

    // ---------------- parameters ----------------
    localparam integer W        = 16;
    localparam integer H        = 16;
    localparam integer NPIX     = W * H;      // 256 = one thread per pixel
    localparam integer CLK_PER  = 10;         // 100 MHz
    localparam integer TIMEOUT  = 2000;       // cycles per wait loop

    localparam [5:0] OP_INVERT    = 6'd0,
                     OP_THRESHOLD = 6'd1,
                     OP_BRIGHTEN  = 6'd2,
                     OP_DARKEN    = 6'd3;

    localparam [1:0] T_COMPUTE  = 2'b10,
                     T_GRAPHICS = 2'b01,
                     T_NONE     = 2'b00;

    // DUT state encoding (copy of the RTL localparams, for monitoring)
    localparam [2:0] S_IDLE = 3'd0, S_FETCH = 3'd1, S_DECODE = 3'd2,
                     S_SCHED = 3'd3, S_EXEC = 3'd4, S_COMPL = 3'd5;

    // ---------------- DUT signals ----------------
    reg        clk;
    reg        reset;
    reg        start;
    reg  [7:0] command;
    reg        engine_ready;
    wire       execution_done;

    wire       command_fetch, command_decode;
    wire       graphics_enable, compute_enable;
    wire       dispatch, busy, done;
    wire [8:0] thread_count;
    wire [7:0] thread_id;

    gpu_command_processor dut (
        .clk            (clk),
        .reset          (reset),
        .start          (start),
        .command        (command),
        .engine_ready   (engine_ready),
        .execution_done (execution_done),
        .command_fetch  (command_fetch),
        .command_decode (command_decode),
        .graphics_enable(graphics_enable),
        .compute_enable (compute_enable),
        .dispatch       (dispatch),
        .busy           (busy),
        .done           (done),
        .thread_count   (thread_count),
        .thread_id      (thread_id)
    );

    // ---------------- clock ----------------
    initial clk = 1'b0;
    always #(CLK_PER/2) clk = ~clk;

    // ---------------- state name for the waveform (ASCII radix) ----------------
    reg [8*8-1:0] state_name;
    always @(*) begin
        case (dut.state)
            S_IDLE:  state_name = "IDLE";
            S_FETCH: state_name = "FETCH";
            S_DECODE:state_name = "DECODE";
            S_SCHED: state_name = "SCHEDULE";
            S_EXEC:  state_name = "EXECUTE";
            S_COMPL: state_name = "COMPLETE";
            default: state_name = "INVALID";
        endcase
    end

    // ---------------- image memories ----------------
    reg  [7:0] in_img   [0:NPIX-1];
    reg  [7:0] out_img  [0:NPIX-1];
    reg  [7:0] gold_img [0:NPIX-1];
    reg  [8:0] touch_cnt[0:NPIX-1];   // how many times each pixel was processed

    // ---------------- engine model ----------------
    reg        mode_compute;
    reg        mode_graphics;
    reg  [5:0] op_sel;
    integer    dispatch_cycles;
    integer    errors;
    integer    test_no;

    // Per-pixel kernel (also used as the golden model)
    function [7:0] kernel;
        input [5:0] op;
        input [7:0] p;
        reg   [8:0] t;
        begin
            t = 9'd0;
            case (op)
                OP_INVERT:    kernel = 8'd255 - p;
                OP_THRESHOLD: kernel = (p >= 8'd128) ? 8'd255 : 8'd0;
                OP_BRIGHTEN:  begin
                                  t      = {1'b0, p} + 9'd64;
                                  kernel = (t > 9'd255) ? 8'd255 : t[7:0];
                              end
                OP_DARKEN:    kernel = (p > 8'd64) ? (p - 8'd64) : 8'd0;
                default:      kernel = p;
            endcase
        end
    endfunction

    // Engine mode: cleared on every new fetch, set by the scheduler enable
    always @(posedge clk) begin
        if (reset || command_fetch) begin
            mode_compute  <= 1'b0;
            mode_graphics <= 1'b0;
        end
        else if (graphics_enable) begin
            mode_graphics <= 1'b1;
            mode_compute  <= 1'b0;
        end
        else if (compute_enable) begin
            mode_compute  <= 1'b1;
            mode_graphics <= 1'b0;
        end
    end

    // Engine reports done when the last thread is dispatched
    assign execution_done = dispatch && (thread_id == NPIX-1);

    // One thread (= one pixel) per dispatch cycle
    always @(posedge clk) begin
        if (dispatch && !reset) begin
            dispatch_cycles      <= dispatch_cycles + 1;
            touch_cnt[thread_id] <= touch_cnt[thread_id] + 9'd1;
            if (mode_compute)
                out_img[thread_id] <= kernel(op_sel, in_img[thread_id]);
            else if (mode_graphics)
                out_img[thread_id] <= 8'd0;            // framebuffer clear
        end
    end

    // ---------------- current-pixel view (easy to read in the waveform) ----------------
    // pixel_in       : input pixel of the thread being dispatched
    // pixel_expected : golden result for that pixel
    // pixel_out      : result the engine wrote (one clock later)
    // pixel_match    : 1 when pixel_out equals the expected value
    wire [7:0] pixel_in       = in_img[thread_id];
    wire [7:0] pixel_expected = gold_img[thread_id];
    reg  [7:0] pixel_out;
    reg  [7:0] pixel_out_exp;
    reg        pixel_valid;
    wire       pixel_match    = pixel_valid && (pixel_out == pixel_out_exp);

    always @(posedge clk) begin
        if (reset) begin
            pixel_out     <= 8'd0;
            pixel_out_exp <= 8'd0;
            pixel_valid   <= 1'b0;
        end
        else begin
            pixel_valid <= dispatch && (mode_compute || mode_graphics);
            if (dispatch) begin
                pixel_out     <= mode_compute  ? kernel(op_sel, in_img[thread_id]) :
                                 mode_graphics ? 8'd0 : out_img[thread_id];
                pixel_out_exp <= gold_img[thread_id];
            end
        end
    end

    // ---------------- protocol monitors ----------------
    always @(posedge clk) begin
        if (!reset) begin
            if ((command_fetch + command_decode + dispatch + done) > 1) begin
                $display("[%0t ns] ERROR: more than one phase strobe active", $time);
                errors = errors + 1;
            end
            if (graphics_enable && compute_enable) begin
                $display("[%0t ns] ERROR: graphics_enable and compute_enable both high", $time);
                errors = errors + 1;
            end
            if (done && busy) begin
                $display("[%0t ns] ERROR: done and busy both high", $time);
                errors = errors + 1;
            end
            if (dispatch && mode_compute && thread_count != 9'd256) begin
                $display("[%0t ns] ERROR: thread_count=%0d during compute (expected 256)",
                         $time, thread_count);
                errors = errors + 1;
            end
        end
    end

    // ---------------- helper tasks ----------------
    task load_test_image;
        input integer pattern;          // 0 = diagonal gradient, 1 = noisy checkerboard
        integer x, y;
        begin
            for (y = 0; y < H; y = y + 1)
                for (x = 0; x < W; x = x + 1)
                    if (pattern == 0)
                        in_img[y*W+x] = (x + y) * 8;                 // 0..240
                    else if ((((x/4) + (y/4)) % 2) == 1)
                        in_img[y*W+x] = 8'd200 + ($random & 8'h1F); // bright tiles
                    else
                        in_img[y*W+x] = 8'd40  + ($random & 8'h1F); // dark tiles
        end
    endtask

    task clear_output;
        input [7:0] fill;
        integer i;
        begin
            @(negedge clk);
            for (i = 0; i < NPIX; i = i + 1) begin
                out_img[i]   = fill;
                touch_cnt[i] = 9'd0;
            end
            dispatch_cycles = 0;
        end
    endtask

    // Compute run: output starts at 0, expected image ready BEFORE the run
    // so gold_img is visible (not XX) in the waveform the whole time.
    task prepare_compute;
        input [5:0] op;
        integer i;
        begin
            clear_output(8'h00);
            op_sel = op;
            for (i = 0; i < NPIX; i = i + 1)
                gold_img[i] = kernel(op, in_img[i]);
        end
    endtask

    // Graphics clear: framebuffer starts as the input image, expected = all 0
    task prepare_graphics;
        integer i;
        begin
            clear_output(8'h00);
            for (i = 0; i < NPIX; i = i + 1) begin
                out_img[i]  = in_img[i];
                gold_img[i] = 8'h00;
            end
        end
    endtask

    // No-engine command: image pre-filled with 'val' and must stay unchanged
    task prepare_fill;
        input [7:0] val;
        integer i;
        begin
            clear_output(val);
            for (i = 0; i < NPIX; i = i + 1)
                gold_img[i] = val;
        end
    endtask

    task write_pgm;
        input [8*40-1:0] fname;
        input integer    which;          // 0 = input image, 1 = output image
        integer fd, i;
        begin
            fd = $fopen(fname, "w");
            if (fd == 0)
                $display("   (could not open %0s for writing)", fname);
            else begin
                $fwrite(fd, "P2\n%0d %0d\n255\n", W, H);
                for (i = 0; i < NPIX; i = i + 1) begin
                    $fwrite(fd, "%0d ", (which != 0) ? out_img[i] : in_img[i]);
                    if ((i % W) == W-1) $fwrite(fd, "\n");
                end
                $fclose(fd);
            end
        end
    endtask

    task wait_state;
        input [2:0] s;
        integer cyc;
        begin
            cyc = 0;
            while (dut.state != s && cyc < TIMEOUT) begin
                @(negedge clk);
                cyc = cyc + 1;
            end
            if (dut.state != s) begin
                $display("[%0t ns] ERROR: timeout waiting for state %0d", $time, s);
                errors = errors + 1;
            end
        end
    endtask

    // Issue one command, hold engine_ready low for ready_delay cycles in
    // SCHEDULE, then wait for done and check the return to clean IDLE.
    task run_command;
        input [7:0]   cmd;
        input integer ready_delay;
        begin
            @(negedge clk);
            command = cmd;
            start   = 1'b1;
            @(negedge clk);
            start   = 1'b0;

            wait_state(S_SCHED);

            // check the scheduler enables for this command type
            if (compute_enable  !== (cmd[1:0] == T_COMPUTE) ||
                graphics_enable !== (cmd[1:0] == T_GRAPHICS)) begin
                $display("[%0t ns] ERROR: wrong engine enable for cmd %h", $time, cmd);
                errors = errors + 1;
            end

            repeat (ready_delay) @(negedge clk);
            if (dut.state != S_SCHED || !busy) begin
                $display("[%0t ns] ERROR: FSM did not hold in SCHEDULE while engine not ready", $time);
                errors = errors + 1;
            end
            engine_ready = 1'b1;
            @(negedge clk);
            engine_ready = 1'b0;

            wait_state(S_COMPL);
            if (!done) begin
                $display("[%0t ns] ERROR: done not asserted in COMPLETE", $time);
                errors = errors + 1;
            end
            @(negedge clk);
            if (dut.state != S_IDLE || busy || thread_id != 0 || thread_count != 0) begin
                $display("[%0t ns] ERROR: not back in clean IDLE after done", $time);
                errors = errors + 1;
            end
        end
    endtask

    task report;
        input [8*32-1:0] name;
        input integer    bad;
        begin
            test_no = test_no + 1;
            if (bad == 0) $display("PASS : Test %0d  %0s", test_no, name);
            else begin
                $display("FAIL : Test %0d  %0s  (%0d mismatches)", test_no, name, bad);
                errors = errors + bad;
            end
        end
    endtask

    task check_compute;
        input [5:0]      op;
        input [8*32-1:0] name;
        integer i, bad;
        begin
            bad = 0;
            for (i = 0; i < NPIX; i = i + 1) begin
                gold_img[i] = kernel(op, in_img[i]);
                if (out_img[i] !== gold_img[i]) begin
                    if (bad < 5)
                        $display("   pixel %0d (x=%0d,y=%0d): in=%0d got=%0d exp=%0d",
                                 i, i % W, i / W, in_img[i], out_img[i], gold_img[i]);
                    bad = bad + 1;
                end
                if (touch_cnt[i] != 1) begin
                    if (bad < 5)
                        $display("   pixel %0d processed %0d times (expected 1)", i, touch_cnt[i]);
                    bad = bad + 1;
                end
            end
            if (dispatch_cycles != NPIX) begin
                $display("   dispatch cycles = %0d (expected %0d)", dispatch_cycles, NPIX);
                bad = bad + 1;
            end
            report(name, bad);
        end
    endtask

    task check_fill;                     // every pixel must equal 'val'
        input [7:0]      val;
        input [8*32-1:0] name;
        integer i, bad;
        begin
            bad = 0;
            for (i = 0; i < NPIX; i = i + 1)
                if (out_img[i] !== val) bad = bad + 1;
            report(name, bad);
        end
    endtask

    // ---------------- main stimulus ----------------
    integer bad, j;
    initial begin
        // time-0 initialisation: no X/red values anywhere in the waveform
        for (j = 0; j < NPIX; j = j + 1) begin
            in_img[j]    = 8'd0;
            out_img[j]   = 8'd0;
            gold_img[j]  = 8'd0;
            touch_cnt[j] = 9'd0;
        end
        mode_compute  = 1'b0;  mode_graphics = 1'b0;
        pixel_out     = 8'd0;  pixel_out_exp = 8'd0;  pixel_valid = 1'b0;

        bad = 0;     // module-level flag, used by Test 9 (task-local 'bad's are separate)
        errors = 0;  test_no = 0;  dispatch_cycles = 0;
        reset = 1'b1;  start = 1'b0;  command = 8'd0;
        engine_ready = 1'b0;  op_sel = OP_INVERT;
        repeat (3) @(negedge clk);
        reset = 1'b0;

        $display("");
        $display("=== GPU command processor : image-processing testbench ===");

        // 1) INVERT on a gradient image
        load_test_image(0);
        write_pgm("img_input_gradient.pgm", 0);
        prepare_compute(OP_INVERT);
        run_command({OP_INVERT, T_COMPUTE}, 2);
        check_compute(OP_INVERT, "INVERT");
        write_pgm("img_out_invert.pgm", 1);

        // 2) THRESHOLD (binarise)
        prepare_compute(OP_THRESHOLD);
        run_command({OP_THRESHOLD, T_COMPUTE}, 0);
        check_compute(OP_THRESHOLD, "THRESHOLD");
        write_pgm("img_out_threshold.pgm", 1);

        // 3) BRIGHTEN with saturation on a noisy checkerboard
        load_test_image(1);
        write_pgm("img_input_checker.pgm", 0);
        prepare_compute(OP_BRIGHTEN);
        run_command({OP_BRIGHTEN, T_COMPUTE}, 5);
        check_compute(OP_BRIGHTEN, "BRIGHTEN (+64, saturate)");
        write_pgm("img_out_brighten.pgm", 1);

        // 4) DARKEN with clamp at 0
        prepare_compute(OP_DARKEN);
        run_command({OP_DARKEN, T_COMPUTE}, 1);
        check_compute(OP_DARKEN, "DARKEN (-64, clamp)");
        write_pgm("img_out_darken.pgm", 1);

        // 5) Graphics command = framebuffer clear
        prepare_graphics;
        run_command({6'd0, T_GRAPHICS}, 3);
        check_fill(8'd0, "GRAPHICS framebuffer clear");

        // 6) Command type 00: no engine enabled, nothing may be written
        prepare_fill(8'hA5);
        run_command({6'd0, T_NONE}, 0);
        check_fill(8'hA5, "NO-ENGINE cmd leaves image");

        // 7) Back-to-back compute with no reset in between
        load_test_image(0);
        prepare_compute(OP_INVERT);
        run_command({OP_INVERT, T_COMPUTE}, 0);
        check_compute(OP_INVERT, "BACK-TO-BACK INVERT");

        // 8) start pulse while busy must be ignored
        prepare_compute(OP_THRESHOLD);
        fork
            run_command({OP_THRESHOLD, T_COMPUTE}, 4);
            begin
                repeat (3) @(negedge clk);
                start = 1'b1; command = 8'hFF;       // stray command mid-run
                @(negedge clk);
                start = 1'b0;
            end
        join
        check_compute(OP_THRESHOLD, "START-WHILE-BUSY ignored");

        // 9) Asynchronous reset in the middle of EXECUTE
        prepare_compute(OP_INVERT);
        @(negedge clk);
        command = {OP_INVERT, T_COMPUTE}; start = 1'b1;
        @(negedge clk);
        start = 1'b0;
        wait_state(S_SCHED);
        engine_ready = 1'b1; @(negedge clk); engine_ready = 1'b0;
        repeat (100) @(negedge clk);                  // part-way through the image
        #2 reset = 1'b1;                              // async: between clock edges
        #1;
        bad = 0;
        if (dut.state != S_IDLE || busy || dispatch || thread_id != 0 ||
            thread_count != 0 || dut.command_reg != 0) bad = 1;
        @(negedge clk);
        reset = 1'b0;
        report("ASYNC RESET during EXECUTE", bad);

        // 10) Recovery: a full compute run right after the reset
        prepare_compute(OP_DARKEN);
        run_command({OP_DARKEN, T_COMPUTE}, 2);
        check_compute(OP_DARKEN, "RECOVERY after reset");

        // ---------------- summary ----------------
        $display("");
        $display("==========================================================");
        if (errors == 0) $display("  ALL %0d TESTS PASSED", test_no);
        else             $display("  TEST FAILED : %0d error(s)", errors);
        $display("  Images written: img_input_*.pgm, img_out_*.pgm");
        $display("==========================================================");
        $display("");
        $finish;
    end

    // ---------------- global watchdog ----------------
    initial begin
        #(CLK_PER * 50000);
        $display("ERROR: GLOBAL TIMEOUT");
        $finish;
    end

endmodule
