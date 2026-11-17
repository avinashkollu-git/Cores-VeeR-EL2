/*
 * SPDX-License-Identifier: Apache-2.0
 * Copyright 2026 Google LLC
 *
 * Licensed under the Apache License, Version 2.0 (the "License");
 * you may not use this file except in compliance with the License.
 * You may obtain a copy of the License at
 *
 *      http://www.apache.org/licenses/LICENSE-2.0
 *
 * Unless required by applicable law or agreed to in writing, software
 * distributed under the License is distributed on an "AS IS" BASIS,
 * WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
 * See the License for the specific language governing permissions and
 * limitations under the License.
 */

// ----------------------------------------------------------------------------
// IEEE 1800 functional coverage interface for VCS and Verilator
// Target: Task 1 - DCLS Delay Configuration, Error Path, and Shadow Debug
//                  Reset Alignment Coverage (Issue #576 GAP-3)
// ----------------------------------------------------------------------------

interface el2_veer_lockstep_delay_cov_if
  import el2_mubi_pkg::*;
#(
  `include "el2_param.vh"
) (
  input logic      clk,
  input logic      rst_n,
  input logic      dbg_rst_l,
  input logic      rst_dbg_shadow,
`ifdef RV_LOCKSTEP_REGFILE_ENABLE
  input logic      regfile_corrupted,
`endif
  input logic      outputs_corrupted,
  input el2_mubi_t corruption_detected_o,
  input el2_mubi_t lockstep_err_injection_en_i,
  input el2_mubi_t disable_corruption_detection_i
);

  localparam int unsigned LockstepDelay = 32'(pt.LOCKSTEP_DELAY);

  // Fault trigger path and active corruption output qualification signals
  logic corruption_detected;
  logic ctrl_fault_inject;
  logic datapath_divergence;

  assign corruption_detected = mubi_check_true(corruption_detected_o);

  // Control-port error injection or invalid multi-bit control encoding
  assign ctrl_fault_inject = mubi_check_true(lockstep_err_injection_en_i) ||
                             mubi_check_true(mubi_check_invalid(lockstep_err_injection_en_i)) ||
                             mubi_check_true(mubi_check_invalid(disable_corruption_detection_i));

  // Core datapath / regfile mismatch after LockstepDelay pipeline alignment
  assign datapath_divergence = outputs_corrupted
`ifdef RV_LOCKSTEP_REGFILE_ENABLE
                             || regfile_corrupted
`endif
                             ;

  // -------------------------------------------------------------------------
  // IEEE 1800 Covergroup: DCLS Delay Configuration and Error Path Coverage
  // -------------------------------------------------------------------------
  covergroup el2_veer_lockstep_delay_cov @(
      posedge clk iff (rst_n && corruption_detected)
  );
    option.per_instance = 1;

    // Coverpoint lockstep_delay_cp:
    // Covers all supported LOCKSTEP_DELAY parameter values (0..4)
    lockstep_delay_cp: coverpoint int'(pt.LOCKSTEP_DELAY) {
      // delay_0: LOCKSTEP_DELAY == 0 (combinational bypass mode without delay flip-flops)
      bins delay_0 = {0};
      // delay_1..4: LOCKSTEP_DELAY pipeline stages
      bins delay_1 = {1};
      bins delay_2 = {2};
      bins delay_3 = {3};
      bins delay_4 = {4};
    }

    // Coverpoint error_path_cp:
    // Covers fault trigger path (control-port fault vs. core datapath/regfile divergence)
    error_path_cp: coverpoint {datapath_divergence, ctrl_fault_inject} {
      wildcard bins ctrl_fault     = {2'b?1};
      wildcard bins datapath_fault = {2'b1?};
    }

    // Cross Coverage:
    // Cross lockstep_delay_cp with error_path_cp to verify that both control-port faults
    // and core datapath/regfile divergences are detected across every supported delay stage
    lockstep_delay_x_error_path: cross lockstep_delay_cp, error_path_cp;
  endgroup

  // -------------------------------------------------------------------------
  // Shadow Debug Reset (dbg_rst_l -> rst_dbg_shadow) GAP-3 Tracking (Issue #576)
  // -------------------------------------------------------------------------
  // Tracks immediate asynchronous assertion (1 -> 0) and synchronous release
  // (0 -> 1) of the reduced `rst_dbg_shadow` (`&rst_dbg_shadow_sr`) signal.
  // Per-bit shift-register clearing (`rst_dbg_shadow_sr === '0`) is checked by
  // `assert_dcls_dbg_rst_shadow_sr` in `testbench/tb_top.sv` and verified by
  // toggle coverage across `delayed_input.rst_dbg_shadow_sr[LockstepDelay-1:0]`.
  logic rst_dbg_shadow_q;
  logic dbg_rst_seen_low_q;
  logic dbg_rst_assert_1_to_0;
  logic dbg_rst_deassert_0_to_1;
  logic dbg_rst_deassert_misaligned;

  always_ff @(posedge clk) begin
    rst_dbg_shadow_q <= rst_dbg_shadow;
  end

  // Latch any asynchronous `dbg_rst_l` assertion between rising clock edges so
  // even a sub-cycle reset pulse is still sampled by `dbg_rst_assert_1_to_0`.
  always_ff @(posedge clk or negedge dbg_rst_l) begin
    if (!dbg_rst_l) begin
      dbg_rst_seen_low_q <= 1'b1;
    end else begin
      dbg_rst_seen_low_q <= 1'b0;
    end
  end

  assign dbg_rst_assert_1_to_0 = (rst_dbg_shadow_q === 1'b1) &&
                                 (rst_dbg_shadow === 1'b0) &&
                                 ((dbg_rst_l === 1'b0) || (dbg_rst_seen_low_q === 1'b1));

  if (LockstepDelay > 0) begin : gen_dbg_rst_delay_mon
    int unsigned dbg_rst_hi_cnt;

    always_ff @(posedge clk or negedge dbg_rst_l) begin
      if (!dbg_rst_l) begin
        dbg_rst_hi_cnt <= 32'd0;
      end else if (dbg_rst_hi_cnt < LockstepDelay) begin
        dbg_rst_hi_cnt <= dbg_rst_hi_cnt + 32'd1;
      end
    end

    assign dbg_rst_deassert_0_to_1 = (rst_dbg_shadow_q === 1'b0) &&
                                     (rst_dbg_shadow === 1'b1) &&
                                     (dbg_rst_l === 1'b1) &&
                                     (dbg_rst_hi_cnt == LockstepDelay);
    assign dbg_rst_deassert_misaligned = (rst_dbg_shadow_q === 1'b0) &&
                                         (rst_dbg_shadow === 1'b1) &&
                                         ((dbg_rst_l !== 1'b1) ||
                                          (dbg_rst_hi_cnt != LockstepDelay));
  end else begin : gen_dbg_rst_raw_mon
    assign dbg_rst_deassert_0_to_1 = (rst_dbg_shadow_q === 1'b0) &&
                                     (rst_dbg_shadow === 1'b1) &&
                                     (dbg_rst_l === 1'b1);
    assign dbg_rst_deassert_misaligned = (rst_dbg_shadow_q === 1'b0) &&
                                         (rst_dbg_shadow === 1'b1) &&
                                         (dbg_rst_l !== 1'b1);
  end

  // Non-SVA-gated runtime guard so misaligned releases fail loudly even when
  // `+define+RV_ASSERT_ON` is disabled (e.g. default VCS coverage runs).
  always @(posedge clk) begin
    if (dbg_rst_deassert_misaligned === 1'b1) begin
      $fatal(1, "[FCOV] rst_dbg_shadow released off LockstepDelay=%0d alignment", LockstepDelay);
    end
  end

  // -------------------------------------------------------------------------
  // IEEE 1800 Covergroup: DCLS Shadow Debug Reset Alignment Coverage (GAP-3)
  // -------------------------------------------------------------------------
  covergroup el2_veer_lockstep_dbg_rst_cov @(
      posedge clk iff (dbg_rst_assert_1_to_0 || dbg_rst_deassert_0_to_1 ||
                       dbg_rst_deassert_misaligned)
  );
    option.per_instance = 1;

    // Coverpoint lockstep_delay_cp:
    // Covers all supported LOCKSTEP_DELAY parameter values (0..4)
    lockstep_delay_cp: coverpoint int'(pt.LOCKSTEP_DELAY) {
      bins delay_0 = {0};
      bins delay_1 = {1};
      bins delay_2 = {2};
      bins delay_3 = {3};
      bins delay_4 = {4};
    }

    // Coverpoint dbg_rst_shadow_transition_cp:
    // Covers immediate 1 -> 0 shadow debug reset assertion on `rst_dbg_shadow`
    // and LockstepDelay-aligned 0 -> 1 synchronous deassertion; flags misaligned
    // releases via `illegal_bins`.
    dbg_rst_shadow_transition_cp: coverpoint {
        dbg_rst_deassert_misaligned, dbg_rst_deassert_0_to_1, dbg_rst_assert_1_to_0
    } {
      bins         assert_immediate_1_to_0 = {3'b001};
      bins         deassert_delayed_0_to_1 = {3'b010};
      illegal_bins misaligned_deassert     = {3'b100};
    }

    // Cross Coverage:
    // Verify both immediate 1 -> 0 assertion and delayed 0 -> 1 release across
    // every supported LOCKSTEP_DELAY configuration (0..4).
    lockstep_delay_x_dbg_rst_shadow: cross lockstep_delay_cp, dbg_rst_shadow_transition_cp;
  endgroup

  el2_veer_lockstep_delay_cov   el2_veer_lockstep_delay_cov_cg;
  el2_veer_lockstep_dbg_rst_cov el2_veer_lockstep_dbg_rst_cov_cg;

  initial begin
    el2_veer_lockstep_delay_cov_cg   = new();
    el2_veer_lockstep_dbg_rst_cov_cg = new();
    $display("Lockstep delay coverage interface created");
  end

endinterface : el2_veer_lockstep_delay_cov_if
