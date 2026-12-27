// =============================================================================
// File      : sgemm_pkg.sv
// Purpose   : Shared constants, FSM state type and width helper of the 2:4
//             sparse GEMM accelerator.
// Parameters: none (sizing parameters are on sparse_gemm_top).
//             Constants: fixed data widths of the specification.
// Ports     : none
// Operation : Compiled first; imported by every module that needs a constant.
// Spec refs : 3.1, 3.2, 5, NUM-001
// =============================================================================
package sgemm_pkg;

  localparam int DATA_W  = 8;              // activation, weight and Y element
  localparam int ACC_W   = 32;             // accumulator and bias
  localparam int MULT_W  = ACC_W - 1;      // unsigned requantization multiplier
  localparam int SHIFT_W = 6;              // shift amount 0..63

  localparam int SEL_W     = 2;            // one 2:4 index
  localparam int PE_VALS   = 2;            // weights (and multipliers) per PE
  localparam int GRP_SPARSE = 4;           // K positions per group, sparse mode
  localparam int GRP_DENSE  = 2;           // K positions per group, dense mode

  // Index pair forced in dense mode: idx[1] = 1 (upper), idx[0] = 0 (lower).
  localparam logic [PE_VALS*SEL_W-1:0] DENSE_IDX = {SEL_W'(1), SEL_W'(0)};

  // Controller states, as listed in spec section 5.
  typedef enum logic [2:0] {
    ST_IDLE   = 3'd0,
    ST_LOAD_W = 3'd1,
    ST_SWAP   = 3'd2,
    ST_STREAM = 3'd3,
    ST_POST   = 3'd4,
    ST_DONE   = 3'd5
  } state_t;

  // Address width for a memory of `depth` words.
  // WHY: spec 3.2 requires width 1 when $clog2(depth) evaluates to 0.
  function automatic int addr_w(input int depth);
    return (depth > 1) ? $clog2(depth) : 1;
  endfunction

endpackage
