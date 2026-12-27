// =============================================================================
// File    : tb_rtl_basic.sv
// Purpose : Small self-checking regression for sparse_gemm_top, derived from
//           docs/SPEC.md (Appendix A examples and sections 3 to 8).
// Parameters:
//   ARR (int, default 8) : array size passed to the DUT (8 or 16).
// Ports   : none (top-level testbench).
// Operation:
//   Inputs are driven on the falling clock edge and outputs are sampled on the
//   falling edge, so a sample equals the value "in cycle c" of spec 7.1.
//   Every operation is checked cycle by cycle (busy/done/err) against T_end of
//   TIM-001; Y is read back through the port and compared per lane.
//   Expected values are Appendix A numbers or are computed from the written
//   operands with the rules of spec sections 4 and 6.
// Test cases:
//   T01 reset values     : outputs are 0 in reset, start is ignored (RST-001)
//   T02 unwritten groups : groups beyond K never written, K below and across a
//                          K tile, no unknowns in Y (FUNC-009, FUNC-004).
//                          Runs first so those words are still unwritten; only
//                          a four-state simulator can detect a failure.
//   T03 A.1 shift 0      : sparse example, T_end = 31 for ARR = 8
//   T04 A.1 shift 1      : sparse example, ties to even on +/- values
//   T05 A.2              : dense example with masked positions k >= K
//   T06 clamp            : negative tie, zero-point, inverted clamp (NUM-005..007)
//   T07 A.3 latency      : dense and sparse T_end (160 and 94 for ARR = 8)
//   T08 tiling sparse    : several K tiles, N tiles and m-blocks
//   T09 tiling dense     : same for dense mode
//   T10 untouched Y      : words with m >= M or nt >= NT do not change (FUNC-008)
//   T11 busy             : start and buffer writes are ignored (TIM-006, TIM-007)
//   T12 start in done    : valid then invalid start in the done cycle (7.5)
//   T13 invalid config   : done and err in cycle 1, Y unchanged (7.4, ERR-001/002)
//   T14 write with start : data written in the start cycle is used (TIM-008)
//   T15 reset            : idle reset keeps buffers, abort in flight gives no
//                          done, operation after reload is correct (section 8)
// Output  : "ALL TESTS PASSED" or "TEST FINISHED WITH n ERRORS".
// =============================================================================
`timescale 1ns/1ps

module tb_rtl_basic #(parameter int ARR = 8);

  // Same defaults as spec 3.1.
  localparam int MAX_M  = 64;
  localparam int MAX_K  = 128;
  localparam int MAX_N  = 64;
  localparam int M_BLK  = 16;
  localparam int KS     = MAX_K / (2 * ARR);
  localparam int NT_MAX = MAX_N / ARR;
  localparam int WD     = (MAX_K / 2) * NT_MAX;

  // DUT connections, named as the ports of spec 3.2.
  logic                          clk;
  logic                          rst_n;
  logic                          start;
  logic                          cfg_sparse;
  logic [$clog2(MAX_M+1)-1:0]    cfg_m;
  logic [$clog2(MAX_K+1)-1:0]    cfg_k;
  logic [$clog2(MAX_N+1)-1:0]    cfg_n;
  logic signed [7:0]             cfg_out_zp, cfg_act_min, cfg_act_max;
  logic                          busy, done, err;
  logic                          a_wr_en, w_wr_en, i_wr_en, p_wr_en, y_rd_en;
  logic [$clog2(MAX_M*KS)-1:0]   a_wr_addr;
  logic [32*ARR-1:0]             a_wr_data;
  logic [$clog2(WD)-1:0]         w_wr_addr, i_wr_addr;
  logic [16*ARR-1:0]             w_wr_data;
  logic [4*ARR-1:0]              i_wr_data;
  logic [$clog2(MAX_N)-1:0]      p_wr_addr;
  logic signed [31:0]            p_wr_bias;
  logic [30:0]                   p_wr_mult;
  logic [5:0]                    p_wr_shift;
  logic [$clog2(MAX_M*NT_MAX)-1:0] y_rd_addr;
  logic [8*ARR-1:0]              y_rd_data;

  int errors;

  sparse_gemm_top #(.ARR(ARR)) dut (.*);

  // 10 ns clock.
  initial clk = 1'b0;
  always #5 clk = ~clk;

  // Watchdog so that a missing done cannot hang the run.
  initial begin
    #5_000_000;
    $display("TEST FINISHED WITH %0d ERRORS (timeout)", errors + 1);
    $finish;
  end

  // Count and report one failed check.
  task automatic check(input bit ok, input string msg);
    if (!ok) begin
      errors++;
      if (errors <= 20) $display("  FAIL: %s (time %0t)", msg, $time);
    end
  endtask

  // ---------------------------------------------------------------------------
  // Host accesses. All start and end on a falling edge.
  // ---------------------------------------------------------------------------
  task automatic wr_a(input int addr, input logic [32*ARR-1:0] data);
    a_wr_en = 1'b1; a_wr_addr = $bits(a_wr_addr)'(addr); a_wr_data = data;
    @(negedge clk);
    a_wr_en = 1'b0;
  endtask

  task automatic wr_w(input int addr, input logic [16*ARR-1:0] data);
    w_wr_en = 1'b1; w_wr_addr = $bits(w_wr_addr)'(addr); w_wr_data = data;
    @(negedge clk);
    w_wr_en = 1'b0;
  endtask

  task automatic wr_i(input int addr, input logic [4*ARR-1:0] data);
    i_wr_en = 1'b1; i_wr_addr = $bits(i_wr_addr)'(addr); i_wr_data = data;
    @(negedge clk);
    i_wr_en = 1'b0;
  endtask

  task automatic wr_p(input int n, input int bias, input int mult, input int shift);
    p_wr_en = 1'b1; p_wr_addr = $bits(p_wr_addr)'(n);
    p_wr_bias = bias; p_wr_mult = 31'(mult); p_wr_shift = 6'(shift);
    @(negedge clk);
    p_wr_en = 1'b0;
  endtask

  // Read one Y word; data is valid one cycle after the request (TIM-004).
  task automatic rd_y(input int addr, output logic [8*ARR-1:0] data);
    y_rd_en = 1'b1; y_rd_addr = $bits(y_rd_addr)'(addr);
    @(negedge clk);
    y_rd_en = 1'b0;
    data = y_rd_data;
  endtask

  // Signed value of one Y lane.
  function automatic int lane(input logic [8*ARR-1:0] word, input int c);
    logic signed [7:0] b;
    b = word[8*c +: 8];
    return int'(b);
  endfunction

  // ---------------------------------------------------------------------------
  // Operation control
  // ---------------------------------------------------------------------------
  // T_end of TIM-001.
  function automatic int t_end(input bit sparse, input int m, input int k, input int n);
    int tk, kt, nt, total, r;
    tk    = (sparse ? 4 : 2) * ARR;
    kt    = (k + tk - 1) / tk;
    nt    = (n + ARR - 1) / ARR;
    total = ARR + 1;
    for (int base = 0; base < m; base += M_BLK) begin
      r = (m - base > M_BLK) ? M_BLK : m - base;
      total += nt * kt * (1 + r + 2 * ARR) + nt * (r + 3);
    end
    return total;
  endfunction

  // Present a start in the current cycle (cycle 0).
  task automatic drive_start(input bit sparse, input int m, input int k, input int n);
    start = 1'b1; cfg_sparse = sparse;
    cfg_m = $bits(cfg_m)'(m); cfg_k = $bits(cfg_k)'(k); cfg_n = $bits(cfg_n)'(n);
  endtask

  // Follow a valid operation from cycle 1 and end in its done cycle. The cfg
  // inputs are scrambled after the start to show they are sampled once.
  task automatic follow_run(input int te, input string tag);
    int bad;
    bad = 0;
    for (int c = 1; c <= te; c++) begin
      @(negedge clk);
      if (c == 1) begin
        start = 1'b0; cfg_sparse = ~cfg_sparse; cfg_m = '0; cfg_k = '0; cfg_n = '0;
      end
      if (busy !== 1'b1 || done !== 1'b0 || err !== 1'b0) bad++;
    end
    check(bad == 0, $sformatf("%s: busy/done/err wrong in %0d cycles", tag, bad));
    @(negedge clk);
    check(done === 1'b1 && busy === 1'b0 && err === 1'b0,
          $sformatf("%s: no done in cycle T_end+1 = %0d", tag, te + 1));
  endtask

  // Run one valid operation and check that done lasts exactly one cycle.
  task automatic run_op(input bit sparse, input int m, input int k, input int n,
                        input string tag);
    drive_start(sparse, m, k, n);
    follow_run(t_end(sparse, m, k, n), tag);
    @(negedge clk);
    check(done === 1'b0 && busy === 1'b0 && err === 1'b0, {tag, ": done longer than 1 cycle"});
  endtask

  // Check the response to an invalid start, from cycle 1 (spec 7.4).
  task automatic follow_invalid(input string tag);
    @(negedge clk);
    start = 1'b0;
    check(done === 1'b1 && err === 1'b1 && busy === 1'b0, {tag, ": invalid cfg response"});
  endtask

  // ---------------------------------------------------------------------------
  // Operand patterns used by the tiling tests. a_val is A[m][k]; v_val/i_val
  // give the two weight values and indices of group rg in column n. Index pairs
  // include equal indices (FUNC-005).
  // ---------------------------------------------------------------------------
  function automatic int a_val(input int m, input int k);
    return ((m * 7 + k * 3) % 23) - 11;
  endfunction

  function automatic int v_val(input int rg, input int n, input int s);
    return (s == 0) ? ((rg * 5 + n) % 7) - 3 : ((rg + n * 3) % 5) - 2;
  endfunction

  function automatic int i_val(input int rg, input int n, input int s);
    return (s == 0) ? (rg + n) % 4 : (rg * 3 + n + 1) % 4;
  endfunction

  function automatic int bias_val(input int n);
    return (n * 3) - 10;
  endfunction

  // Expected Y of the pattern operands with mult=1, shift=0, out_zp=0 and the
  // full clamp range (spec 4.1 and 6).
  function automatic int exp_y(input bit sparse, input int m, input int k, input int n);
    int g, acc, sel, p;
    g   = sparse ? 4 : 2;
    acc = bias_val(n);
    for (int rg = 0; g * rg < k; rg++) begin
      for (int s = 0; s < 2; s++) begin
        sel = sparse ? i_val(rg, n, s) : s;
        p   = g * rg + sel;
        if (p < k) acc += v_val(rg, n, s) * a_val(m, p);
      end
    end
    if (acc > 127)  acc = 127;
    if (acc < -128) acc = -128;
    return acc;
  endfunction

  // Write the pattern operands for a (sparse, M, K, N) operation. Positions that
  // the DUT must ignore (k >= K, n >= N) are filled with a non-zero value.
  task automatic load_pattern(input bit sparse, input int m, input int k, input int n);
    int g, tk, kt_n, nt_n, rg, col, p;
    logic [32*ARR-1:0] ad;
    logic [16*ARR-1:0] wd;
    logic [4*ARR-1:0]  idx;
    g    = sparse ? 4 : 2;
    tk   = g * ARR;
    kt_n = (k + tk - 1) / tk;
    nt_n = (n + ARR - 1) / ARR;
    for (int mm = 0; mm < m; mm++) begin
      for (int kt = 0; kt < kt_n; kt++) begin
        for (int j = 0; j < 4 * ARR; j++) begin
          p = kt * tk + j;
          ad[8*j +: 8] = (j < tk && p < k) ? 8'(a_val(mm, p)) : 8'h7F;
        end
        wr_a(mm * KS + kt, ad);
      end
    end
    for (rg = 0; g * rg < k; rg++) begin
      for (int nt = 0; nt < nt_n; nt++) begin
        for (int c = 0; c < ARR; c++) begin
          col = nt * ARR + c;
          for (int s = 0; s < 2; s++) begin
            wd[8*(2*c+s) +: 8]  = (col < n) ? 8'(v_val(rg, col, s)) : 8'h55;
            idx[4*c+2*s +: 2]   = 2'(i_val(rg, col, s));
          end
        end
        wr_w(rg * NT_MAX + nt, wd);
        wr_i(rg * NT_MAX + nt, idx);
      end
    end
    for (int c = 0; c < n; c++) wr_p(c, bias_val(c), 1, 0);
  endtask

  // Compare every Y word of the operation, including the lanes with n >= N.
  task automatic check_pattern(input bit sparse, input int m, input int k, input int n,
                               input string tag);
    logic [8*ARR-1:0] word;
    int col, exp, bad;
    bad = 0;
    for (int mm = 0; mm < m; mm++) begin
      for (int nt = 0; nt * ARR < n; nt++) begin
        rd_y(mm * NT_MAX + nt, word);
        for (int c = 0; c < ARR; c++) begin
          col = nt * ARR + c;
          exp = (col < n) ? exp_y(sparse, mm, k, col) : 0;
          if ($isunknown(word[8*c +: 8]) || lane(word, c) != exp) begin
            bad++;
            if (bad <= 3) $display("  %s: Y[%0d][%0d] got %0d exp %0d", tag, mm, col,
                                   lane(word, c), exp);
          end
        end
      end
    end
    check(bad == 0, $sformatf("%s: %0d wrong lanes", tag, bad));
  endtask

  // Load, run and check one pattern operation.
  task automatic pattern_op(input bit sparse, input int m, input int k, input int n,
                            input string tag);
    load_pattern(sparse, m, k, n);
    run_op(sparse, m, k, n, tag);
    check_pattern(sparse, m, k, n, tag);
  endtask

  // Check Y word 0 of a two-column example: lanes 0 and 1, all others zero.
  task automatic check_two(input int e0, input int e1, input string tag);
    logic [8*ARR-1:0] word;
    int exp;
    bit ok;
    rd_y(0, word);
    ok = !$isunknown(word);
    for (int c = 0; c < ARR; c++) begin
      exp = (c == 0) ? e0 : (c == 1) ? e1 : 0;
      if (lane(word, c) != exp) ok = 0;
    end
    check(ok, $sformatf("%s: got %0d,%0d exp %0d,%0d (word %h)", tag,
                        lane(word, 0), lane(word, 1), e0, e1, word));
  endtask

  // Operands of Appendix A.1 and A.2 (A row 0 is shared). Addresses of group 1
  // are NT_MAX (8 for ARR = 8, as printed in the appendix).
  task automatic load_a1();
    wr_a(0, (32*ARR)'(64'h08FA04010207FD05));
    wr_w(0, (16*ARR)'(32'h0601FE04));
    wr_i(0, (4*ARR)'(8'h8D));
    wr_w(NT_MAX, (16*ARR)'(32'h02FB0103));
    wr_i(NT_MAX, (4*ARR)'(8'h9C));
    wr_p(0, 0, 1, 0);
    wr_p(1, 0, 1, 0);
  endtask

  task automatic load_a2();
    wr_a(0, (32*ARR)'(64'h08FA04010207FD05));
    wr_w(0, (16*ARR)'(32'h00FF0201));
    wr_w(NT_MAX, (16*ARR)'(32'h01010403));
    wr_p(0, 0, 1, 0);
    wr_p(1, 0, 1, 0);
  endtask

  // ---------------------------------------------------------------------------
  // Test sequence
  // ---------------------------------------------------------------------------
  initial begin
    logic [8*ARR-1:0] word, keep;
    logic [32*ARR-1:0] ad;
    int te, exp;

    errors = 0;
    rst_n = 1'b0; start = 1'b0; cfg_sparse = 1'b0;
    cfg_m = '0; cfg_k = '0; cfg_n = '0;
    cfg_out_zp = 8'sd0; cfg_act_min = -8'sd128; cfg_act_max = 8'sd127;
    a_wr_en = 0; w_wr_en = 0; i_wr_en = 0; p_wr_en = 0; y_rd_en = 0;
    a_wr_addr = '0; a_wr_data = '0; w_wr_addr = '0; w_wr_data = '0;
    i_wr_addr = '0; i_wr_data = '0; p_wr_addr = '0; p_wr_bias = '0;
    p_wr_mult = '0; p_wr_shift = '0; y_rd_addr = '0;

    $display("T01 reset values");
    @(negedge clk);
    drive_start(1'b1, 1, 8, 2);
    repeat (3) begin
      @(negedge clk);
      check(busy === 1'b0 && done === 1'b0 && err === 1'b0, "T01: outputs not 0 in reset");
    end
    start = 1'b0;
    rst_n = 1'b1;
    @(negedge clk);
    check(busy === 1'b0 && done === 1'b0, "T01: start in reset was not ignored");

    $display("T02 unwritten groups (FUNC-009)");
    // Sparse, K below one K tile: only groups 0 and 1 exist.
    pattern_op(1'b1, 2, 8, 2, "T02 sparse K=8");
    // Dense, partly written group: K=7 needs groups 0..3.
    pattern_op(1'b0, 2, 7, ARR, "T02 dense K=7");
    // Sparse, second K tile mostly empty; A lanes beyond K are left unknown.
    load_pattern(1'b1, 2, 4 * ARR + 3, 3);
    for (int mm = 0; mm < 2; mm++) begin
      ad = 'x;
      for (int j = 0; j < 3; j++) ad[8*j +: 8] = 8'(a_val(mm, 4 * ARR + j));
      wr_a(mm * KS + 1, ad);
    end
    run_op(1'b1, 2, 4 * ARR + 3, 3, "T02 two tiles");
    check_pattern(1'b1, 2, 4 * ARR + 3, 3, "T02 two tiles");

    $display("T03 A.1 sparse, shift 0");
    load_a1();
    check(ARR != 8 || t_end(1'b1, 1, 8, 2) == 31, "T03: T_end formula");
    run_op(1'b1, 1, 8, 2, "T03");
    check_two(-5, 15, "T03");

    $display("T04 A.1 sparse, shift 1");
    wr_p(0, 0, 1, 1);
    wr_p(1, 0, 1, 1);
    run_op(1'b1, 1, 8, 2, "T04");
    check_two(-2, 8, "T04");

    $display("T05 A.2 dense");
    load_a2();
    run_op(1'b0, 1, 4, 2, "T05");
    check_two(28, 4, "T05");

    $display("T06 negative tie, zero-point and clamp");
    // A.1 acc = -5, 15. bias -> -7, 15; /2 gives -3.5 -> -4 and 7.5 -> 8.
    load_a1();
    wr_p(0, -2, 1, 1);
    wr_p(1, 0, 1, 1);
    run_op(1'b1, 1, 8, 2, "T06a");
    check_two(-4, 8, "T06a tie");
    cfg_out_zp = 8'sd10;
    run_op(1'b1, 1, 8, 2, "T06b");
    check_two(6, 18, "T06b zero-point");
    cfg_act_min = 8'sd20; cfg_act_max = 8'sd3;
    run_op(1'b1, 1, 8, 2, "T06c");
    check_two(3, 3, "T06c inverted clamp");
    cfg_out_zp = 8'sd0; cfg_act_min = -8'sd128; cfg_act_max = 8'sd127;
    // Saturation: acc + bias far outside INT8, and a large mult and shift.
    wr_p(0, -1000, 1, 0);
    wr_p(1, 1000, 1 << 30, 30);
    run_op(1'b1, 1, 8, 2, "T06d");
    check_two(-128, 127, "T06d saturation");

    $display("T07 A.3 latency");
    check(ARR != 8 || (t_end(1'b0, 16, 64, 8) == 160 && t_end(1'b1, 16, 64, 8) == 94),
          "T07: T_end formula");
    pattern_op(1'b0, 16, 64, 8, "T07 dense");
    pattern_op(1'b1, 16, 64, 8, "T07 sparse");

    $display("T08 tiling, sparse");
    pattern_op(1'b1, 2 * M_BLK + 3, MAX_K - ARR + 2, ARR + 3, "T08");

    $display("T09 tiling, dense");
    pattern_op(1'b0, M_BLK + 4, 5 * ARR + 1, 2 * ARR + 1, "T09");

    $display("T10 untouched Y words");
    // T09 wrote rows 0..M_BLK+3 and three column tiles; a 1 x 2 operation may
    // only change word 0.
    rd_y(1, keep);
    pattern_op(1'b1, 1, 8, 2, "T10");
    rd_y(1, word);
    check(word === keep, "T10: word with nt >= NT changed");
    rd_y(NT_MAX, word);
    check(lane(word, 0) == exp_y(1'b0, 1, 5 * ARR + 1, 0), "T10: word with m >= M changed");

    $display("T11 start and writes while busy");
    load_a1();
    te = t_end(1'b1, 1, 8, 2);
    drive_start(1'b1, 1, 8, 2);
    fork
      follow_run(te, "T11");
      begin
        repeat (3) @(negedge clk);
        // A second start and overwrites of every operand of the example.
        start = 1'b1;
        a_wr_en = 1; a_wr_addr = '0; a_wr_data = '1;
        w_wr_en = 1; w_wr_addr = '0; w_wr_data = '1;
        i_wr_en = 1; i_wr_addr = '0; i_wr_data = '0;
        p_wr_en = 1; p_wr_addr = '0; p_wr_bias = 32'sd100; p_wr_mult = 31'd1; p_wr_shift = '0;
        @(negedge clk);
        start = 0; a_wr_en = 0; w_wr_en = 0; i_wr_en = 0; p_wr_en = 0;
      end
    join
    @(negedge clk);
    check(busy === 1'b0 && done === 1'b0, "T11: start while busy was taken");
    check_two(-5, 15, "T11 first run");
    run_op(1'b1, 1, 8, 2, "T11 rerun");
    check_two(-5, 15, "T11 writes while busy");

    $display("T12 start in the done cycle");
    drive_start(1'b1, 1, 8, 2);
    follow_run(te, "T12 first");
    drive_start(1'b1, 1, 8, 2);
    follow_run(te, "T12 back to back");
    drive_start(1'b1, 1, 0, 2);
    follow_invalid("T12 invalid in done");
    // A held invalid start gives done in consecutive cycles.
    drive_start(1'b1, 1, 8, 0);
    follow_invalid("T12 consecutive invalid");
    @(negedge clk);
    check(done === 1'b0 && err === 1'b0, "T12: done not cleared");

    $display("T13 invalid configuration");
    rd_y(0, keep);
    drive_start(1'b1, 0, 8, 2);
    follow_invalid("T13 M=0");
    @(negedge clk);
    check(done === 1'b0 && err === 1'b0 && busy === 1'b0, "T13: response longer than 1 cycle");
    drive_start(1'b0, MAX_M + 1, 8, 2);
    follow_invalid("T13 M>MAX");
    @(negedge clk);
    drive_start(1'b0, 1, MAX_K + 1, 2);
    follow_invalid("T13 K>MAX");
    @(negedge clk);
    drive_start(1'b1, 1, 8, MAX_N + 1);
    follow_invalid("T13 N>MAX");
    repeat (4) @(negedge clk);
    rd_y(0, word);
    check(word === keep, "T13: Y changed by an invalid start");

    $display("T14 write in the start cycle");
    drive_start(1'b1, 1, 8, 2);
    p_wr_en = 1; p_wr_addr = '0; p_wr_bias = 32'sd20; p_wr_mult = 31'd1; p_wr_shift = '0;
    fork
      follow_run(te, "T14");
      begin
        @(negedge clk);
        p_wr_en = 0;
      end
    join
    check_two(15, 15, "T14 read in done cycle");

    $display("T15 reset");
    @(negedge clk);
    rst_n = 1'b0;
    repeat (2) @(negedge clk);
    rst_n = 1'b1;
    // Start on the first edge out of reset (RST-005), buffers unchanged (RST-004).
    run_op(1'b1, 1, 8, 2, "T15 after idle reset");
    check_two(15, 15, "T15 idle reset");
    // Abort an operation in the middle of STREAM / POST.
    load_pattern(1'b1, 20, 64, 8);
    drive_start(1'b1, 20, 64, 8);
    repeat (50) @(negedge clk);
    start = 1'b0;
    rst_n = 1'b0;
    #1;
    check(busy === 1'b0 && done === 1'b0 && err === 1'b0, "T15: abort not immediate");
    @(negedge clk);
    rst_n = 1'b1;
    exp = 0;
    repeat (t_end(1'b1, 20, 64, 8) + 4) begin
      @(negedge clk);
      if (done !== 1'b0 || busy !== 1'b0) exp++;
    end
    check(exp == 0, "T15: done or busy after an aborted operation");
    pattern_op(1'b1, 20, 64, 8, "T15 reload");

    // Result summary.
    if (errors == 0) $display("ALL TESTS PASSED");
    else             $display("TEST FINISHED WITH %0d ERRORS", errors);
    $finish;
  end

endmodule
