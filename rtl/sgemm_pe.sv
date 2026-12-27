// =============================================================================
// File      : sgemm_pe.sv
// Purpose   : Weight-stationary processing element with two multipliers. Each
//             multiplier takes one of four activations, chosen by a 2-bit index.
// Parameters: none (widths from sgemm_pkg)
// Ports     : clk       in  1         - clock
//             w_ld_en   in  1         - load the shadow weights and indices
//             w_ld_val  in  2*DATA_W  - {v[1], v[0]}, signed
//             w_ld_idx  in  2*SEL_W   - {idx[1], idx[0]}
//             w_swap    in  1         - active <= shadow
//             a_in      in  4*DATA_W  - activations a[3..0] from the left
//             ps_in     in  ACC_W     - partial sum from the PE above
//             a_out     out 4*DATA_W  - registered activations to the right
//             ps_out    out ACC_W     - registered partial sum to below
// Operation : Every cycle: a_out <= a_in and
//             ps_out <= ps_in + v[0]*a[idx[0]] + v[1]*a[idx[1]].
//             The two products are added at 17 bits, then sign-extended; the
//             ACC_W addition wraps. Latency 1 cycle. No reset (datapath).
// Spec refs : FUNC-002, FUNC-003, FUNC-005, NUM-001, NUM-002, 4.2
// =============================================================================
module sgemm_pe
  import sgemm_pkg::*;
(
  input  logic                          clk,
  input  logic                          w_ld_en,
  input  logic [PE_VALS*DATA_W-1:0]     w_ld_val,
  input  logic [PE_VALS*SEL_W-1:0]      w_ld_idx,
  input  logic                          w_swap,
  input  logic [GRP_SPARSE*DATA_W-1:0]  a_in,
  input  logic signed [ACC_W-1:0]       ps_in,
  output logic [GRP_SPARSE*DATA_W-1:0]  a_out,
  output logic signed [ACC_W-1:0]       ps_out
);

  localparam int PROD_W = 2 * DATA_W;
  localparam int PAIR_W = PROD_W + 1;   // sum of two products (NUM-001)

  logic [PE_VALS*DATA_W-1:0]    val_shadow, val_act;
  logic [PE_VALS*SEL_W-1:0]     idx_shadow, idx_act;

  logic signed [DATA_W-1:0]     a_sel  [PE_VALS];
  logic signed [DATA_W-1:0]     v_sel  [PE_VALS];
  logic signed [PROD_W-1:0]     prod   [PE_VALS];
  logic signed [PAIR_W-1:0]     pair;
  logic signed [ACC_W-1:0]      pair_ext;

  // Two 4:1 activation multiplexers, two multipliers and the pair adder. All
  // sign extensions are written out so that no width is implicit.
  always_comb begin
    for (int s = 0; s < PE_VALS; s++) begin
      a_sel[s] = a_in[int'(idx_act[s*SEL_W +: SEL_W]) * DATA_W +: DATA_W];
      v_sel[s] = val_act[s*DATA_W +: DATA_W];
      prod[s]  = a_sel[s] * v_sel[s];
    end
    pair     = {prod[0][PROD_W-1], prod[0]} + {prod[1][PROD_W-1], prod[1]};
    pair_ext = {{(ACC_W - PAIR_W){pair[PAIR_W-1]}}, pair};
  end

  // Weight/index double buffer and the two systolic pipeline registers.
  // WHY: load and swap never coincide (SWAP follows the STREAM that loaded).
  always_ff @(posedge clk) begin
    if (w_ld_en) begin
      val_shadow <= w_ld_val;
      idx_shadow <= w_ld_idx;
    end
    if (w_swap) begin
      val_act <= val_shadow;
      idx_act <= idx_shadow;
    end
    a_out  <= a_in;
    ps_out <= ps_in + pair_ext;
  end

endmodule
