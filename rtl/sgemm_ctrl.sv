// =============================================================================
// File      : sgemm_ctrl.sv
// Purpose   : Control FSM and tile-loop sequencer (IDLE, LOAD_W, SWAP, STREAM,
//             POST, DONE). Generates buffer read addresses, masks, weight load
//             and swap, accumulator and post-processing controls.
// Parameters: ARR, MAX_M, MAX_K, MAX_N, M_BLK - as on sparse_gemm_top
// Ports     : clk, rst_n                  in  - clock, async active-low reset
//             start, cfg_*                in  - spec 3.2
//             busy, done, err             out - spec 3.2
//             sparse, out_zp, act_min,
//             act_max                     out - configuration sampled at start
//             w_rd_en, w_rd_addr          out - weight and index read (cycle t)
//             w_ld_en, w_ld_row           out - shadow load of the read data (t+1)
//             w_ld_mask  [ARR]            out - per column: element is used
//             w_swap                      out - active <= shadow (SWAP)
//             a_rd_en, a_rd_addr          out - A read (cycle t)
//             a_vld                       out - A read data is valid (t+1)
//             a_mask     [4*ARR]          out - per A lane: position is used
//             acc_wr_en/row/first,
//             acc_rd_row                  out - accumulator bank control
//             pp_vld, pp_addr, pp_lane_en out - post-processing row input
//             p_rd_nt                     out - P-table column tile
// Operation : Cycle 0 is an accepted start (IDLE or DONE). Valid cfg: LOAD_W
//             (ARR+1), then per (mb, nt): [SWAP (1), STREAM (R_mb+2*ARR)] x KT,
//             POST (R_mb+3); then DONE (1). In STREAM with first cycle s, A row
//             m is read at s+m and accumulated at s+m+2*ARR; the weights of the
//             next tile are read at s..s+ARR-1. In POST with first cycle p, row
//             m is read at p+m and written to Y at p+m+3.
//             Invalid cfg: DONE directly (done = err = 1 in cycle 1).
//             Reset clears the FSM, counters, err and read qualifiers.
// Spec refs : 5, FUNC-004, FUNC-007, FUNC-009, TIM-001 to TIM-006, 7.4, 7.5,
//             ERR-001, ERR-002, RST-001, RST-002, RST-005
// =============================================================================
module sgemm_ctrl
  import sgemm_pkg::*;
#(
  parameter int ARR    = 8,
  parameter int MAX_M  = 64,
  parameter int MAX_K  = 128,
  parameter int MAX_N  = 64,
  parameter int M_BLK  = 16,
  // Derived (do not override).
  parameter int KS     = MAX_K / (PE_VALS * ARR),   // A words per row
  parameter int NT_MAX = MAX_N / ARR,
  parameter int M_CW   = $clog2(MAX_M + 1),
  parameter int K_CW   = $clog2(MAX_K + 1),
  parameter int N_CW   = $clog2(MAX_N + 1),
  parameter int A_AW   = addr_w(MAX_M * KS),
  parameter int W_AW   = addr_w((MAX_K / PE_VALS) * NT_MAX),
  parameter int Y_AW   = addr_w(MAX_M * NT_MAX),
  parameter int NT_W   = addr_w(NT_MAX),
  parameter int ARR_W  = addr_w(ARR),
  parameter int ROW_W  = addr_w(M_BLK)
) (
  input  logic                        clk,
  input  logic                        rst_n,
  // Spec 3.2 control and configuration
  input  logic                        start,
  input  logic                        cfg_sparse,
  input  logic [M_CW-1:0]             cfg_m,
  input  logic [K_CW-1:0]             cfg_k,
  input  logic [N_CW-1:0]             cfg_n,
  input  logic signed [DATA_W-1:0]    cfg_out_zp,
  input  logic signed [DATA_W-1:0]    cfg_act_min,
  input  logic signed [DATA_W-1:0]    cfg_act_max,
  output logic                        busy,
  output logic                        done,
  output logic                        err,
  // Sampled configuration
  output logic                        sparse,
  output logic signed [DATA_W-1:0]    out_zp,
  output logic signed [DATA_W-1:0]    act_min,
  output logic signed [DATA_W-1:0]    act_max,
  // Weight/index read and shadow load
  output logic                        w_rd_en,
  output logic [W_AW-1:0]             w_rd_addr,
  output logic                        w_ld_en,
  output logic [ARR_W-1:0]            w_ld_row,
  output logic [ARR-1:0]              w_ld_mask,
  output logic                        w_swap,
  // A buffer read and qualifiers
  output logic                        a_rd_en,
  output logic [A_AW-1:0]             a_rd_addr,
  output logic                        a_vld,
  output logic [GRP_SPARSE*ARR-1:0]   a_mask,
  // Accumulator bank
  output logic                        acc_wr_en,
  output logic [ROW_W-1:0]            acc_wr_row,
  output logic                        acc_wr_first,
  output logic [ROW_W-1:0]            acc_rd_row,
  // Post-processing input
  output logic                        pp_vld,
  output logic [Y_AW-1:0]             pp_addr,
  output logic [ARR-1:0]              pp_lane_en,
  output logic [NT_W-1:0]             p_rd_nt
);

  // ---------------------------------------------------------------------------
  // Derived constants
  // ---------------------------------------------------------------------------
  localparam int MB_MAX = (MAX_M + M_BLK - 1) / M_BLK;
  localparam int KT_W   = addr_w(KS);
  localparam int MB_W   = addr_w(MB_MAX);
  // WHY 32: index arithmetic width that covers every address product.
  localparam int CALC_W = 32;
  localparam int PP_LAT = 3;                      // post-processing stages
  // The longest state is STREAM with R_mb + 2*ARR <= M_BLK + 2*ARR cycles.
  localparam int CNT_W  = $clog2(M_BLK + 2 * ARR + 1);

  localparam logic [CNT_W-1:0] CNT_ARR      = CNT_W'(ARR);
  localparam logic [CNT_W-1:0] CNT_2ARR     = CNT_W'(2 * ARR);
  localparam logic [CNT_W-1:0] CNT_STR_TAIL = CNT_W'(2 * ARR - 1);
  localparam logic [CNT_W-1:0] CNT_PP_TAIL  = CNT_W'(PP_LAT - 1);
  localparam logic [CNT_W-1:0] CNT_M_BLK    = CNT_W'(M_BLK);
  localparam logic [M_CW-1:0]  M_BASE_STEP  = M_CW'(M_BLK);

  // ---------------------------------------------------------------------------
  // State and registers
  // ---------------------------------------------------------------------------
  state_t                   state_q, state_d;
  logic [CNT_W-1:0]         cnt_q;        // cycle index inside the current state
  logic [KT_W-1:0]          kt_q;
  logic [NT_W-1:0]          nt_q;
  logic [MB_W-1:0]          mb_q;
  logic [M_CW-1:0]          m_base_q;     // mb * M_BLK
  logic                     err_q;

  logic                     sparse_q;
  logic [M_CW-1:0]          cfg_m_q;
  logic [K_CW-1:0]          cfg_k_q;
  logic [N_CW-1:0]          cfg_n_q;
  logic [KT_W-1:0]          kt_last_q;    // KT - 1
  logic [NT_W-1:0]          nt_last_q;    // NT - 1
  logic [MB_W-1:0]          mb_last_q;    // MB - 1
  logic signed [DATA_W-1:0] out_zp_q, act_min_q, act_max_q;

  // Read qualifiers, delayed one cycle to align with synchronous read data.
  logic                       w_ld_en_q;
  logic [ARR_W-1:0]           w_ld_row_q;
  logic [ARR-1:0]             w_ld_mask_q;
  logic                       a_vld_q;
  logic [GRP_SPARSE*ARR-1:0]  a_mask_q;

  // ---------------------------------------------------------------------------
  // Combinational helpers
  // ---------------------------------------------------------------------------
  logic                       idle_like;     // IDLE or DONE: start is accepted
  logic                       start_acc;
  logic                       cfg_valid;
  logic [CALC_W-1:0]          tk_start;      // K positions per tile at start
  logic [CALC_W-1:0]          grp;           // G of the running operation
  logic [CALC_W-1:0]          tk;            // TK of the running operation
  logic [M_CW-1:0]            m_rem;
  logic [CNT_W-1:0]           rows;          // R_mb
  logic                       last_cnt;      // last cycle of the current state
  logic                       kt_is_last, nt_is_last, mb_is_last;
  logic                       has_next_tile;
  logic [KT_W-1:0]            tile_kt;       // weight tile read this cycle
  logic [NT_W-1:0]            tile_nt;
  logic [ARR-1:0]             w_mask_d;
  logic [GRP_SPARSE*ARR-1:0]  a_mask_d;

  assign idle_like = (state_q == ST_IDLE) || (state_q == ST_DONE);
  assign start_acc = start && idle_like;
  // ERR-001: each of M, K, N must be in 1..MAX.
  // WHY waiver: when a MAX is all ones in its cfg width (e.g. MAX_M = 1) the
  // upper-bound compare is constant for that parameter set only.
  /* verilator lint_off CMPCONST */
  assign cfg_valid = (cfg_m != '0) && (CALC_W'(cfg_m) <= CALC_W'(MAX_M)) &&
                     (cfg_k != '0) && (CALC_W'(cfg_k) <= CALC_W'(MAX_K)) &&
                     (cfg_n != '0) && (CALC_W'(cfg_n) <= CALC_W'(MAX_N));
  /* verilator lint_on CMPCONST */

  assign tk_start = CALC_W'(ARR) * (cfg_sparse ? CALC_W'(GRP_SPARSE) : CALC_W'(GRP_DENSE));
  assign grp      = sparse_q ? CALC_W'(GRP_SPARSE) : CALC_W'(GRP_DENSE);
  assign tk       = CALC_W'(ARR) * grp;

  // R_mb = min(M_BLK, M - mb*M_BLK).
  always_comb begin
    m_rem = cfg_m_q - m_base_q;
    rows  = (CALC_W'(m_rem) > CALC_W'(M_BLK)) ? CNT_M_BLK : CNT_W'(m_rem);
  end

  assign kt_is_last    = (kt_q == kt_last_q);
  assign nt_is_last    = (nt_q == nt_last_q);
  assign mb_is_last    = (mb_q == mb_last_q);
  assign has_next_tile = !(kt_is_last && nt_is_last && mb_is_last);

  // Last cycle of each state (durations of spec section 5).
  always_comb begin
    unique case (state_q)
      ST_LOAD_W: last_cnt = (cnt_q == CNT_ARR);                   // ARR+1
      ST_STREAM: last_cnt = (cnt_q == rows + CNT_STR_TAIL);       // R+2*ARR
      ST_POST:   last_cnt = (cnt_q == rows + CNT_PP_TAIL);        // R+3
      default:   last_cnt = 1'b1;                                 // SWAP
    endcase
  end

  // ---------------------------------------------------------------------------
  // FSM next-state logic
  // ---------------------------------------------------------------------------
  always_comb begin
    state_d = state_q;
    unique case (state_q)
      // DONE counts as idle: a start in the done cycle is accepted (7.5).
      ST_IDLE, ST_DONE: begin
        if (start_acc) state_d = cfg_valid ? ST_LOAD_W : ST_DONE;
        else           state_d = ST_IDLE;
      end
      ST_LOAD_W: if (last_cnt) state_d = ST_SWAP;
      ST_SWAP:   state_d = ST_STREAM;
      ST_STREAM: if (last_cnt) state_d = kt_is_last ? ST_POST : ST_SWAP;
      ST_POST:   if (last_cnt) state_d = (nt_is_last && mb_is_last) ? ST_DONE : ST_SWAP;
      default:   state_d = ST_IDLE;
    endcase
  end

  // State register (control: asynchronous reset).
  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) state_q <= ST_IDLE;
    else        state_q <= state_d;
  end

  // Loop counters and error flag (control: asynchronous reset).
  // Loop order: mb (outer), nt, kt, row.
  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      cnt_q    <= '0;
      kt_q     <= '0;
      nt_q     <= '0;
      mb_q     <= '0;
      m_base_q <= '0;
      err_q    <= 1'b0;
    end else begin
      // The cycle counter restarts on every state change.
      cnt_q <= (state_d != state_q) ? '0 : cnt_q + CNT_W'(1);

      if (start_acc) begin
        kt_q     <= '0;
        nt_q     <= '0;
        mb_q     <= '0;
        m_base_q <= '0;
        err_q    <= !cfg_valid;
      end else if (state_q == ST_STREAM && last_cnt && !kt_is_last) begin
        kt_q <= kt_q + KT_W'(1);
      end else if (state_q == ST_POST && last_cnt) begin
        kt_q <= '0;
        if (!nt_is_last) begin
          nt_q <= nt_q + NT_W'(1);
        end else if (!mb_is_last) begin
          nt_q     <= '0;
          mb_q     <= mb_q + MB_W'(1);
          m_base_q <= m_base_q + M_BASE_STEP;
        end
      end
    end
  end

  // Configuration, sampled only at an accepted start (TIM-005). No reset. The
  // tile limits are meaningless for an invalid cfg, which never uses them.
  always_ff @(posedge clk) begin
    if (start_acc) begin
      sparse_q  <= cfg_sparse;
      cfg_m_q   <= cfg_m;
      cfg_k_q   <= cfg_k;
      cfg_n_q   <= cfg_n;
      kt_last_q <= KT_W'((CALC_W'(cfg_k) - CALC_W'(1)) / tk_start);
      nt_last_q <= NT_W'((CALC_W'(cfg_n) - CALC_W'(1)) / CALC_W'(ARR));
      mb_last_q <= MB_W'((CALC_W'(cfg_m) - CALC_W'(1)) / CALC_W'(M_BLK));
      out_zp_q  <= cfg_out_zp;
      act_min_q <= cfg_act_min;
      act_max_q <= cfg_act_max;
    end
  end

  // ---------------------------------------------------------------------------
  // Weight tile loading. LOAD_W loads the first tile; each STREAM preloads the
  // next tile in loop order. The W tile depends only on (nt, kt), so the tile
  // after the last nt of an m-block is (0, 0) again.
  // ---------------------------------------------------------------------------
  always_comb begin
    if (state_q == ST_LOAD_W) begin
      tile_kt = kt_q;
      tile_nt = nt_q;
    end else if (!kt_is_last) begin
      tile_kt = kt_q + KT_W'(1);
      tile_nt = nt_q;
    end else begin
      tile_kt = '0;
      tile_nt = nt_is_last ? '0 : nt_q + NT_W'(1);
    end
  end

  // Read of array row cnt of the selected tile (group rg). A column is used only
  // if the group starts below K (FUNC-009) and n < N.
  always_comb begin
    logic [CALC_W-1:0] rg;
    logic              grp_vld;
    w_rd_en = ((state_q == ST_LOAD_W) || (state_q == ST_STREAM && has_next_tile))
              && (cnt_q < CNT_ARR);
    rg        = CALC_W'(tile_kt) * CALC_W'(ARR) + CALC_W'(cnt_q);
    grp_vld   = (rg * grp) < CALC_W'(cfg_k_q);
    w_rd_addr = W_AW'(rg * CALC_W'(NT_MAX) + CALC_W'(tile_nt));
    for (int c = 0; c < ARR; c++) begin
      w_mask_d[c] = grp_vld &&
                    (CALC_W'(tile_nt) * CALC_W'(ARR) + CALC_W'(c) < CALC_W'(cfg_n_q));
    end
  end

  // Read of local row cnt of the current (mb, kt). An A lane is used only if it
  // is inside the K tile of this mode and its position is below K (FUNC-004).
  always_comb begin
    a_rd_en   = (state_q == ST_STREAM) && (cnt_q < rows);
    a_rd_addr = A_AW'((CALC_W'(m_base_q) + CALC_W'(cnt_q)) * CALC_W'(KS) + CALC_W'(kt_q));
    for (int j = 0; j < GRP_SPARSE * ARR; j++) begin
      a_mask_d[j] = (CALC_W'(j) < tk) &&
                    (CALC_W'(kt_q) * tk + CALC_W'(j) < CALC_W'(cfg_k_q));
    end
  end

  // One-cycle alignment of the read enables (control: reset).
  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      w_ld_en_q <= 1'b0;
      a_vld_q   <= 1'b0;
    end else begin
      w_ld_en_q <= w_rd_en;
      a_vld_q   <= a_rd_en;
    end
  end

  // Row number and masks that travel with the read data (datapath: no reset).
  always_ff @(posedge clk) begin
    w_ld_row_q  <= cnt_q[ARR_W-1:0];
    w_ld_mask_q <= w_mask_d;
    a_mask_q    <= a_mask_d;
  end

  // ---------------------------------------------------------------------------
  // Accumulator update: row m enters the skew at s+m+1, so its aligned psum
  // is present at s+m+2*ARR. The first K tile overwrites, later tiles add.
  // ---------------------------------------------------------------------------
  assign acc_wr_en    = (state_q == ST_STREAM) && (cnt_q >= CNT_2ARR);
  assign acc_wr_row   = ROW_W'(cnt_q - CNT_2ARR);
  assign acc_wr_first = (kt_q == '0);

  // Post-processing feed: row m is read at p+m; its Y address and lane enables
  // (n < N, FUNC-007) travel with it through the pipeline.
  always_comb begin
    acc_rd_row = ROW_W'(cnt_q);
    pp_vld     = (state_q == ST_POST) && (cnt_q < rows);
    pp_addr    = Y_AW'((CALC_W'(m_base_q) + CALC_W'(cnt_q)) * CALC_W'(NT_MAX) + CALC_W'(nt_q));
    for (int c = 0; c < ARR; c++) begin
      pp_lane_en[c] = (CALC_W'(nt_q) * CALC_W'(ARR) + CALC_W'(c) < CALC_W'(cfg_n_q));
    end
  end

  // ---------------------------------------------------------------------------
  // Outputs
  // ---------------------------------------------------------------------------
  assign busy      = (state_q == ST_LOAD_W) || (state_q == ST_SWAP) ||
                     (state_q == ST_STREAM) || (state_q == ST_POST);
  assign done      = (state_q == ST_DONE);
  assign err       = (state_q == ST_DONE) && err_q;
  assign sparse    = sparse_q;
  assign out_zp    = out_zp_q;
  assign act_min   = act_min_q;
  assign act_max   = act_max_q;
  assign w_ld_en   = w_ld_en_q;
  assign w_ld_row  = w_ld_row_q;
  assign w_ld_mask = w_ld_mask_q;
  assign w_swap    = (state_q == ST_SWAP);
  assign a_vld     = a_vld_q;
  assign a_mask    = a_mask_q;
  assign p_rd_nt   = nt_q;

endmodule
