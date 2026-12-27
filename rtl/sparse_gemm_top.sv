// =============================================================================
// File      : sparse_gemm_top.sv
// Purpose   : INT8 GEMM accelerator with dense and 2:4 structured-sparse modes
//             and per-column requantization (top level).
// Parameters: ARR   - array is ARR x ARR, default 8 (8 or 16)
//             MAX_M - max M, default 64 (>= 1)
//             MAX_K - max K, default 128 (multiple of 4*ARR)
//             MAX_N - max N, default 64 (multiple of ARR)
//             M_BLK - accumulator rows, default 16 (1..MAX_M)
// Ports     : clk         in  1          - clock
//             rst_n       in  1          - async-assert active-low reset
//             start       in  1          - start request
//             cfg_sparse  in  1          - 1 = sparse, 0 = dense
//             cfg_m/k/n   in  clog2+1    - M, K, N
//             cfg_out_zp  in  8 signed   - output zero-point
//             cfg_act_min in  8 signed   - clamp lower bound
//             cfg_act_max in  8 signed   - clamp upper bound
//             busy        out 1          - operation in progress
//             done        out 1          - one-cycle completion pulse
//             err         out 1          - invalid configuration, with done
//             a_wr_*      in  32*ARR     - A buffer write port
//             w_wr_*      in  16*ARR     - weight buffer write port
//             i_wr_*      in  4*ARR      - index buffer write port
//             p_wr_*      in  32/31/6    - bias, mult, shift of column p_wr_addr
//             y_rd_en/addr in            - Y read request
//             y_rd_data   out 8*ARR      - Y word, valid one cycle after the read
// Operation : Module map:
//               sgemm_ctrl     - FSM, tile loops, addresses, masks, timing
//               sgemm_array    - PE grid (sgemm_pe) with skew and deskew
//               sgemm_acc_bank - M_BLK x ARR INT32 accumulators
//               sgemm_postproc - 3-stage bias/multiply, round, clamp
//             This module holds the buffers, gates host writes with !busy
//             (TIM-007, TIM-008), masks the read data and arranges the A word
//             into four activations per array row. done is in cycle T_end+1 of
//             TIM-001. Reset clears control state only.
// Spec refs : 3, 4, 5, 6, 7, 8
// =============================================================================
module sparse_gemm_top
  import sgemm_pkg::*;
#(
  parameter int ARR   = 8,
  parameter int MAX_M = 64,
  parameter int MAX_K = 128,
  parameter int MAX_N = 64,
  parameter int M_BLK = 16,
  // Derived (do not override): depths and widths of spec 3.1 and 3.2.
  parameter int KS      = MAX_K / (PE_VALS * ARR),
  parameter int NT_MAX  = MAX_N / ARR,
  parameter int WD      = (MAX_K / PE_VALS) * NT_MAX,
  parameter int A_DEPTH = MAX_M * KS,
  parameter int Y_DEPTH = MAX_M * NT_MAX,
  parameter int A_AW    = addr_w(A_DEPTH),
  parameter int W_AW    = addr_w(WD),
  parameter int P_AW    = addr_w(MAX_N),
  parameter int Y_AW    = addr_w(Y_DEPTH),
  parameter int A_W     = GRP_SPARSE * ARR * DATA_W,   // A word
  parameter int W_W     = PE_VALS * ARR * DATA_W,      // weight word
  parameter int I_W     = PE_VALS * ARR * SEL_W        // index word
) (
  input  logic                        clk,
  input  logic                        rst_n,
  // Control and configuration
  input  logic                        start,
  input  logic                        cfg_sparse,
  input  logic [$clog2(MAX_M+1)-1:0]  cfg_m,
  input  logic [$clog2(MAX_K+1)-1:0]  cfg_k,
  input  logic [$clog2(MAX_N+1)-1:0]  cfg_n,
  input  logic signed [DATA_W-1:0]    cfg_out_zp,
  input  logic signed [DATA_W-1:0]    cfg_act_min,
  input  logic signed [DATA_W-1:0]    cfg_act_max,
  output logic                        busy,
  output logic                        done,
  output logic                        err,
  // Buffer write ports
  input  logic                        a_wr_en,
  input  logic [A_AW-1:0]             a_wr_addr,
  input  logic [A_W-1:0]              a_wr_data,
  input  logic                        w_wr_en,
  input  logic [W_AW-1:0]             w_wr_addr,
  input  logic [W_W-1:0]              w_wr_data,
  input  logic                        i_wr_en,
  input  logic [W_AW-1:0]             i_wr_addr,
  input  logic [I_W-1:0]              i_wr_data,
  input  logic                        p_wr_en,
  input  logic [P_AW-1:0]             p_wr_addr,
  input  logic signed [ACC_W-1:0]     p_wr_bias,
  input  logic [MULT_W-1:0]           p_wr_mult,
  input  logic [SHIFT_W-1:0]          p_wr_shift,
  // Y read port
  input  logic                        y_rd_en,
  input  logic [Y_AW-1:0]             y_rd_addr,
  output logic [ARR*DATA_W-1:0]       y_rd_data
);

  localparam int CALC_W = 32;            // index arithmetic width for P decode
  localparam int NT_W   = addr_w(NT_MAX);
  localparam int ARR_W  = addr_w(ARR);
  localparam int ROW_W  = addr_w(M_BLK);

  // ---------------------------------------------------------------------------
  // Buffers (plain arrays, not reset). P is banked by column tile so that the
  // ARR parameter sets of one tile are read together in POST.
  // ---------------------------------------------------------------------------
  logic [A_W-1:0]           a_mem [A_DEPTH];
  logic [W_W-1:0]           w_mem [WD];
  logic [I_W-1:0]           i_mem [WD];
  logic [ARR*DATA_W-1:0]    y_mem [Y_DEPTH];
  logic [ARR*ACC_W-1:0]     p_bias_mem  [NT_MAX];
  logic [ARR*MULT_W-1:0]    p_mult_mem  [NT_MAX];
  logic [ARR*SHIFT_W-1:0]   p_shift_mem [NT_MAX];

  // ---------------------------------------------------------------------------
  // Controller and datapath wires
  // ---------------------------------------------------------------------------
  logic                     sparse;
  logic signed [DATA_W-1:0] out_zp, act_min, act_max;
  logic                     w_rd_en, w_ld_en, w_swap;
  logic [W_AW-1:0]          w_rd_addr;
  logic [ARR_W-1:0]         w_ld_row;
  logic [ARR-1:0]           w_ld_mask;
  logic                     a_rd_en, a_vld;
  logic [A_AW-1:0]          a_rd_addr;
  logic [GRP_SPARSE*ARR-1:0] a_mask;
  logic                     acc_wr_en, acc_wr_first;
  logic [ROW_W-1:0]         acc_wr_row, acc_rd_row;
  logic                     pp_vld;
  logic [Y_AW-1:0]          pp_addr;
  logic [ARR-1:0]           pp_lane_en;
  logic [NT_W-1:0]          p_rd_nt;

  logic [A_W-1:0]           a_rdata, a_bus;
  logic [W_W-1:0]           w_rdata, w_ld_val;
  logic [I_W-1:0]           i_rdata, w_ld_idx;
  logic [ARR*ACC_W-1:0]     psum_vec, acc_vec;
  logic                     y_wr_en;
  logic [Y_AW-1:0]          y_wr_addr;
  logic [ARR*DATA_W-1:0]    y_wr_data;

  // Host writes take effect only while busy = 0 (TIM-007, TIM-008).
  always_ff @(posedge clk) begin
    if (a_wr_en && !busy) a_mem[a_wr_addr] <= a_wr_data;
    if (w_wr_en && !busy) w_mem[w_wr_addr] <= w_wr_data;
    if (i_wr_en && !busy) i_mem[i_wr_addr] <= i_wr_data;
  end

  // P write: column n lives in tile n / ARR, lane n % ARR.
  always_ff @(posedge clk) begin
    if (p_wr_en && !busy) begin
      p_bias_mem [CALC_W'(p_wr_addr) / CALC_W'(ARR)][(CALC_W'(p_wr_addr) % CALC_W'(ARR))*ACC_W   +: ACC_W]   <= p_wr_bias;
      p_mult_mem [CALC_W'(p_wr_addr) / CALC_W'(ARR)][(CALC_W'(p_wr_addr) % CALC_W'(ARR))*MULT_W  +: MULT_W]  <= p_wr_mult;
      p_shift_mem[CALC_W'(p_wr_addr) / CALC_W'(ARR)][(CALC_W'(p_wr_addr) % CALC_W'(ARR))*SHIFT_W +: SHIFT_W] <= p_wr_shift;
    end
  end

  // Synchronous reads of A, weight and index (data valid the next cycle).
  always_ff @(posedge clk) begin
    if (a_rd_en) a_rdata <= a_mem[a_rd_addr];
    if (w_rd_en) begin
      w_rdata <= w_mem[w_rd_addr];
      i_rdata <= i_mem[w_rd_addr];
    end
  end

  // Arrange one A word into four activations per array row. Sparse: row g takes
  // lanes 4g..4g+3. Dense: row g takes lanes 2g, 2g+1 and two zeros. Masked
  // lanes are replaced by 0 here, so buffer contents at k >= K never enter the
  // datapath (FUNC-004); an idle input is 0.
  always_comb begin
    a_bus = '0;
    for (int g = 0; g < ARR; g++) begin
      for (int j = 0; j < GRP_SPARSE; j++) begin
        int lane;
        lane = sparse ? (g * GRP_SPARSE + j) : (g * GRP_DENSE + j);
        if (a_vld && (sparse || j < GRP_DENSE) && a_mask[lane]) begin
          a_bus[(g*GRP_SPARSE + j)*DATA_W +: DATA_W] = a_rdata[lane*DATA_W +: DATA_W];
        end
      end
    end
  end

  // Weight and index masking (FUNC-007, FUNC-009): an unused element loads
  // v = 0 with idx = 0, so never-written words cannot reach a sum. Dense mode
  // replaces the index word by the fixed pair (0, 1).
  always_comb begin
    for (int c = 0; c < ARR; c++) begin
      w_ld_val[c*PE_VALS*DATA_W +: PE_VALS*DATA_W] =
          w_ld_mask[c] ? w_rdata[c*PE_VALS*DATA_W +: PE_VALS*DATA_W] : '0;
      w_ld_idx[c*PE_VALS*SEL_W +: PE_VALS*SEL_W] =
          !w_ld_mask[c] ? '0 :
          sparse        ? i_rdata[c*PE_VALS*SEL_W +: PE_VALS*SEL_W] : DENSE_IDX;
    end
  end

  // Y buffer: written by post-processing, read by the host (TIM-004).
  always_ff @(posedge clk) begin
    if (y_wr_en) y_mem[y_wr_addr] <= y_wr_data;
    if (y_rd_en) y_rd_data <= y_mem[y_rd_addr];
  end

  // ---------------------------------------------------------------------------
  // Submodules
  // ---------------------------------------------------------------------------
  sgemm_ctrl #(
    .ARR   (ARR),
    .MAX_M (MAX_M),
    .MAX_K (MAX_K),
    .MAX_N (MAX_N),
    .M_BLK (M_BLK)
  ) u_ctrl (
    .clk          (clk),
    .rst_n        (rst_n),
    .start        (start),
    .cfg_sparse   (cfg_sparse),
    .cfg_m        (cfg_m),
    .cfg_k        (cfg_k),
    .cfg_n        (cfg_n),
    .cfg_out_zp   (cfg_out_zp),
    .cfg_act_min  (cfg_act_min),
    .cfg_act_max  (cfg_act_max),
    .busy         (busy),
    .done         (done),
    .err          (err),
    .sparse       (sparse),
    .out_zp       (out_zp),
    .act_min      (act_min),
    .act_max      (act_max),
    .w_rd_en      (w_rd_en),
    .w_rd_addr    (w_rd_addr),
    .w_ld_en      (w_ld_en),
    .w_ld_row     (w_ld_row),
    .w_ld_mask    (w_ld_mask),
    .w_swap       (w_swap),
    .a_rd_en      (a_rd_en),
    .a_rd_addr    (a_rd_addr),
    .a_vld        (a_vld),
    .a_mask       (a_mask),
    .acc_wr_en    (acc_wr_en),
    .acc_wr_row   (acc_wr_row),
    .acc_wr_first (acc_wr_first),
    .acc_rd_row   (acc_rd_row),
    .pp_vld       (pp_vld),
    .pp_addr      (pp_addr),
    .pp_lane_en   (pp_lane_en),
    .p_rd_nt      (p_rd_nt)
  );

  sgemm_array #(
    .ARR (ARR)
  ) u_array (
    .clk      (clk),
    .a_bus    (a_bus),
    .w_ld_en  (w_ld_en),
    .w_ld_row (w_ld_row),
    .w_ld_val (w_ld_val),
    .w_ld_idx (w_ld_idx),
    .w_swap   (w_swap),
    .psum_vec (psum_vec)
  );

  sgemm_acc_bank #(
    .ARR   (ARR),
    .M_BLK (M_BLK)
  ) u_acc (
    .clk      (clk),
    .wr_en    (acc_wr_en),
    .wr_row   (acc_wr_row),
    .wr_first (acc_wr_first),
    .psum_vec (psum_vec),
    .rd_row   (acc_rd_row),
    .rd_vec   (acc_vec)
  );

  sgemm_postproc #(
    .ARR    (ARR),
    .Y_AW   (Y_AW)
  ) u_post (
    .clk        (clk),
    .rst_n      (rst_n),
    .in_vld     (pp_vld),
    .in_acc     (acc_vec),
    .in_bias    (p_bias_mem[p_rd_nt]),
    .in_mult    (p_mult_mem[p_rd_nt]),
    .in_shift   (p_shift_mem[p_rd_nt]),
    .in_addr    (pp_addr),
    .in_lane_en (pp_lane_en),
    .out_zp     (out_zp),
    .act_min    (act_min),
    .act_max    (act_max),
    .out_vld    (y_wr_en),
    .out_addr   (y_wr_addr),
    .out_data   (y_wr_data)
  );

endmodule
