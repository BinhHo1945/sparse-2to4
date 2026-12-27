// =============================================================================
// File      : sgemm_array.sv
// Purpose   : ARR x ARR PE grid with input skew and output deskew; produces one
//             aligned partial-sum vector per input activation row.
// Parameters: ARR - array dimension (8 or 16)
// Ports     : clk       in  1            - clock
//             a_bus     in  ARR*32       - skew input; bits [32g +: 32] are the
//                                          four activations of array row g
//             w_ld_en   in  1            - load one row of shadow weights
//             w_ld_row  in  addr_w(ARR)  - array row that is loaded
//             w_ld_val  in  ARR*16       - column c: bits [16c +: 16]
//             w_ld_idx  in  ARR*4        - column c: bits [4c +: 4]
//             w_swap    in  1            - active <= shadow in every PE
//             psum_vec  out ARR*ACC_W    - lane c = column sum of array column c
// Operation : If a row vector is on a_bus in cycle e, PE(g, c) consumes it in
//             cycle e+g+c and the aligned psum_vec appears in cycle e+2*ARR-1.
//             Skew: row g has g registers. Deskew: column c has ARR-1-c
//             registers. No reset (datapath).
// Spec refs : 4.2, 5
// =============================================================================
module sgemm_array
  import sgemm_pkg::*;
#(
  parameter int ARR = 8
) (
  input  logic                            clk,
  input  logic [ARR*GRP_SPARSE*DATA_W-1:0] a_bus,
  input  logic                            w_ld_en,
  input  logic [addr_w(ARR)-1:0]          w_ld_row,
  input  logic [ARR*PE_VALS*DATA_W-1:0]   w_ld_val,
  input  logic [ARR*PE_VALS*SEL_W-1:0]    w_ld_idx,
  input  logic                            w_swap,
  output logic [ARR*ACC_W-1:0]            psum_vec
);

  localparam int ROW_W = addr_w(ARR);
  localparam int BUS_W = GRP_SPARSE * DATA_W;   // activations of one row

  // a_link[g][c] = a_in of PE(g, c); ps_link[g][c] = ps_in of PE(g, c).
  logic [BUS_W-1:0]        a_link  [ARR][ARR+1];
  logic signed [ACC_W-1:0] ps_link [ARR+1][ARR];

  // Input skew: row g is delayed by g cycles so that its activations meet the
  // partial sum coming from row g-1.
  for (genvar g = 0; g < ARR; g++) begin : g_skew
    if (g == 0) begin : g_direct
      assign a_link[g][0] = a_bus[g*BUS_W +: BUS_W];
    end else begin : g_chain
      logic [BUS_W-1:0] sk [g];

      // Shift register of exactly g stages for row g.
      always_ff @(posedge clk) begin
        sk[0] <= a_bus[g*BUS_W +: BUS_W];
        for (int j = 1; j < g; j++) sk[j] <= sk[j-1];
      end

      assign a_link[g][0] = sk[g-1];
    end
  end

  // The first array row starts from a zero partial sum.
  for (genvar c = 0; c < ARR; c++) begin : g_top_zero
    assign ps_link[0][c] = '0;
  end

  // PE grid: activations flow right, partial sums flow down.
  for (genvar g = 0; g < ARR; g++) begin : g_row
    // Per-row load decode; the data is broadcast to all rows.
    logic row_ld;
    assign row_ld = w_ld_en && (w_ld_row == ROW_W'(g));

    for (genvar c = 0; c < ARR; c++) begin : g_col
      sgemm_pe u_pe (
        .clk      (clk),
        .w_ld_en  (row_ld),
        .w_ld_val (w_ld_val[c*PE_VALS*DATA_W +: PE_VALS*DATA_W]),
        .w_ld_idx (w_ld_idx[c*PE_VALS*SEL_W +: PE_VALS*SEL_W]),
        .w_swap   (w_swap),
        .a_in     (a_link[g][c]),
        .ps_in    (ps_link[g][c]),
        .a_out    (a_link[g][c+1]),
        .ps_out   (ps_link[g+1][c])
      );
    end
  end

  // WHY waiver: the activations leaving the last column have no consumer; the
  // register is kept only so that every PE instance is identical.
  /* verilator lint_off UNUSEDSIGNAL */
  logic [ARR*BUS_W-1:0] a_last_unused;
  /* verilator lint_on UNUSEDSIGNAL */
  for (genvar g = 0; g < ARR; g++) begin : g_a_last
    assign a_last_unused[g*BUS_W +: BUS_W] = a_link[g][ARR];
  end

  // Output deskew: column c leaves the bottom row c cycles after column 0, so
  // it is delayed by ARR-1-c cycles.
  for (genvar c = 0; c < ARR; c++) begin : g_deskew
    localparam int D = ARR - 1 - c;
    if (D == 0) begin : g_direct
      assign psum_vec[c*ACC_W +: ACC_W] = ps_link[ARR][c];
    end else begin : g_chain
      logic [ACC_W-1:0] dk [D];

      // Shift register of exactly ARR-1-c stages for column c.
      always_ff @(posedge clk) begin
        dk[0] <= ps_link[ARR][c];
        for (int j = 1; j < D; j++) dk[j] <= dk[j-1];
      end

      assign psum_vec[c*ACC_W +: ACC_W] = dk[D-1];
    end
  end

endmodule
