// =============================================================================
// File      : sgemm_postproc.sv
// Purpose   : 3-stage requantization pipeline, one Y row (ARR lanes) per cycle:
//             bias add + multiply, RNE shift, zero-point add + sat8 + clamp.
// Parameters: ARR    - lanes, default 8 (data widths are from sgemm_pkg)
//             Y_AW   - Y word address width carried through the pipeline
// Ports     : clk        in  1              - clock
//             rst_n      in  1              - async active-low reset (valid bits only)
//             in_vld     in  1              - in_* carry a valid accumulator row
//             in_acc     in  ARR*ACC_W      - acc[m][nt*ARR+i], signed
//             in_bias    in  ARR*ACC_W      - bias[n], signed
//             in_mult    in  ARR*(ACC_W-1)  - mult[n], unsigned
//             in_shift   in  ARR*SHIFT_W    - shift[n], unsigned 0..63
//             in_addr    in  Y_AW           - destination Y word address
//             in_lane_en in  ARR            - 1 = lane column n < N; 0 = write 0
//             out_zp     in  DATA_W         - output zero-point, signed
//             act_min    in  DATA_W         - clamp lower bound, signed
//             act_max    in  DATA_W         - clamp upper bound, signed
//             out_vld    out 1              - write out_data to Y[out_addr]
//             out_addr   out Y_AW           - Y word address
//             out_data   out ARR*DATA_W     - Y word (lane 0 = LSB)
// Operation : Input sampled in cycle t appears on out_* in cycle t+3.
//             Stage 1: s = acc + bias (33b), p = s * mult (65b, exact).
//             Stage 2: y = RNE_shift(p, shift), ties to even.
//             Stage 3: v = sat8(y + out_zp); Y = min(max(v, act_min), act_max);
//                      lanes with in_lane_en = 0 are forced to 0.
//             Reset clears only the stage valid bits.
// Spec refs : FUNC-007, NUM-003 to NUM-007, RST-001, CON-004
// =============================================================================
module sgemm_postproc
  import sgemm_pkg::*;
#(
  parameter int ARR    = 8,
  parameter int Y_AW   = 9
) (
  input  logic                       clk,
  input  logic                       rst_n,
  input  logic                       in_vld,
  input  logic [ARR*ACC_W-1:0]       in_acc,
  input  logic [ARR*ACC_W-1:0]       in_bias,
  input  logic [ARR*MULT_W-1:0]      in_mult,
  input  logic [ARR*SHIFT_W-1:0]     in_shift,
  input  logic [Y_AW-1:0]            in_addr,
  input  logic [ARR-1:0]             in_lane_en,
  input  logic signed [DATA_W-1:0]   out_zp,
  input  logic signed [DATA_W-1:0]   act_min,
  input  logic signed [DATA_W-1:0]   act_max,
  output logic                       out_vld,
  output logic [Y_AW-1:0]            out_addr,
  output logic [ARR*DATA_W-1:0]      out_data
);

  // WHY these widths: |acc + bias| <= 2^32 needs ACC_W+1 bits; times a 31-bit
  // unsigned mult (held as a non-negative MULT_W+1-bit signed value) needs
  // S_W + MULT_W + 1 = 65 bits, so p is exact with no overflow (NUM-003, NUM-004).
  localparam int S_W = ACC_W + 1;
  localparam int P_W = S_W + MULT_W + 1;
  localparam int T_W = P_W + 1;   // y + out_zp before sat8

  localparam logic signed [T_W-1:0] SAT_MAX = T_W'((2 ** (DATA_W - 1)) - 1);
  localparam logic signed [T_W-1:0] SAT_MIN = T_W'(-(2 ** (DATA_W - 1)));
  localparam logic [P_W-1:0]        P_ONE   = P_W'(1);
  localparam logic [P_W-1:0]        P_ONES  = '1;

  // ---------------------------------------------------------------------------
  // Pipeline registers. *_vld are control (reset); data registers are not.
  // ---------------------------------------------------------------------------
  logic                       s1_vld, s2_vld, s3_vld;
  logic [Y_AW-1:0]            s1_addr, s2_addr, s3_addr;
  logic [ARR-1:0]             s1_lane_en, s2_lane_en;
  logic signed [P_W-1:0]      s1_p     [ARR];
  logic [SHIFT_W-1:0]         s1_shift [ARR];
  logic signed [P_W-1:0]      s2_y     [ARR];
  logic [ARR*DATA_W-1:0]      s3_data;

  // Next-value combinational results of each stage.
  logic signed [P_W-1:0]      st1_p [ARR];
  logic signed [P_W-1:0]      st2_y [ARR];
  logic [ARR*DATA_W-1:0]      st3_data;

  // ---------------------------------------------------------------------------
  // Stage 1 (comb): s = acc + bias, p = s * mult, all exact signed arithmetic.
  // ---------------------------------------------------------------------------
  always_comb begin
    for (int i = 0; i < ARR; i++) begin
      logic signed [ACC_W-1:0]  acc_l;
      logic signed [ACC_W-1:0]  bias_l;
      logic signed [S_W-1:0]    s_l;
      logic signed [P_W-1:0]    s_ext;
      logic signed [P_W-1:0]    m_ext;
      acc_l  = in_acc [i*ACC_W +: ACC_W];
      bias_l = in_bias[i*ACC_W +: ACC_W];
      s_l    = {acc_l[ACC_W-1], acc_l} + {bias_l[ACC_W-1], bias_l};
      s_ext  = {{(P_W - S_W){s_l[S_W-1]}}, s_l};
      // mult is unsigned: zero-extend so the signed multiply sees it as >= 0.
      m_ext  = {{(P_W - MULT_W){1'b0}}, in_mult[i*MULT_W +: MULT_W]};
      st1_p[i] = s_ext * m_ext;
    end
  end

  // ---------------------------------------------------------------------------
  // Stage 2 (comb): RNE shift. q = floor(p / 2^sh) via arithmetic shift,
  // r = low sh bits of p, h = 2^(sh-1). r > h -> q+1; r == h -> q + q[0]
  // (ties to even, q[0] is q mod 2 for negative q too); r < h -> q.
  // ---------------------------------------------------------------------------
  always_comb begin
    for (int i = 0; i < ARR; i++) begin
      logic signed [P_W-1:0] q;
      logic [P_W-1:0]        r;
      logic [P_W-1:0]        h;
      logic                  inc;
      q = s1_p[i] >>> s1_shift[i];
      r = P_W'(s1_p[i]) & ~(P_ONES << s1_shift[i]);
      h = (s1_shift[i] == '0) ? '0 : (P_ONE << (s1_shift[i] - SHIFT_W'(1)));
      if (s1_shift[i] == '0) inc = 1'b0;     // shift = 0: y = p
      else if (r > h)        inc = 1'b1;
      else if (r == h)       inc = q[0];
      else                   inc = 1'b0;
      // WHY no overflow: for shift >= 1, |q| <= 2^63 so q + 1 fits in P_W.
      st2_y[i] = q + {{(P_W - 1){1'b0}}, inc};
    end
  end

  // ---------------------------------------------------------------------------
  // Stage 3 (comb): v = sat8(y + out_zp), then max(act_min) first, then
  // min(act_max) (so act_min > act_max always yields act_max), then lane mask.
  // ---------------------------------------------------------------------------
  always_comb begin
    st3_data = '0;
    for (int i = 0; i < ARR; i++) begin
      logic signed [T_W-1:0]    t;
      logic signed [DATA_W-1:0] v;
      logic signed [DATA_W-1:0] v_lo;
      logic signed [DATA_W-1:0] v_hi;
      t = {s2_y[i][P_W-1], s2_y[i]} + {{(T_W - DATA_W){out_zp[DATA_W-1]}}, out_zp};
      if (t > SAT_MAX)      v = SAT_MAX[DATA_W-1:0];
      else if (t < SAT_MIN) v = SAT_MIN[DATA_W-1:0];
      else                  v = t[DATA_W-1:0];
      v_lo = (v < act_min) ? act_min : v;
      v_hi = (v_lo > act_max) ? act_max : v_lo;
      st3_data[i*DATA_W +: DATA_W] = s2_lane_en[i] ? v_hi : '0;
    end
  end

  // Valid bits: control state, asynchronously reset (CON-004).
  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      s1_vld <= 1'b0;
      s2_vld <= 1'b0;
      s3_vld <= 1'b0;
    end else begin
      s1_vld <= in_vld;
      s2_vld <= s1_vld;
      s3_vld <= s2_vld;
    end
  end

  // Data pipeline registers: not reset (datapath, CON-004).
  always_ff @(posedge clk) begin
    s1_addr    <= in_addr;
    s1_lane_en <= in_lane_en;
    for (int i = 0; i < ARR; i++) begin
      s1_p[i]     <= st1_p[i];
      s1_shift[i] <= in_shift[i*SHIFT_W +: SHIFT_W];
      s2_y[i]     <= st2_y[i];
    end
    s2_addr    <= s1_addr;
    s2_lane_en <= s1_lane_en;
    s3_addr    <= s2_addr;
    s3_data    <= st3_data;
  end

  assign out_vld  = s3_vld;
  assign out_addr = s3_addr;
  assign out_data = s3_data;

endmodule
