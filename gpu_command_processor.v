`timescale 1ns / 1ps
`default_nettype none
// =====================================================================
// Module      : gpu_command_processor
// Description : GPU command processor FSM
//               IDLE -> FETCH -> DECODE -> SCHEDULE -> EXECUTE -> COMPLETE
//
//   command[1:0] = 2'b01 : graphics  -> graphics_enable in SCHEDULE
//   command[1:0] = 2'b10 : compute   -> compute_enable  in SCHEDULE,
//                                       thread_count = 256, thread_id 0..255
//
// Behaviour, ports and state encoding are unchanged from the original
// design; this version only adds the timescale, explicit widths and
// comments so it simulates cleanly in Vivado (xsim).
// =====================================================================
module gpu_command_processor (
    input  wire       clk,
    input  wire       reset,           // asynchronous, active-high
    input  wire       start,
    input  wire [7:0] command,
    input  wire       engine_ready,
    input  wire       execution_done,

    output reg        command_fetch,
    output reg        command_decode,
    output reg        graphics_enable,
    output reg        compute_enable,
    output reg        dispatch,
    output reg        busy,
    output reg        done,

    output reg  [8:0] thread_count,
    output reg  [7:0] thread_id
);

    // ---------------- state encoding ----------------
    localparam [2:0] IDLE     = 3'b000,
                     FETCH    = 3'b001,
                     DECODE   = 3'b010,
                     SCHEDULE = 3'b011,
                     EXECUTE  = 3'b100,
                     COMPLETE = 3'b101;

    // ---------------- command type ----------------
    localparam [1:0] CMD_GRAPHICS = 2'b01,
                     CMD_COMPUTE  = 2'b10;

    localparam [8:0] COMPUTE_THREADS = 9'd256;
    localparam [7:0] LAST_THREAD_ID  = 8'd255;

    reg [2:0] state, next_state;
    reg [7:0] command_reg;

    // ---------------- sequential logic ----------------
    always @(posedge clk or posedge reset) begin
        if (reset) begin
            state        <= IDLE;
            command_reg  <= 8'd0;
            thread_count <= 9'd0;
            thread_id    <= 8'd0;
        end
        else begin
            state <= next_state;

            // latch the command while fetching
            if (state == FETCH)
                command_reg <= command;

            // compute launch: 256 threads starting at thread 0
            if (state == SCHEDULE && command_reg[1:0] == CMD_COMPUTE) begin
                thread_count <= COMPUTE_THREADS;
                thread_id    <= 8'd0;
            end

            // advance one thread per cycle until the engine reports done
            if (state == EXECUTE && !execution_done) begin
                if (thread_id < LAST_THREAD_ID)
                    thread_id <= thread_id + 8'd1;
            end

            // clear thread bookkeeping on completion
            if (state == COMPLETE) begin
                thread_count <= 9'd0;
                thread_id    <= 8'd0;
            end
        end
    end

    // ---------------- next-state logic ----------------
    always @(*) begin
        next_state = state;

        case (state)
            IDLE:     if (start)          next_state = FETCH;
            FETCH:                        next_state = DECODE;
            DECODE:                       next_state = SCHEDULE;
            SCHEDULE: if (engine_ready)   next_state = EXECUTE;
            EXECUTE:  if (execution_done) next_state = COMPLETE;
            COMPLETE:                     next_state = IDLE;
            default:                      next_state = IDLE;
        endcase
    end

    // ---------------- output logic (Moore) ----------------
    always @(*) begin
        command_fetch   = 1'b0;
        command_decode  = 1'b0;
        graphics_enable = 1'b0;
        compute_enable  = 1'b0;
        dispatch        = 1'b0;
        busy            = 1'b1;
        done            = 1'b0;

        case (state)
            IDLE:     busy = 1'b0;

            FETCH:    command_fetch = 1'b1;

            DECODE:   command_decode = 1'b1;

            SCHEDULE: begin
                if (command_reg[1:0] == CMD_GRAPHICS)
                    graphics_enable = 1'b1;
                else if (command_reg[1:0] == CMD_COMPUTE)
                    compute_enable = 1'b1;
            end

            EXECUTE:  dispatch = 1'b1;

            COMPLETE: begin
                done = 1'b1;
                busy = 1'b0;
            end

            default:  busy = 1'b0;
        endcase
    end

endmodule

`default_nettype wire
