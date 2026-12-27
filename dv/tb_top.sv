// Purpose:
//   Verify sparse_gemm_top against the frozen SGEMM-SPEC 1.1 at its ports.
// What this testbench checks:
//   T01 Appendix A and normal timing. T02 all index pairs at every PE site.
//   T03 tiling, masking, preservation and dense/sparse equivalence.
//   T04 signed datapath and requantization. T05 invalid configurations.
//   T06 timing and restart. T07 concurrent buffer access. T08 reset recovery.
//   T09 seeded soak. T10 host and compilation checks run outside simulation.
// Clock:
//   100 MHz, 10 ns. Inputs are stable at the sampling edge after the negedge.
// Notes:
//   +TEST=Txx +CFG=arr8|arr16 +SEED=n +VEC=<path> select a standalone test.
//   The Python-generated .vec file carries packed drives and expected status/Y.
//   +WAVE writes wave.vcd. +VERBOSE prints record-level stimulus.
// Ports/Parameters:
//   ARR selects one DUT elaboration. All other DUT parameters use specification defaults.
// Operation:
//   Replay one record per cycle or repeated span. Compare status and due Y
//   before the rising-edge register updates. Drop undefined Y cycles.
`timescale 1ns / 1ps

module tb_top #(
    parameter int ARR = 8
);
    // Time and clock constants
    localparam int CLK_PERIOD = 10;
    localparam int MAX_CYCLES = 1_000_000;
    localparam int MAX_M = 64;
    localparam int MAX_K = 128;
    localparam int MAX_N = 64;
    localparam int KS = MAX_K / (2 * ARR);
    localparam int NT_MAX = MAX_N / ARR;
    localparam int WD = MAX_K / 2 * NT_MAX;
    localparam int A_AW = $clog2(MAX_M * KS);
    localparam int W_AW = $clog2(WD);
    localparam int P_AW = $clog2(MAX_N);
    localparam int Y_AW = $clog2(MAX_M * NT_MAX);

    // Declare inputs
    logic clk;
    logic rst_n;  // Active-low reset with asynchronous assertion.
    logic start, cfg_sparse;
    logic [$clog2(MAX_M+1)-1:0] cfg_m;
    logic [$clog2(MAX_K+1)-1:0] cfg_k;
    logic [$clog2(MAX_N+1)-1:0] cfg_n;
    logic signed [7:0] cfg_out_zp, cfg_act_min, cfg_act_max;
    logic a_wr_en, w_wr_en, i_wr_en, p_wr_en, y_rd_en;
    logic [A_AW-1:0] a_wr_addr;
    logic [W_AW-1:0] w_wr_addr, i_wr_addr;
    logic [P_AW-1:0] p_wr_addr;
    logic [Y_AW-1:0] y_rd_addr;
    logic [32*ARR-1:0] a_wr_data;
    logic [16*ARR-1:0] w_wr_data;
    logic [4*ARR-1:0] i_wr_data;
    logic signed [31:0] p_wr_bias;
    logic [30:0] p_wr_mult;
    logic [5:0] p_wr_shift;

    // Declare outputs
    logic busy, done, err;
    logic [8*ARR-1:0] y_rd_data;

    // Variables for error counting and vector replay
    int errors = 0;
    int last_cycles = 0;
    int idx = 0;
    int origin = 0;
    int vector_cycle = -1;
    int seed = 1;
    string test_id;
    string cfg_id;
    string vector_path;
    bit verbose;
    bit selfcheck;

    // Constants and packed records match model/vectors.py drive_word.
    typedef struct packed {
        logic rst_n, start, cfg_sparse;
        logic [$clog2(MAX_M+1)-1:0] cfg_m;
        logic [$clog2(MAX_K+1)-1:0] cfg_k;
        logic [$clog2(MAX_N+1)-1:0] cfg_n;
        logic [7:0] cfg_out_zp, cfg_act_min, cfg_act_max;
        logic a_wr_en;
        logic [A_AW-1:0] a_wr_addr;
        logic [32*ARR-1:0] a_wr_data;
        logic w_wr_en;
        logic [W_AW-1:0] w_wr_addr;
        logic [16*ARR-1:0] w_wr_data;
        logic i_wr_en;
        logic [W_AW-1:0] i_wr_addr;
        logic [4*ARR-1:0] i_wr_data;
        logic p_wr_en;
        logic [P_AW-1:0] p_wr_addr;
        logic [31:0] p_wr_bias;
        logic [30:0] p_wr_mult;
        logic [5:0] p_wr_shift;
        logic y_rd_en;
        logic [Y_AW-1:0] y_rd_addr;
    } drive_t;

    // Instantiate DUT (Design under Test)
    sparse_gemm_top #(.ARR(ARR)) dut (
        .clk             (clk),
        .rst_n           (rst_n),
        .start           (start),
        .cfg_sparse      (cfg_sparse),
        .cfg_m           (cfg_m),
        .cfg_k           (cfg_k),
        .cfg_n           (cfg_n),
        .cfg_out_zp      (cfg_out_zp),
        .cfg_act_min     (cfg_act_min),
        .cfg_act_max     (cfg_act_max),
        .busy            (busy),
        .done            (done),
        .err             (err),
        .a_wr_en         (a_wr_en),
        .a_wr_addr       (a_wr_addr),
        .a_wr_data       (a_wr_data),
        .w_wr_en         (w_wr_en),
        .w_wr_addr       (w_wr_addr),
        .w_wr_data       (w_wr_data),
        .i_wr_en         (i_wr_en),
        .i_wr_addr       (i_wr_addr),
        .i_wr_data       (i_wr_data),
        .p_wr_en         (p_wr_en),
        .p_wr_addr       (p_wr_addr),
        .p_wr_bias       (p_wr_bias),
        .p_wr_mult       (p_wr_mult),
        .p_wr_shift      (p_wr_shift),
        .y_rd_en         (y_rd_en),
        .y_rd_addr       (y_rd_addr),
        .y_rd_data       (y_rd_data)
    );

    // Clock Generation
    initial clk = 1'b0;
    always #(CLK_PERIOD/2) clk = ~clk;

    // Watchdog bounds time even if a test or simulator-side wait loses progress.
    initial begin
        #(CLK_PERIOD * MAX_CYCLES);
        $display("TIMEOUT: testbench did not finish test=%s seed=%0d cfg=%s position=%0d cycle=%0d",
                 test_id, seed, cfg_id, idx, vector_cycle - origin);
        $stop;
    end

    // Assertion and checker self-test section. Both instances see only port values.
    logic fault_busy, fault_done, fault_err, fault_a_wr_en;
    logic [A_AW-1:0] fault_a_wr_addr;
    logic [8*ARR-1:0] fault_y_rd_data;
    int inject_reset = -2;
    int inject_busy = -2;
    int inject_done = -2;
    int inject_err = -2;
    int inject_idle = -2;
    int inject_read = -2;
    int inject_write = -2;
    int caught [0:3];
    logic [3:0] expected_checks = '0;

    sparse_gemm_sva #(.ARR(ARR)) live (
        .clk             (clk),
        .rst_n           (rst_n),
        .start           (start),
        .cfg_sparse      (cfg_sparse),
        .cfg_m           (cfg_m),
        .cfg_k           (cfg_k),
        .cfg_n           (cfg_n),
        .busy            (busy),
        .done            (done),
        .err             (err),
        .a_wr_en         (a_wr_en),
        .a_wr_addr       (a_wr_addr),
        .w_wr_en         (w_wr_en),
        .w_wr_addr       (w_wr_addr),
        .i_wr_en         (i_wr_en),
        .i_wr_addr       (i_wr_addr),
        .p_wr_en         (p_wr_en),
        .p_wr_addr       (p_wr_addr),
        .y_rd_en         (y_rd_en),
        .y_rd_addr       (y_rd_addr),
        .y_rd_data       (y_rd_data)
    );

    sparse_gemm_sva #(.ARR(ARR), .INJECT(1'b1)) fault (
        .clk             (clk),
        .rst_n           (rst_n),
        .start           (start),
        .cfg_sparse      (cfg_sparse),
        .cfg_m           (cfg_m),
        .cfg_k           (cfg_k),
        .cfg_n           (cfg_n),
        .busy            (fault_busy),
        .done            (fault_done),
        .err             (fault_err),
        .a_wr_en         (fault_a_wr_en),
        .a_wr_addr       (fault_a_wr_addr),
        .w_wr_en         (w_wr_en),
        .w_wr_addr       (w_wr_addr),
        .i_wr_en         (i_wr_en),
        .i_wr_addr       (i_wr_addr),
        .p_wr_en         (p_wr_en),
        .p_wr_addr       (p_wr_addr),
        .y_rd_en         (y_rd_en),
        .y_rd_addr       (y_rd_addr),
        .y_rd_data       (fault_y_rd_data)
    );

    // Alter the copy on chosen vector edges. The live DUT receives no faults.
    always_comb begin
        fault_busy = busy;
        fault_done = done;
        fault_err = err;
        fault_a_wr_en = a_wr_en;
        fault_a_wr_addr = a_wr_addr;
        fault_y_rd_data = y_rd_data;
        if (selfcheck && vector_cycle >= 0) begin
            if (vector_cycle == inject_reset) begin
                fault_busy = 1'b1;
                fault_a_wr_en = 1'b1;
            end
            if (vector_cycle == inject_busy) fault_busy = ~busy;
            if (vector_cycle == inject_done) fault_done = ~done;
            if (vector_cycle == inject_idle) begin
                fault_done = 1'bx;
                fault_err = 1'b1;
            end
            if (vector_cycle == inject_read) fault_y_rd_data = 'x;
            if (vector_cycle == inject_write) fault_a_wr_addr = 'x;
        end
    end

    // Seeded random-lite section. Extra reset clocks vary alignment without
    // moving any sampled event within the reference trace.
    task automatic do_reset();
        int rng_seed;
        int extension;
        rng_seed = seed;
        void'($urandom(rng_seed));
        extension = int'($urandom_range(3, 0));
        repeat (2 + extension) @(negedge clk);
    endtask

    // Drive reset release at the prior rising edge after its pre-update sample.
    // Drive all command pins at the negedge immediately before their sample.
    task automatic drive_record(input drive_t pins);
        if (pins.rst_n && !rst_n) begin
            @(posedge clk);
            #1ps;
            rst_n = 1'b1;
        end
        @(negedge clk);
        rst_n = pins.rst_n;
        start        = pins.start;
        cfg_sparse   = pins.cfg_sparse;
        cfg_m        = pins.cfg_m;
        cfg_k        = pins.cfg_k;
        cfg_n        = pins.cfg_n;
        cfg_out_zp   = pins.cfg_out_zp;
        cfg_act_min  = pins.cfg_act_min;
        cfg_act_max  = pins.cfg_act_max;
        a_wr_en      = pins.a_wr_en;
        a_wr_addr    = pins.a_wr_addr;
        a_wr_data    = pins.a_wr_data;
        w_wr_en      = pins.w_wr_en;
        w_wr_addr    = pins.w_wr_addr;
        w_wr_data    = pins.w_wr_data;
        i_wr_en      = pins.i_wr_en;
        i_wr_addr    = pins.i_wr_addr;
        i_wr_data    = pins.i_wr_data;
        p_wr_en      = pins.p_wr_en;
        p_wr_addr    = pins.p_wr_addr;
        p_wr_bias    = pins.p_wr_bias;
        p_wr_mult    = pins.p_wr_mult;
        p_wr_shift   = pins.p_wr_shift;
        y_rd_en      = pins.y_rd_en;
        y_rd_addr    = pins.y_rd_addr;
    endtask

    // Randomize unused configuration pins online to exercise the start gate.
    // Bias dimensions toward their encoding boundaries. No request is added.
    task automatic drive_unused_cfg();
        case ($urandom_range(3, 0))
            0: begin
                cfg_m = '0;
                cfg_k = '0;
                cfg_n = '0;
            end
            1: begin
                cfg_m = '1;
                cfg_k = '1;
                cfg_n = '1;
            end
            default: begin
                cfg_m = $clog2(MAX_M+1)'($urandom);
                cfg_k = $clog2(MAX_K+1)'($urandom);
                cfg_n = $clog2(MAX_N+1)'($urandom);
            end
        endcase
        {cfg_sparse, cfg_out_zp, cfg_act_min, cfg_act_max} = 25'($urandom);
    endtask

    // Compare each status bit separately, preserving all four-state mismatches.
    task automatic chk_flag(
        input string flag_name,
        input int kind,
        input logic observed,
        input logic expected,
        input logic injected,
        input drive_t pins
    );
        if (observed !== (expected ^ injected)) begin
            if (injected && observed === expected) begin
                caught[kind]++;
                $display("[INFO] injected scoreboard %s detected test=%s seed=%0d cfg=%s position=%0d cycle=%0d",
                         flag_name, test_id, seed, cfg_id, idx, vector_cycle - origin);
            end else begin
                errors++;
                $display("[FAIL] %s test=%s seed=%0d cfg=%s position=%0d cycle=%0d expected=%b observed=%b spec=§7/§8 drive=%h",
                         flag_name, test_id, seed, cfg_id, idx, vector_cycle - origin, expected, observed, pins);
            end
        end
    endtask

    // Y is compared only when an initialized legal request is due.
    task automatic chk_y(
        input int exp_addr,
        input logic [8*ARR-1:0] exp_y,
        input logic injected
    );
        logic [8*ARR-1:0] expected;
        expected = exp_y;
        if (injected) expected[0] = ~expected[0];
        if (exp_addr >= 0 && y_rd_data !== expected) begin
            if (injected && y_rd_data === exp_y) begin
                caught[3]++;
                $display("[INFO] injected scoreboard Y detected test=%s seed=%0d cfg=%s position=%0d cycle=%0d",
                         test_id, seed, cfg_id, exp_addr, vector_cycle - origin);
            end else begin
                errors++;
                $display("[FAIL] Y test=%s seed=%0d cfg=%s position=%0d case=%0d cycle=%0d expected=%h observed=%h spec=§4/§6/§7.6",
                         test_id, seed, cfg_id, exp_addr, idx, vector_cycle - origin, exp_y, y_rd_data);
            end
        end
    endtask

    // Repeat record drives and compare status/Y before the upcoming rising edge.
    task automatic replay_case(input int fd);
        int scanned;
        int span;
        int first_cycle;
        int exp_addr;
        drive_t pins;
        logic [2:0] exp_status;
        logic [8*ARR-1:0] exp_y;
        while (!$feof(fd) && last_cycles < MAX_CYCLES) begin
            scanned = $fscanf(fd, "%d %d %d %d %h %h %d %h",
                              span, first_cycle, origin, idx, pins, exp_status, exp_addr, exp_y);
            if (scanned == -1) break;
            if (scanned !== 8 || first_cycle !== last_cycles || span <= 0 || span > MAX_CYCLES - last_cycles) begin
                errors++;
                $display("[FAIL] vector parse test=%s seed=%0d cfg=%s position=%0d cycle=%0d expected=8_fields observed=%0d spec=§7.1",
                         test_id, seed, cfg_id, idx, last_cycles - origin, scanned);
                break;
            end
            if (verbose) $display("[INFO] case=%0d first=%0d count=%0d drive=%h", idx, first_cycle, span, pins);
            for (int n = 0; n < span; n++) begin
                drive_record(pins);
                if (test_id == "T09" && pins.rst_n && !pins.start) drive_unused_cfg();
                vector_cycle = first_cycle + n;
                #2ns;
                chk_flag("busy", 0, busy, exp_status[2], selfcheck && vector_cycle == inject_busy, pins);
                chk_flag("done", 1, done, exp_status[1], selfcheck && vector_cycle == inject_done, pins);
                chk_flag("err", 2, err, exp_status[0], selfcheck && vector_cycle == inject_err, pins);
                chk_y(exp_addr, exp_y, selfcheck && vector_cycle == inject_read);
                last_cycles++;
            end
        end
        if (last_cycles == 0 || last_cycles >= MAX_CYCLES) begin
            errors++;
            $display("[FAIL] vector length test=%s seed=%0d cfg=%s position=%0d cycle=%0d expected=bounded observed=%0d spec=§7.1",
                     test_id, seed, cfg_id, idx, last_cycles - origin, last_cycles);
        end
    endtask

    // Main stimulus selects a single independent regression test.
    initial begin : tests
        int fd;
        string title;
        rst_n = 1'b0;
        start        = '0;
        cfg_sparse   = '0;
        cfg_m        = '0;
        cfg_k        = '0;
        cfg_n        = '0;
        cfg_out_zp   = '0;
        cfg_act_min  = '0;
        cfg_act_max  = '0;
        a_wr_en      = '0;
        a_wr_addr    = '0;
        a_wr_data    = '0;
        w_wr_en      = '0;
        w_wr_addr    = '0;
        w_wr_data    = '0;
        i_wr_en      = '0;
        i_wr_addr    = '0;
        i_wr_data    = '0;
        p_wr_en      = '0;
        p_wr_addr    = '0;
        p_wr_bias    = '0;
        p_wr_mult    = '0;
        p_wr_shift   = '0;
        y_rd_en      = '0;
        y_rd_addr    = '0;
        void'($value$plusargs("TEST=%s", test_id));
        void'($value$plusargs("CFG=%s", cfg_id));
        void'($value$plusargs("SEED=%d", seed));
        void'($value$plusargs("VEC=%s", vector_path));
        verbose = $test$plusargs("VERBOSE");
        selfcheck = $test$plusargs("SELFCHECK");
        if (selfcheck) begin
            void'($value$plusargs("M_RESET=%d", inject_reset));
            void'($value$plusargs("M_BUSY=%d", inject_busy));
            void'($value$plusargs("M_DONE=%d", inject_done));
            void'($value$plusargs("M_ERR=%d", inject_err));
            void'($value$plusargs("M_IDLE=%d", inject_idle));
            void'($value$plusargs("M_READ=%d", inject_read));
            void'($value$plusargs("M_WRITE=%d", inject_write));
            expected_checks = {inject_read >= 0, inject_err >= 0, inject_done >= 0, inject_busy >= 0};
        end
        for (int kind = 0; kind < 4; kind++) caught[kind] = 0;
        case (test_id)
            "T01": title = "Specification examples";
            "T02": title = "Exhaustive selectors";
            "T03": title = "Layout, tiling and tails";
            "T04": title = "Numerical boundaries";
            "T05": title = "Invalid starts and recovery";
            "T06": title = "Timing and restart";
            "T07": title = "Concurrent buffer access";
            "T08": title = "Reset abort and recovery";
            "T09": title = "Random-lite soak";
            default: title = "";
        endcase
        $display("[INFO] TEST %s: %s seed=%0d cfg=%s", test_id, title, seed, cfg_id);

        if ($test$plusargs("WAVE")) begin
            $dumpfile("wave.vcd");
            $dumpvars(1);
        end
        if (title == "" || cfg_id != $sformatf("arr%0d", ARR) || vector_path == "") begin
            errors++;
            $display("[FAIL] invocation test=%s seed=%0d cfg=%s position=0 cycle=0 expected=valid_plusargs observed=invalid spec=§3",
                     test_id, seed, cfg_id);
        end else begin
            fd = $fopen(vector_path, "r");
            if (fd == 0) begin
                errors++;
                $display("[FAIL] vector open test=%s seed=%0d cfg=%s position=0 cycle=0 expected=file observed=%s spec=§7",
                         test_id, seed, cfg_id, vector_path);
            end else begin
                do_reset();
                replay_case(fd);
                $fclose(fd);
                @(posedge clk);
                #1ns;
            end
        end

        // Report result
        live.report_counts();
        errors += live.failures();
        if (selfcheck) begin
            fault.report_counts();
            for (int kind = 0; kind < 4; kind++) begin
                $display("[INFO] SCOREBOARD kind=%0d detected=%0d", kind, caught[kind]);
                if (expected_checks[kind] && caught[kind] !== 1) errors++;
            end
        end
        if (errors === 0) begin
            $display("ALL TESTS PASSED");
        end else begin
            $display("TEST FINISHED WITH %0d ERRORS", errors);
        end
        $stop;
    end
endmodule
