// =============================================================================
// File      : sgemm_acc_bank.sv
// Purpose   : M_BLK x ARR x INT32 accumulator register file.
// Parameters: ARR   - lanes per row, default 8 (ACC_W is from sgemm_pkg)
//             M_BLK - rows, default 16, 1 <= M_BLK <= MAX_M
// Ports     : clk      in  1              - clock
//             wr_en    in  1              - accumulate psum_vec into row wr_row
//             wr_row   in  addr_w(M_BLK)  - local row index m
//             wr_first in  1              - 1: acc = psum (kt == 0); 0: acc += psum
//             psum_vec in  ARR*ACC_W      - aligned psum vector from the array
//             rd_row   in  addr_w(M_BLK)  - local row to read
//             rd_vec   out ARR*ACC_W      - accumulator row, combinational read
// Operation : Write on the rising edge; per-lane two's-complement wrap add
//             (wrap32). Combinational read. No reset (datapath memory, CON-004).
// Spec refs : NUM-002, CON-004
// =============================================================================
module sgemm_acc_bank
  import sgemm_pkg::*;
#(
  parameter int ARR   = 8,
  parameter int M_BLK = 16
) (
  input  logic                       clk,
  input  logic                       wr_en,
  input  logic [addr_w(M_BLK)-1:0]   wr_row,
  input  logic                       wr_first,
  input  logic [ARR*ACC_W-1:0]       psum_vec,
  input  logic [addr_w(M_BLK)-1:0]   rd_row,
  output logic [ARR*ACC_W-1:0]       rd_vec
);

  logic [ARR*ACC_W-1:0] mem [M_BLK];

  // Accumulate: per-lane add so carries never cross lane boundaries; the
  // ACC_W-bit result wraps naturally (NUM-002, no saturation).
  always_ff @(posedge clk) begin
    if (wr_en) begin
      for (int i = 0; i < ARR; i++) begin
        mem[wr_row][i*ACC_W +: ACC_W] <= wr_first
            ? psum_vec[i*ACC_W +: ACC_W]
            : mem[wr_row][i*ACC_W +: ACC_W] + psum_vec[i*ACC_W +: ACC_W];
      end
    end
  end

  // Combinational read port (register file).
  assign rd_vec = mem[rd_row];

endmodule
