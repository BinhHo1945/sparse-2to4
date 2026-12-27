// Purpose: Check SGEMM-SPEC §§3, 7 and 8 through public DUT pins.
// Ports/Parameters: Clock, reset, command dimensions, host enables and
// addresses, status, and ARR byte-wide Y data. Geometry matches the DUT.
// Operation: Reconstruct the acceptance/deadline timeline at sampled edges.
// INJECT selects counting-only action blocks on the corrupted port copy.
`timescale 1ns / 1ps

module sparse_gemm_sva #(
    parameter int ARR = 8,
    parameter int MAX_M = 64,
    parameter int MAX_K = 128,
    parameter int MAX_N = 64,
    parameter int M_BLK = 16,
    parameter bit INJECT = 1'b0,
    localparam int KS = MAX_K / (2 * ARR),
    localparam int NT_MAX = MAX_N / ARR,
    localparam int WD = MAX_K / 2 * NT_MAX,
    localparam int A_AW = $clog2(MAX_M * KS) < 1 ? 1 : $clog2(MAX_M * KS),
    localparam int W_AW = $clog2(WD) < 1 ? 1 : $clog2(WD),
    localparam int P_AW = $clog2(MAX_N) < 1 ? 1 : $clog2(MAX_N),
    localparam int Y_AW = $clog2(MAX_M * NT_MAX) < 1 ? 1 : $clog2(MAX_M * NT_MAX)
) (
    input logic clk,
    input logic rst_n,
    input logic start,
    input logic cfg_sparse,
    input logic [$clog2(MAX_M+1)-1:0] cfg_m,
    input logic [$clog2(MAX_K+1)-1:0] cfg_k,
    input logic [$clog2(MAX_N+1)-1:0] cfg_n,
    input logic busy,
    input logic done,
    input logic err,
    input logic a_wr_en,
    input logic [A_AW-1:0] a_wr_addr,
    input logic w_wr_en,
    input logic [W_AW-1:0] w_wr_addr,
    input logic i_wr_en,
    input logic [W_AW-1:0] i_wr_addr,
    input logic p_wr_en,
    input logic [P_AW-1:0] p_wr_addr,
    input logic y_rd_en,
    input logic [Y_AW-1:0] y_rd_addr,
    input logic [8*ARR-1:0] y_rd_data
);

    // Derive expected state from the request history independently of DUT status.
    int remaining = 0;
    logic completion = 1'b0;
    logic completion_err = 1'b0;
    int rows = 0;
    int tiles = 0;
    logic [MAX_M*NT_MAX-1:0] initialized = '0;
    logic read_due = 1'b0;
    logic write_present;
    logic can_read;
    logic accepted;
    logic config_valid;
    int attempts [1:8];
    int passed [1:8];
    int failed [1:8];
    int edge_number = -1;
    int accepted_edge = 0;
    int seed = 0;
    string test_id = "unset";

    assign accepted = rst_n && start && remaining == 0;
    assign config_valid = int'(cfg_m) inside {[1:MAX_M]} &&
                          int'(cfg_k) inside {[1:MAX_K]} &&
                          int'(cfg_n) inside {[1:MAX_N]};
    assign write_present = a_wr_en || w_wr_en || i_wr_en || p_wr_en;

    // At done, Y updates were completed by prior register edges.
    always_comb begin
        can_read = 1'b0;
        if (int'(y_rd_addr) < MAX_M * NT_MAX) begin
            can_read = initialized[y_rd_addr] ||
                (completion && !completion_err &&
                 int'(y_rd_addr) / NT_MAX < rows && int'(y_rd_addr) % NT_MAX < tiles);
        end
    end

    // Derive T_end using quotient/remainder tiles and the sum of row-block lengths.
    function automatic int busy_cycles(
        input int m_dim,
        input int k_dim,
        input int n_dim,
        input logic sparse
    );
        int tile_k;
        int kt;
        int nt;
        int mb;
        tile_k = sparse ? 4 * ARR : 2 * ARR;
        kt = (k_dim + tile_k - 1) / tile_k;
        nt = (n_dim + ARR - 1) / ARR;
        mb = (m_dim + M_BLK - 1) / M_BLK;
        return ARR + 1 + nt * (kt * (m_dim + mb * (1 + 2 * ARR)) + m_dim + 3 * mb);
    endfunction

    // On abort discard read knowledge. Idle reset keeps the initialized-word bitmap.
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            if (remaining > 0) begin
                initialized <= '0;
            end
            remaining <= 0;
            completion <= 1'b0;
            completion_err <= 1'b0;
            read_due <= 1'b0;
        end else begin
            read_due <= y_rd_en && remaining == 0 && can_read;
            completion <= remaining == 1;
            completion_err <= 1'b0;
            if (remaining > 0) begin
                remaining <= remaining - 1;
                if (remaining == 1) begin
                    for (int address = 0; address < MAX_M * NT_MAX; address++) begin
                        if (address / NT_MAX < rows && address % NT_MAX < tiles) begin
                            initialized[address] <= 1'b1;
                        end
                    end
                end
            end
            if (accepted) begin
                if (config_valid) begin
                    remaining <= busy_cycles(int'(cfg_m), int'(cfg_k), int'(cfg_n), cfg_sparse);
                    rows <= int'(cfg_m);
                    tiles <= (int'(cfg_n) + ARR - 1) / ARR;
                end else begin
                    completion <= 1'b1;
                    completion_err <= 1'b1;
                end
            end
        end
    end

    // Read metadata separately so the properties have only DUT port connections.
    initial begin
        void'($value$plusargs("TEST=%s", test_id));
        void'($value$plusargs("SEED=%d", seed));
        for (int id = 1; id <= 8; id++) begin
            attempts[id] = 0;
            passed[id] = 0;
            failed[id] = 0;
        end
    end

    // Count each enabled check independently of simulator vacuity settings.
    always @(posedge clk) begin
        edge_number += 1;
        if (accepted) accepted_edge = edge_number;
        if (!rst_n) attempts[1]++;
        if (rst_n) begin
            attempts[2]++;
            attempts[3]++;
            attempts[4]++;
            if (read_due) attempts[6]++;
        end
        attempts[5]++;
        if (!rst_n) attempts[7]++;
        if (write_present) attempts[8]++;
    end

    // Log defects on live pins. The fault-copy checker only accumulates failures.
    task automatic record_failure(input int id, input string req, input logic [7:0] expected,
                                  input logic [7:0] observed);
        failed[id]++;
        if (!INJECT) begin
            $display("[FAIL] SVA A0%0d test=%s seed=%0d cfg=arr%0d position=%0d cycle=%0d expected=%h observed=%h spec=%s",
                     id, test_id, seed, ARR, edge_number, edge_number - accepted_edge, expected, observed, req);
        end
    endtask

    // Use sampled guards in pass action blocks to suppress vacuous count increments.
    A01: assert property (@(posedge clk) !rst_n |-> {busy, done, err} === 3'b000)
        begin if (!$sampled(rst_n)) passed[1]++; end
    else record_failure(1, "§8 RST-001/002", 8'h00, {5'b0, $sampled(busy), $sampled(done), $sampled(err)});

    // The independent remaining count is positive on exactly the specified busy edges.
    A02: assert property (@(posedge clk) disable iff (!rst_n) busy === (remaining > 0))
        begin if ($sampled(rst_n)) passed[2]++; end
    else record_failure(2, "§7 TIM-001/002/005/006", {7'b0, ($sampled(remaining) > 0)}, {7'b0, $sampled(busy)});

    // Validate both completion flags even when the next start shares the done edge.
    A03: assert property (@(posedge clk) disable iff (!rst_n) {done, err} === {completion, completion_err})
        begin if ($sampled(rst_n)) passed[3]++; end
    else record_failure(3, "§7 TIM-002/003; §8 ERR-002",
                        {6'b0, $sampled(completion), $sampled(completion_err)}, {6'b0, $sampled(done), $sampled(err)});

    // A consecutive invalid response is legal, so pulse width is constrained by A03.
    A04: assert property (@(posedge clk) disable iff (!rst_n)
                         ((err === 1'b0) || (done === 1'b1)) &&
                         ((done === 1'b0) || (busy === 1'b0)))
        begin if ($sampled(rst_n)) passed[4]++; end
    else record_failure(4, "§7 TIM-002/003", 8'h00, {5'b0, $sampled(busy), $sampled(done), $sampled(err)});

    // Reset status is also subject to the four-state check.
    A05: assert property (@(posedge clk) !$isunknown({busy, done, err}))
        begin passed[5]++; end
    else record_failure(5, "§3.2 controls", 8'h00, {5'b0, $sampled(busy), $sampled(done), $sampled(err)});

    // The reset-cleared read_due requires a released request edge.
    // Disable at the response edge when reset is asserted (RST-007).
    A06: assert property (@(posedge clk) disable iff (!rst_n) read_due |-> !$isunknown(y_rd_data))
        begin if ($sampled(rst_n) && $sampled(read_due)) passed[6]++; end
    else record_failure(6, "§7 TIM-004 / §8 RST-007", 8'h00, {7'b0, $isunknown($sampled(y_rd_data))});

    // Guard the stimulus contract rather than testing undefined DUT behavior.
    A07: assert property (@(posedge clk) !rst_n |-> {a_wr_en, w_wr_en, i_wr_en, p_wr_en} === 4'b0000)
        begin if (!$sampled(rst_n)) passed[7]++; end
    else record_failure(7, "§8 RST-006", 8'h00, {4'b0, $sampled(a_wr_en), $sampled(w_wr_en),
                                               $sampled(i_wr_en), $sampled(p_wr_en)});

    // Cast before comparing so an address at a non-power-of-two boundary is detectable.
    A08: assert property (@(posedge clk) write_present |->
                         ((!a_wr_en || (!$isunknown(a_wr_addr) && int'(a_wr_addr) < MAX_M * KS)) &&
                          (!w_wr_en || (!$isunknown(w_wr_addr) && int'(w_wr_addr) < WD)) &&
                          (!i_wr_en || (!$isunknown(i_wr_addr) && int'(i_wr_addr) < WD)) &&
                          (!p_wr_en || (!$isunknown(p_wr_addr) && int'(p_wr_addr) < MAX_N))))
        begin if ($sampled(write_present)) passed[8]++; end
    else record_failure(8, "§8 ERR-003", 8'h00, 8'h01);

    // The top calls this after all sampled edges have settled and before stopping.
    task automatic report_counts();
        for (int id = 1; id <= 8; id++) begin
            $display("[INFO] SVA copy=%0d id=A0%0d attempts=%0d passed=%0d failed=%0d",
                     INJECT, id, attempts[id], passed[id], failed[id]);
        end
    endtask

    // Expose checker outcomes without accessing any DUT hierarchy.
    function automatic int failures();
        int total;
        total = 0;
        for (int id = 1; id <= 8; id++) total += failed[id];
        return total;
    endfunction
endmodule
